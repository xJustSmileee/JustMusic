import UIKit
import WebKit
import AVFoundation
import AVKit
import AppIntents

// JustMusic als echte iPhone-App: eine Hülle (WKWebView) um die Web-App.
// Die Web-Dateien kommen über "justmusic://localhost/…" (siehe WebFiles.swift):
// online immer die neueste Version von GitHub, offline die zuletzt geladene.

let appBg = UIColor(red: 0x1A / 255.0, green: 0x07 / 255.0, blue: 0x11 / 255.0, alpha: 1)

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // Musik läuft weiter im Hintergrund, bei gesperrtem Bildschirm und in CarPlay
        // (mischbar, damit die App selbst nie die Musik der Web-App oder anderer Apps unterbricht)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
        let w = UIWindow(frame: UIScreen.main.bounds)
        w.backgroundColor = appBg
        w.rootViewController = WebViewController()
        w.makeKeyAndVisible()
        window = w
        return true
    }
}

// Kurzbefehl "JustMusic weiterspielen" (Automation "CarPlay verbindet"). iOS lässt eine App im Hintergrund nicht von
// selbst Musik starten – über so einen Kurzbefehl aber schon, auch bei gesperrtem iPhone.
@available(iOS 17.0, *)
struct PlayMusicIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "JustMusic weiterspielen"
    static var description = IntentDescription("Spielt das zuletzt gehörte Lied an der gleichen Stelle weiter.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        // Nach einem Kaltstart ist die Oberfläche evtl. noch nicht da: bis zu 20 Sekunden versuchen
        for _ in 0..<25 {
            if let c = WebViewController.shared, await c.playFromIntent() { break }
            try? await Task.sleep(nanoseconds: 800_000_000)
        }
        return .result()
    }
}

@available(iOS 17.0, *)
struct JustMusicShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: PlayMusicIntent(), phrases: ["\(.applicationName) weiterspielen", "Spiel \(.applicationName)"],
                    shortTitle: "Weiterspielen", systemImageName: "play.fill")
    }
}

