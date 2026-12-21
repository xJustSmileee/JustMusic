import UIKit
import WebKit
import AVFoundation
import AVKit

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
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
        let w = UIWindow(frame: UIScreen.main.bounds)
        w.backgroundColor = appBg
        w.rootViewController = WebViewController()
        w.makeKeyAndVisible()
        window = w
        return true
    }
}

class WebViewController: UIViewController, WKNavigationDelegate, WKUIDelegate,
                         WKDownloadDelegate, WKScriptMessageHandlerWithReply {
    var web: WKWebView!
    let files = WebFiles()
    let downloader = Downloader()
    var downloadURL: URL?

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
        web.load(URLRequest(url: URL(string: "\(WebFiles.scheme)://localhost/index.html")!))
        // CarPlay / Autoradio verbunden -> Web-App spielt weiter
        NotificationCenter.default.addObserver(self, selector: #selector(routeChanged(_:)),
                                               name: AVAudioSession.routeChangeNotification, object: nil)
    }

    static func carConnected() -> Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .carAudio }
    }

    @objc func routeChanged(_ n: Notification) {
        guard let raw = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: raw) == .newDeviceAvailable,
              Self.carConnected() else { return }
        DispatchQueue.main.async { self.web.evaluateJavaScript("window.jmCarPlay && jmCarPlay()") }
    }

    // App startet, während das iPhone schon im Auto steckt -> gleich weiterspielen
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if Self.carConnected() { webView.evaluateJavaScript("window.jmCarPlay && jmCarPlay()") }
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
        try? AVAudioSession.sharedInstance().setActive(true)
        player?.play()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard isBeingDismissed, let p = player, let d = p.currentItem?.duration.seconds else { return }
        let t = p.currentTime().seconds
        UserDefaults.standard.set(d.isFinite && t < d - 10 ? t : 0, forKey: key)
        p.pause()
        if let e = ended { NotificationCenter.default.removeObserver(e) }
        player = nil
    }
}
