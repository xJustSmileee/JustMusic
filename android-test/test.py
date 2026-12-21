import json,subprocess,time,urllib.request,websocket
P="de.justmusic.app"
def sh(c,t=60):
    try: r=subprocess.run(["adb","shell",c],capture_output=True,text=True,timeout=t); return (r.stdout+r.stderr).strip()
    except Exception as e: return "ERR "+str(e)
def shot(n):
    with open(f"out/{n}.png","wb") as f: subprocess.run(["adb","exec-out","screencap","-p"],stdout=f,timeout=60)
def log(*a): print(*a,flush=True); open("out/ergebnis.txt","a").write(" ".join(map(str,a))+"\n")
ws=None; n=0
def connect():
    global ws
    for i in range(30):
        try:
            pid=sh(f"pidof {P}").split()[0]
            subprocess.run(["adb","forward","tcp:9333",f"localabstract:webview_devtools_remote_{pid}"],check=True,capture_output=True)
            t=[x for x in json.load(urllib.request.urlopen("http://localhost:9333/json",timeout=5)) if "appassets" in x["url"]][0]
            ws=websocket.create_connection(t["webSocketDebuggerUrl"],timeout=60,suppress_origin=True); return
        except Exception as e: err=e; time.sleep(2)
    raise err
def js(e):
    global n; n+=1
    ws.send(json.dumps({"id":n,"method":"Runtime.evaluate","params":{"expression":e,"awaitPromise":True,"returnByValue":True,"replMode":True}}))
    while True:
        m=json.loads(ws.recv())
        if m.get("id")==n:
            r=m["result"]; return r["exceptionDetails"]["exception"].get("description") if "exceptionDetails" in r else r["result"].get("value")
def step(name,f):
    try: log("##",name,"->",f())
    except Exception as e: log("##",name,"-> FEHLER",repr(e))
top=lambda:[l.strip()[:120] for l in sh("dumpsys activity activities").splitlines() if "topResumedActivity" in l][:1]
sh("settings put secure immersive_mode_confirmations confirmed; settings put global hide_error_dialogs 1; am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS")
sh(f"am start -n {P}/.MainActivity"); time.sleep(12); connect()
step("Start",lambda: js("JSON.stringify([appVersion,ND.ok,ND.video,!$('navVid').classList.contains('hidden')])"))
step("Ganzer App-Test", lambda: js(open("android-test/jmtest.js",encoding="utf-8").read()+"\n"+open("android-test/jmtest2.js",encoding="utf-8").read()+"\n[await T2(), (await T.run()).join('\\n')].join('\\n')"))
for a,b in (("bild.mp4","test.bild"),("ton.m4a","test.ton")):
    subprocess.run(["adb","push",a,f"/data/local/tmp/{b}"],check=True)
    sh(f"chmod 644 /data/local/tmp/{b}; run-as {P} mkdir -p files/dl; run-as {P} cp /data/local/tmp/{b} files/dl/{b}")
step("Dateien",lambda: sh(f"run-as {P} ls -la files/dl"))
sh(f"am broadcast -n {P}/.PruefReceiver"); time.sleep(6)
step("Zusammenfuegen",lambda: sh("logcat -d -s JMPRUEF:*"))
sh(f"run-as {P} cp files/videos/PRUEFVIDEO1.mp4 files/dl/x.mp4; run-as {P} cat files/videos/PRUEFVIDEO1.mp4 > /dev/null")
with open("out/fertig.mp4","wb") as f: subprocess.run(["adb","exec-out","run-as",P,"cat","files/videos/PRUEFVIDEO1.mp4"],stdout=f)
step("ffprobe",lambda: subprocess.run("ffprobe -v error -show_entries stream=codec_name,width,height,duration,nb_frames -of compact out/fertig.mp4; ffmpeg -v error -i out/fertig.mp4 -f null - && echo fehlerfrei",shell=True,capture_output=True,text=True).stdout)
step("Eintrag",lambda: js("await importVideos([{id:'PRUEFVIDEO1',dur:20,size:1500000}]); S.tab='vid'; render(); document.querySelectorAll('.vid').length")); time.sleep(1); shot("1-video-tab")
js("document.querySelector('[data-vp]').click(); 1"); time.sleep(7)
step("Player offen",top); shot("2-spielt")
sh("input tap 500 400"); time.sleep(1); shot("3-knoepfe")
sh("input keyevent 4"); time.sleep(2)
step("Zurueck",top)
step("Gemerkt",lambda: sh(f"run-as {P} cat shared_prefs/videos.xml"))
js("document.querySelector('[data-vp]').click(); 1"); time.sleep(24)
step("Nach dem Ende",top)
js("S.tab='add'; localStorage.setItem('jm_dlKind','video'); render(); 1"); time.sleep(1); shot("4-hinzufuegen")
step("Loeschen",lambda: [js("await nativeCall('videoDelete',{id:'PRUEFVIDEO1'})"),sh(f"run-as {P} ls files/videos"),js("await nativeCall('videoPlay',{id:'PRUEFVIDEO1'})")])
step("Musik-Download-Weg",lambda: js("window.confirm=()=>false; await addVideo('jNQXAC9IVRw'); await new Promise(r=>setTimeout(r,15000)); JSON.stringify([ND.busy,S.videos.map(v=>[v.title,v.hasFile,!!v.cover])])"))
step("Abstuerze",lambda: subprocess.run("adb logcat -d -b crash | tail -40",shell=True,capture_output=True,text=True).stdout or "keine")