class WebViewController: UIViewController, WKNavigationDelegate, WKUIDelegate,
                         WKDownloadDelegate, WKScriptMessageHandlerWithReply {
    var web: WKWebView!
    let files = WebFiles()
    let downloader = Downloader()
    var downloadURL: URL?
    static weak var shared: WebViewController?

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    // Die App selbst bleibt hochkant, nur Videos dürfen quer
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }

    override func loadView() {
        let cfg = WKWebViewConfiguration()
        cfg.setURLSchemeHandler(files, forURLScheme: WebFiles.scheme)
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.websiteDataStore = .default()
        let uc = cfg.userContentController
        uc.addUserScript(WKUserScript(source: "window.JM_NATIVE = true;",
                                      injectionTime: .atDocumentStart, forMainFrameOnly: true))
        uc.addScriptMessageHandler(self, contentWorld: .page, name: "jm")

        web = WKWebView(frame: .zero, configuration: cfg)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.isOpaque = false
        web.backgroundColor = appBg
        web.scrollView.backgroundColor = appBg
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.bounces = false
        web.allowsBackForwardNavigationGestures = false
        if #available(iOS 16.4, *) { web.isInspectable = true }
        view = web
        downloader.web = web
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        Self.shared = self
        web.load(URLRequest(url: URL(string: "\(WebFiles.scheme)://localhost/index.html")!))
        // CarPlay / Autoradio verbunden -> Web-App spielt weiter
        NotificationCenter.default.addObserver(self, selector: #selector(routeChanged(_:)),
                                               name: AVAudioSession.routeChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(interrupted(_:)),
                                               name: AVAudioSession.interruptionNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(active),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
        // Anmelden, damit iOS der App An- und Abstecken des Autos meldet
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    // iOS friert eine App im Hintergrund ein, sobald kein Ton mehr kommt – dann merkt sie weder, dass das Auto wieder
    // da ist, noch startet sie nach der kurzen Lücke zwischen zwei Liedern das nächste. Deshalb läuft unhörbare Stille
    // mit: solange Musik läuft und danach noch eine Weile (nach dem Auto höchstens 24 Stunden, sonst 30 Minuten).
    private var silence: AVAudioPlayer?
    private var silenceEnd: Timer?
    private var awake: Timer?
    private var playing = false           // Web-App: es soll gerade Musik laufen
    private var lastPlaying = Date.distantPast
    private var car: String?              // Kennung des Autos bzw. Bluetooth-Geräts, das gerade verbunden ist
    private var lostCar: String?          // ... das zuletzt getrennt wurde, während Musik lief

    static let carPorts: [AVAudioSession.Port] = [.carAudio, .bluetoothA2DP, .bluetoothHFP, .usbAudio]

    static func silentWav() -> Data {
        let rate: UInt32 = 8000, n: UInt32 = 8000 * 10 * 2
        var d = Data()
        func le32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func le16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); le32(36 + n); d.append(contentsOf: Array("WAVEfmt ".utf8))
        le32(16); le16(1); le16(1); le32(rate); le32(rate * 2); le16(2); le16(16)
        d.append(contentsOf: Array("data".utf8)); le32(n); d.append(Data(count: Int(n)))
        return d
    }

    // Eintrag ins Auto-Protokoll der Web-App
    func log(_ text: String) {
        guard let d = try? JSONSerialization.data(withJSONObject: [text]), let j = String(data: d, encoding: .utf8) else { return }
        web.evaluateJavaScript("window.jmCarLog && jmCarLog(\(j)[0]); 1") { _, _ in }
    }

    func startSilence() {
        do { try AVAudioSession.sharedInstance().setActive(true) } catch { log("App: Ton abgelehnt \((error as NSError).code)") }
        if silence == nil {
            silence = try? AVAudioPlayer(data: Self.silentWav())
            silence?.numberOfLoops = -1
        }
        if silence?.isPlaying == false, silence?.play() == false { log("App: Stille startet nicht") }
        silenceEnd?.invalidate(); silenceEnd = nil
        if awake == nil {
            // Hält im Hintergrund auch die Web-App wach und bemerkt das Auto, falls iOS es nicht meldet
            awake = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                guard let self = self, UIApplication.shared.applicationState != .active else { return }
                if self.playing { self.web.evaluateJavaScript("1") { _, _ in } }
                self.checkCar()
            }
        }
    }

    // Musik ist aus: noch eine Weile wach bleiben, dann schlafen
    func silenceFor(_ seconds: TimeInterval) {
        silenceEnd?.invalidate()
        silenceEnd = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in self?.stopSilence() }
    }

    func stopSilence() {
        silenceEnd?.invalidate(); silenceEnd = nil
        awake?.invalidate(); awake = nil
        silence?.stop(); silence = nil
    }

    func setPlaying(_ on: Bool) {
        if playing && !on { lastPlaying = Date() }
        playing = on
        if on { lostCar = nil; startSilence() } else if silence != nil { silenceFor(lostCar != nil ? 24 * 3600 : 1800) }
    }

    // Anruf oder Ähnliches vorbei -> Stille weiterlaufen lassen
    @objc func interrupted(_ n: Notification) {
        guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
        DispatchQueue.main.async {
            guard self.silence != nil else { return }
            self.startSilence()
            if !self.playing { self.silenceFor(self.lostCar != nil ? 24 * 3600 : 1800) }
        }
    }

    // App wird geöffnet, nachdem das Auto getrennt war und wieder da ist
    @objc func active() {
        checkCar()
        if waiting && Self.carNow(lostCar) != nil { resumeInCar(0) }
    }

    private var waiting = false           // Auto ist da, Musik läuft aber noch nicht

    // Musik weiterspielen und nachsehen, ob sie wirklich läuft
    func resumeInCar(_ n: Int) {
        guard n < 10 else { log("App: Weiterspielen hat nicht geklappt"); return }
        web.evaluateJavaScript("window.jmCarOn ? jmCarOn() : false") { r, _ in
            if (r as? Bool) == true { self.waiting = false; return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { if self.waiting { self.resumeInCar(n + 1) } }
        }
    }

    // Aus dem Kurzbefehl: true, sobald die Musik läuft
    func playFromIntent() async -> Bool {
        startSilence()
        if !playing { silenceFor(1800) }
        return await withCheckedContinuation { c in
            web.evaluateJavaScript("window.jmCarOn ? jmCarOn(true) : false") { r, _ in c.resume(returning: (r as? Bool) == true) }
        }
    }

    // CarPlay oder (nach einer Trennung) dasselbe Bluetooth-Gerät
    static func carNow(_ known: String?) -> String? {
        AVAudioSession.sharedInstance().currentRoute.outputs
            .first { $0.portType == .carAudio || (known != nil && $0.uid == known) }?.uid
    }

    // Vergleicht, was jetzt verbunden ist, mit vorher (statt sich auf den Grund zu verlassen, den iOS meldet)
    func checkCar() {
        let outs = AVAudioSession.sharedInstance().currentRoute.outputs
        let now = outs.first { Self.carPorts.contains($0.portType) }
        guard now?.uid != car else { return }
        let before = car; car = now?.uid
        if let n = now {
            log("App: verbunden mit \(n.portName) (\(n.portType.rawValue))")
            guard n.portType == .carAudio || n.uid == lostCar, !playing || lostCar != nil else { return }
            waiting = true
            // kurz warten, bis das Auto den Ton wirklich annimmt
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.resumeInCar(0) }
        } else {
            log("App: Auto getrennt"); waiting = false
            guard playing || Date().timeIntervalSince(lastPlaying) < 60 else { return }
            lostCar = before
            startSilence(); silenceFor(24 * 3600)
        }
    }

    @objc func routeChanged(_ n: Notification) {
        DispatchQueue.main.async { self.checkCar() }
    }

    // App startet, während das iPhone schon im Auto steckt -> gleich weiterspielen
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if Self.carNow(nil) != nil { car = Self.carNow(nil); waiting = true; resumeInCar(0) }
    }

    // Web-App fragt die App etwas (z. B. Zwischenablage)
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard let body = message.body as? [String: Any], let cmd = body["cmd"] as? String else {
            replyHandler(nil, "bad message"); return
        }
        switch cmd {
        case "paste":
            replyHandler(UIPasteboard.general.string ?? "", nil)
        case "ytStart":
            // YouTube-Links direkt in der App laden (ohne Kurzbefehl / a-Shell)
            let args = (body["args"] as? [String]) ?? []
            replyHandler(downloader.start(args), nil)
        case "ytBusy":
            replyHandler(downloader.running, nil)
        case "ytClear":
            if !downloader.running { Downloader.clear() }
            replyHandler(true, nil)
        case "videoPlay":
            guard let id = body["id"] as? String, let url = Downloader.videoFile(id),
                  FileManager.default.fileExists(atPath: url.path) else { replyHandler(false, nil); return }
            present(VideoPlayer(id: id, url: url), animated: true)
            replyHandler(true, nil)
        case "videoDelete":
            if let id = body["id"] as? String, let url = Downloader.videoFile(id) {
                try? FileManager.default.removeItem(at: url)
            }
            replyHandler(true, nil)
        case "playing":
            setPlaying((body["on"] as? Bool) ?? false)
            replyHandler(true, nil)
        case "version":
            let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            replyHandler(v, nil)
        default:
            replyHandler(nil, "unknown command")
        }
    }

    // Links: eigene Seiten in der App, alles andere (Kurzbefehle, YouTube …) nach außen
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.shouldPerformDownload { decisionHandler(.download); return }
        guard let url = navigationAction.request.url, let scheme = url.scheme?.lowercased() else {
            decisionHandler(.allow); return
        }
        if [WebFiles.scheme, "blob", "data", "about"].contains(scheme) { decisionHandler(.allow); return }
        UIApplication.shared.open(url)
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    // Seite neu laden, falls iOS den Web-Prozess im Hintergrund beendet hat
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }

    // Sicherung erstellen: Datei speichern und Teilen-Menü zeigen ("In Dateien sichern")
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(suggestedFilename.isEmpty ? "JustMusic-Datei" : suggestedFilename)
        downloadURL = url
        completionHandler(url)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let url = downloadURL else { return }
        downloadURL = nil
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        vc.popoverPresentationController?.sourceView = view
        topMost().present(vc, animated: true)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloadURL = nil
    }

    // alert / confirm aus der Web-App
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        let top = topMost()
        if top.isBeingDismissed || top.isBeingPresented { completionHandler(); return }
        top.present(a, animated: true)
    }

    private func topMost() -> UIViewController {
        var top: UIViewController = self
        while let p = top.presentedViewController, !p.isBeingDismissed { top = p }
        return top
    }

    // "Auf YouTube öffnen" (window.open) in YouTube bzw. Safari öffnen
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let u = navigationAction.request.url { UIApplication.shared.open(u) }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Abbrechen", style: .cancel) { _ in completionHandler(false) })
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        let top = topMost()
        if top.isBeingDismissed || top.isBeingPresented { completionHandler(false); return }
        top.present(a, animated: true)
    }
}

// Spielt ein Video im Vollbild (hoch und quer) und merkt sich die Stelle
class VideoPlayer: AVPlayerViewController {
    private let key: String
    private var ended: NSObjectProtocol?

    init(id: String, url: URL) {
        key = "video_" + id
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        allowsPictureInPicturePlayback = false
        let item = AVPlayerItem(url: url)
        let p = AVPlayer(playerItem: item)
        player = p
        let at = UserDefaults.standard.double(forKey: key)
        if at > 5 { p.seek(to: CMTime(seconds: at, preferredTimescale: 600)) }
        ended = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            self.player?.seek(to: .zero)
            self.dismiss(animated: true)
        }
    }

    required init?(coder: NSCoder) { fatalError("nicht benutzt") }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
        player?.play()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed { try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers]) }
        guard isBeingDismissed, let p = player, let d = p.currentItem?.duration.seconds else { return }
        let t = p.currentTime().seconds
        UserDefaults.standard.set(d.isFinite && t < d - 10 ? t : 0, forKey: key)
        p.pause()
        if let e = ended { NotificationCenter.default.removeObserver(e) }
        player = nil
    }
}
