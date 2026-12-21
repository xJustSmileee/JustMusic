import json,subprocess,time,urllib.request,websocket,sys
P="de.justmusic.app"
def sh(c,t=60):
    try: return subprocess.run(["adb","shell",c],capture_output=True,text=True,timeout=t).stdout.strip()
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
            ws=websocket.create_connection(t["webSocketDebuggerUrl"],timeout=120,suppress_origin=True); return
        except Exception as e: err=e; time.sleep(2)
    raise err
def js(e,t=120):
    global n; n+=1; ws.settimeout(t)
    ws.send(json.dumps({"id":n,"method":"Runtime.evaluate","params":{"expression":e,"awaitPromise":True,"returnByValue":True,"replMode":True}}))
    while True:
        m=json.loads(ws.recv())
        if m.get("id")==n:
            r=m["result"]; return r["exceptionDetails"]["exception"].get("description") if "exceptionDetails" in r else r["result"].get("value")
def step(name,f):
    try: log("##",name,"->",f())
    except Exception as e: log("##",name,"-> FEHLER",repr(e))
def ses():
    s=sh("dumpsys media_session"); i=s.find(P); b=s[i:i+3000]
    return [l.strip()[:230] for l in b.splitlines() if "state=Playback" in l or "metadata:" in l or "active=" in l][:3]
WAV="""const mk=(n,on)=>{const R=44100,s=R*on,b=new ArrayBuffer(44+s*2),d=new DataView(b);const q=(o,t)=>{for(let i=0;i<t.length;i++)d.setUint8(o+i,t.charCodeAt(i))};q(0,'RIFF');d.setUint32(4,36+s*2,true);q(8,'WAVEfmt ');d.setUint32(16,16,true);d.setUint16(20,1,true);d.setUint16(22,1,true);d.setUint32(24,R,true);d.setUint32(28,R*2,true);d.setUint16(32,2,true);d.setUint16(34,16,true);q(36,'data');d.setUint32(40,s*2,true);const z=new Int16Array(b,44);for(let i=0;i<s;i++)z[i]=9000*Math.sin(i/30);return new File([b],n+'.wav',{type:'audio/wav'})};"""
Q="JSON.stringify([S.qi,$('miniT1').textContent,audio.paused,+audio.currentTime.toFixed(1),document.hidden])"
sh(f"am start -n {P}/.MainActivity"); time.sleep(12); connect()
step("Start",lambda: js("JSON.stringify({v:appVersion,isAndroid,nd:ND.ok,ua:navigator.userAgent,h:[screen.height,innerHeight],gap:window.__gap})")); shot("1-start")
step("Lieder",lambda: js(WAV+"await importFiles([mk('Lied 1',25),mk('Lied 2',25),mk('Lied 3',60),mk('Lied 4',60)],true); const ids=[1,2,3,4].map(i=>S.tracks.find(t=>t.title==='Lied '+i).id); playList(ids,0,'Test'); 'ok'"))
time.sleep(5); shot("2-spielt"); step("Spielt",lambda: js(Q)); step("Session",ses)
step("Audiofokus",lambda: [l.strip()[:160] for l in sh("dumpsys audio").splitlines() if P in l][:4])
sh("input keyevent KEYCODE_HOME"); time.sleep(2); sh("cmd statusbar expand-notifications"); time.sleep(3); shot("3-leiste"); sh("cmd statusbar collapse")
sh("input keyevent KEYCODE_SLEEP"); time.sleep(22)
step("Bildschirm aus: naechstes Lied von selbst",lambda: js(Q)); step("Session",ses)
sh("input keyevent KEYCODE_WAKEUP"); time.sleep(3); shot("4-sperre")
sh("cmd media_session dispatch next"); time.sleep(3); step("Taste weiter",lambda: js(Q))
sh("cmd media_session dispatch previous"); time.sleep(3); step("Taste zurueck",lambda: js(Q))
sh("cmd media_session dispatch pause"); time.sleep(2); step("Taste Pause",lambda: js(Q)); step("Session",ses)
sh("cmd media_session dispatch play"); time.sleep(2); step("Taste Play",lambda: js(Q))
step("Dienste",lambda: [l.strip()[:150] for l in sh(f"dumpsys activity services {P}").splitlines() if "ServiceRecord" in l or "isForeground" in l])
sh("wm dismiss-keyguard"); sh(f"am start -n {P}/.MainActivity"); time.sleep(3)
step("Auto-Klang",lambda: js("setCarMode('radio'); const t0=performance.now(); const b=await carBlob(S.queue[S.qi]).catch(e=>String(e)); JSON.stringify([Math.round(performance.now()-t0),b&&b.size||String(b)])"))
step("Jahr bei iTunes",lambda: js("const h=await itunesFind({artist:'Queen',title:'Bohemian Rhapsody'}); h&&h.trackName+' '+h._year"))
step("YouTube-Info",lambda: js("JSON.stringify(await fetchYtInfo('aqz-KE-bpKQ').then(i=>({ok:i.ok,t:i.title,c:!!i.cover})))"))
js("window.EV=[]; const alt=window.jmNativeEvent; window.jmNativeEvent=e=>{EV.push(e); return alt(e)}; window.confirm=()=>false; 1")
step("Download starten",lambda: js("addAndLoad('https://www.youtube.com/watch?v=jNQXAC9IVRw'); 'ok'"))
for i in range(20):
    time.sleep(3)
    if js("EV.some(e=>e.type==='finished')&&!ND.busy"): break
step("Download",lambda: js("JSON.stringify([EV.filter(e=>e.type!=='pct'),S.tracks.filter(t=>t.ytId).map(t=>[t.title,t.artist,t.hasFile,t.duration,t.year])])")); shot("5-download")
js("S.tab='add'; render(); 1"); time.sleep(1); shot("6-hinzu")
js("window.alert=m=>{window.AL=m}; createBackup().then(()=>window.BK=1); 1"); time.sleep(12)
step("Sicherung",lambda: [js("[window.AL,window.BK].join()"), sh("ls -la /sdcard/Download/JustMusic")])
sh("input keyevent 4"); time.sleep(1); step("Zurueck-Taste",lambda: js("S.tab"))
sh("input keyevent 4"); time.sleep(2); step("Zurueck-Taste 2 (App im Hintergrund, Musik laeuft)",lambda: [js("audio.paused"),[l.strip()[:120] for l in sh("dumpsys activity activities").splitlines() if "topResumedActivity" in l][:1]])
sh(f"am start -n {P}/.MainActivity"); time.sleep(2); sh("cmd connectivity airplane-mode enable"); sh(f"am force-stop {P}"); time.sleep(2); sh(f"am start -n {P}/.MainActivity"); time.sleep(10); 
def offline(): connect(); return js("JSON.stringify([appVersion,S.tracks.length,navigator.onLine])")
step("Offline-Start",offline); shot("7-offline")
step("Abstuerze",lambda: subprocess.run("adb logcat -d -b crash | tail -40",shell=True,capture_output=True,text=True).stdout or "keine")
