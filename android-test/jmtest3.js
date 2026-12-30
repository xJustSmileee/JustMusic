// Tests für 0.38: Nur lauter, Überblenden, CarPlay-Weiterspielen
window.T3 = async () => {
  const L = [], w = T.w, ok = (n, c, x) => L.push((c ? "OK   " : "FAIL ") + n + (x !== undefined ? " -> " + JSON.stringify(x).slice(0, 250) : ""));
  const until = async (f, ms) => { const t0 = Date.now(); while(!f() && Date.now() - t0 < ms) await w(100); return f(); };
  try{
    // --- Lautheit ---
    const sr = 44100, n = sr * 8;
    const mk = a => { const x = new Float32Array(n); for(let i = 0; i < n; i++) x[i] = Math.sin(i / sr * 440 * 2 * Math.PI) * a * (.7 + .3 * Math.sin(i / sr * 3)); return x; };
    const rmsF = x => Math.sqrt(x.reduce((e, v) => e + v * v, 0) / x.length);
    const rmsW = b => { const p = new Int16Array(b, 44); let e = 0; for(let i = 0; i < p.length; i++) e += p[i] * p[i]; return Math.sqrt(e / p.length) / 32768; };
    const qi = mk(.03), li = mk(.6), q = carDSP(mk(.03), mk(.03), sr, "laut", -8), l = carDSP(mk(.6), mk(.6), sr, "laut", -8);
    ok("leises Lied wird lauter", rmsW(q.buf) > rmsF(qi) * 3, [rmsF(qi), rmsW(q.buf), q.lufs]);
    ok("lautes Lied wird nicht leiser", rmsW(l.buf) > rmsF(li) * .97, [rmsF(li), rmsW(l.buf), l.lufs]);
    // hart abgemischtes Lied mit Spitzen an der Grenze
    const hx = () => mk(3).map(v => Math.max(-.999, Math.min(.999, v))), h = carDSP(hx(), hx(), sr, "laut", -8);
    ok("übersteuert abgemischtes Lied wird nicht leiser", rmsW(h.buf) > rmsF(hx()) * .985, [rmsF(hx()), rmsW(h.buf), h.lufs]);
    const r2 = carDSP(mk(.03), mk(.03), sr, "clear", -8);
    ok("auch mit Klang-Modus nie leiser", rmsW(r2.buf) > rmsF(qi), [rmsW(r2.buf)]);
    ok("Ziel zwischen -11 und -7", loudTarget() >= -11 && loudTarget() <= -7, loudTarget());
    // Leiser Anfang + lauter Refrain: Refrain darf nicht lauter werden als bei anderen Liedern
    const zwei = () => { const x = mk(.35); for(let i = 0; i < n * .6; i++) x[i] *= .08; return x; }, tlW = b => { const p = new Int16Array(b, 44), h = p.length * .75 | 0; let e = 0; for(let i = h; i < p.length - 40000; i++) e += p[i] * p[i]; return Math.sqrt(e / (p.length - 40000 - h)) / 32768; };
    const vorW = b => { const p = new Int16Array(b, 44), a = p.length * .2 | 0, z = p.length * .5 | 0; let e = 0; for(let i = a; i < z; i++) e += p[i] * p[i]; return Math.sqrt(e / (z - a)) / 32768; };
    for(const m of ["laut", "radio", "clear", "bass"]){
      const g = carDSP(mk(.35), mk(.35), sr, m, -8), z = carDSP(zwei(), zwei(), sr, m, -8), db = 20 * Math.log10(tlW(z.buf) / tlW(g.buf)), ab = 20 * Math.log10(tlW(z.buf) / vorW(z.buf));
      ok("Refrain gleich laut (" + CAR_MODES[m] + ")", Math.abs(db) < 1, db.toFixed(2)); ok("leise Stelle bleibt leise (" + CAR_MODES[m] + ")", ab > 17, ab.toFixed(1));
    }
    // --- Überblenden (Datei) ---
    const fa = carFinish(q.buf, l.buf, 6, "X");
    ok("Überblenden: gleiche Länge + Angaben", fa.size === q.buf.byteLength && fa.jmXf && fa.jmXf.next === "X" && Math.abs(fa.jmXf.at - 8 / 3) < .01, [fa.size, q.buf.byteLength, fa.jmXf]);
    const tail = new Int16Array(await fa.slice(fa.size - sr * 4 * 1.3, fa.size - sr * 4 * 1.3 + 4000).arrayBuffer());
    ok("Überblenden: nächstes Lied im Ende hörbar", Math.max(...tail.map(Math.abs)) > 4000, Math.max(...tail.map(Math.abs)));
    const fb = carFinish(q.buf, null, 6, null);
    ok("ohne nächstes: nur ausblenden", fb.size === q.buf.byteLength && !fb.jmXf);
    const kurz = new Int16Array(await carFinish(l.buf, null, 0, null).slice(-sr * 4 * .3, -sr * 4 * .1).arrayBuffer());
    ok("Aus: Lied bleibt bis zum Ende laut", Math.max(...kurz.map(Math.abs)) > 6000, Math.max(...kurz.map(Math.abs)));
    ok("1 s Überblenden dauert 1 s", Math.abs(carFinish(q.buf, l.buf, 1, "X").jmXf.at - 1) < .01);
    // --- Ablauf im Player ---
    audio.muted = true; S.repeat = "off"; S.shuffle = false;
    if(CAR.mode === "off") setCarMode("laut");
    setXf(3);
    await importFiles([1, 2, 3].map(i => T.wav(7, 300 + i * 150, `XF${i} - Blende${i}.wav`))); await w(300);
    const ids = ["Blende1", "Blende2", "Blende3"].map(t => S.tracks.find(x => x.title === t).id);
    playList(ids, 0, "lib");
    // Titelbilder: Bild-Dateien sind nach dem Hintergrund weg -> müssen frisch erscheinen
    { const mk = f => new Promise(q => { const c = document.createElement("canvas"); c.width = c.height = 360; const x = c.getContext("2d"); x.fillStyle = f; x.fillRect(0, 0, 360, 360); c.toBlob(q, "image/jpeg"); });
      const ts = ids.map(trackById), farben = ["#c00", "#0c0", "#00c"]; for(let i = 0; i < 3; i++){ ts[i].cover = await mk(farben[i]); await dbPut("tracks", ts[i]); } S.tab = "lib"; render(); updateNow();
      const raw = await req("tracks", "readonly", st => st.get(ids[0])); ok("Bild als Bytes gespeichert", raw.cbuf && raw.cbuf.byteLength > 100 && !raw.cover, [raw.cbuf && raw.cbuf.byteLength, raw.ctype]);
      const lebt = async u => { try{ return (await (await fetch(u)).blob()).size > 100; }catch(e){ return false; } }, zeigt = () => [...document.querySelectorAll('.cover[style*="url("], #fullBg')].map(e => (/url\(["']?([^"')]+)/.exec(e.style.backgroundImage) || [])[1]).filter(Boolean);
      const alt = zeigt(); alt.forEach(u => URL.revokeObjectURL(u)); const tot = (await Promise.all(alt.map(lebt))).filter(x => !x).length; const el = $("main").querySelector(".row .cover");
      refreshCovers(); refreshCovers(); await until(() => !coverRun, 8000); const neu = zeigt(), gut = (await Promise.all(neu.map(lebt))).filter(x => x).length;
      ok("Bilder nach dem Zurückholen wieder da", tot === alt.length && alt.length >= 3 && neu.length === alt.length && gut === neu.length && el === $("main").querySelector(".row .cover"), {vorher:alt.length, tot, neu:neu.length, gut});
      const io = imgOk; const c0 = ts[0].cover; const n0 = dataURL(BYTES.get(c0), c0.type); ok("Notlösung ohne Bild-Datei lädt", await io(n0));
      const c = ts[1].cover; Object.defineProperty(ts[1], "cover", {value:new Blob(["x"]), writable:true, enumerable:true, configurable:true}); ts[1].cover.arrayBuffer = () => Promise.reject(new Error("weg")); await dbPut("tracks", ts[1]);
      const r1 = await dbGet("tracks", ids[1]); ok("kaputtes Bild überschreibt das gespeicherte nicht", r1.cover instanceof Blob && r1.cover.size === c.size, [r1.cover && r1.cover.size, c.size]); ts[1].cover = c;
      const alt2 = {...ts[2]}; await req("tracks", "readwrite", st => st.put(alt2)); ts[2].cover = (await req("tracks", "readonly", st => st.get(ids[2]))).cover; await packCovers([ts[2]]); const r2 = await req("tracks", "readonly", st => st.get(ids[2])); ok("altes Bild wird umgestellt", r2.cbuf && !r2.cover && r2.title === ts[2].title, [!!r2.cbuf]); }
    // Bild für CarPlay: nur das Titelbild, kein Rahmen; ohne Titelbild das Logo. Danach: Zustand wird neu gemeldet
    { const px = async (u, pts) => { const b = await createImageBitmap(await (await fetch(u)).blob()), c = document.createElement("canvas"); c.width = b.width; c.height = b.height; const x = c.getContext("2d"); x.drawImage(b, 0, 0); return pts.map(([a, d]) => [...x.getImageData(a, d, 1, 1).data].slice(0, 3)); };
      const tr = trackById(ids[0]), p = await px(await frameArt(tr), [[3, 3], [596, 596], [300, 300], [500, 500]]); ok("CarPlay-Bild ohne Rahmen", p.every(q => Math.abs(q[0] - 204) < 12 && q[1] < 12 && q[2] < 12), p);
      const cv = tr.cover; tr.cover = null; const l = await frameArt(tr), pl = await px(l, [[300, 300], [150, 300], [300, 450]]); ok("CarPlay-Bild ohne Titelbild: Logo", !!l && new Set(pl.map(String)).size > 1, pl); tr.cover = cv;
      if(!isAndroid){ playList(ids, 0, "lib"); await until(() => !songLoading && !audio.paused, 8000); await w(300); const ms = navigator.mediaSession; ms.playbackState = "paused"; await w(900); ok("CarPlay: zeigt wieder 'spielt'", ms.playbackState === "playing", ms.playbackState); jmPause(); await w(700); ok("CarPlay: Pause bleibt Pause", ms.playbackState === "paused", ms.playbackState); jmPlay(); await w(300); } }
    { audio.volume = .5; const v1 = audio.volume; await w(300); const v2 = audio.volume; audio.volume = 1; ok("iPhone: nur ein Abspieler", !realIOS || !DUO, {realIOS, DUO, sofort:v1, danach:v2}); }
    if(!DUO){
      setXf(1); playList(ids, 0, "lib"); await until(() => !songLoading && !audio.paused && PRE.id === ids[1] && !PRE.raw, 15000);
      ok("Solo: Lied läuft, nächstes bereit, kein Mischen", !audio.paused && PRE.id === ids[1] && !PRE.raw && !XF.cur && !spare.getAttribute("src"), [audio.paused, PRE.raw, XF.cur]);
      for(let r = 1; r < 3; r++){
        await until(() => PRE.id === ids[r] && !PRE.raw, 10000); jmSeek(audio.duration - 1.5); let last = performance.now(), v = -1, max = 0, seen = 0; const von = last; await w(300);
        while(performance.now() - von < 12000 && (!seen || performance.now() < seen + 1500)){ await new Promise(q => setTimeout(q, 5)); const now = performance.now(), t = audio.currentTime; if(!audio.paused && t !== v){ if(v >= 0 && now - von > 1000) max = Math.max(max, now - last); v = t; last = now; } if(!seen && S.qi === r) seen = now; }
        ok("Solo: Wechsel zu Lied " + (r + 1), S.qi === r && !audio.paused && audio.currentTime > .2 && audio.currentTime < 4, {pause:Math.round(max), qi:S.qi, t:audio.currentTime, leiste:$("seek").value});
      }
      // Start klemmt: play() antwortet zweimal nie -> Wächter stößt neu an
      const pl = audio.play; let klemmt = 2; audio.play = function(){ if(klemmt-- > 0) return new Promise(() => {}); return pl.call(this); };
      playList(ids, 0, "lib"); await until(() => !songLoading && audio.currentTime > .3 && !audio.paused && klemmt < 0, 12000); ok("Solo: klemmender Start wird neu angestoßen", !audio.paused && klemmt < 0, [klemmt, audio.currentTime]); delete audio.play;
      // Vom iPhone angehalten (Auto aus, Anruf): bleibt still, Auto wieder da: läuft weiter
      await w(1500); audio.pause(); const pt = audio.currentTime; await w(4000); ok("Solo: Auto aus bleibt still", audio.paused);
      const a1 = jmCarOn(); await until(() => !audio.paused, 4000); await w(500); ok("Solo: Auto an spielt an der Stelle weiter", !a1 && jmCarOn() === true && audio.currentTime >= pt - .3, [a1, pt, audio.currentTime]);
      // Zeitleiste: Finger drauf, aber kein "change"
      $("seek").dispatchEvent(new Event("input")); const s1 = seeking; $("seek").dispatchEvent(new Event("touchcancel")); await w(500); ok("Zeitleiste klemmt nicht", s1 && !seeking);
      playList(ids, 1, "lib"); await until(() => !songLoading && !audio.paused, 8000); ok("Zeitleiste beginnt bei neuem Lied vorne", +$("seek").value < 250, $("seek").value);
      await until(() => PRE.id === ids[2], 8000); jmSeek(.1); await w(500); playNext(ids[0]); await w(300); jmSeek(audio.duration - 1); await until(() => S.qi === 2, 8000); await w(600);
      ok("Solo: geänderte Reihenfolge", S.queue[S.qi] === ids[0] && !audio.paused && audio.currentTime < 3, [S.qi, audio.currentTime]);
      S.repeat = "one"; playList(ids, 1, "lib"); await until(() => !songLoading && !audio.paused, 8000); jmSeek(audio.duration - .6); await w(3500); ok("Solo: Song wiederholen", S.qi === 1 && !audio.paused, [S.qi, audio.currentTime]); S.repeat = "off";
      // Laute Fassung kommt zu spät: kein Tausch mitten im Lied, erst in der nächsten Pause
      { jmPause(); const cb = carBlob; let fertig = 0; carBlob = (id, ...r) => id === ids[0] ? Promise.all([cb(id, ...r), w(3500)]).then(([b]) => { setTimeout(() => fertig = 1, 0); return b; }) : cb(id, ...r);
        CAR.jobs.clear(); playList(ids, 0, "lib"); await until(() => !songLoading && !audio.paused && audio.currentTime > .1, 8000);
        const u = curURL; let wechsel = 0, max = 0, last = performance.now(), v = audio.currentTime; const von = last;
        while(performance.now() - von < 4500){ await new Promise(q => setTimeout(q, 5)); const now = performance.now(), t = audio.currentTime; if(t !== v){ max = Math.max(max, now - last); v = t; last = now; } if(curURL !== u) wechsel = 1; }
        ok("Spät: Lied läuft ohne Tausch durch", fertig && !wechsel && !audio.paused && S.qi === 0, {fertig, wechsel, pause:Math.round(max), qi:S.qi, t:audio.currentTime});
        const t1 = audio.currentTime; jmPause(); await w(700); const neu = curURL !== u, still = audio.paused, t2 = audio.currentTime; jmPlay(); await w(700);
        ok("Spät: Tausch in der Pause, gleiche Stelle", neu && still && Math.abs(t2 - t1) < .3 && !audio.paused && audio.currentTime > t1, {neu, still, t1, t2, t3:audio.currentTime});
        jmPause(); carBlob = cb; CAR.jobs.clear(); }
      // Originaldatei behauptet falsche Länge (1. Lied nach dem Start): am echten Ende direkt weiter, ohne Pause dazwischen
      { const m = CAR.mode; setCarMode("off"); jmPause(); await w(300); await importFiles([T.wav(34, 500, "XF8 - Doppelt.wav")]); const lt = S.tracks.find(t => t.title === "Doppelt");
        lt.realDur = 12; lt.duration = 12; lt.lenV = LEN_V; await dbPut("tracks", lt);
        const pa = audio.pause; let pausen = 0; audio.pause = function(){ pausen++; return pa.call(this); };
        const ende = async () => { await until(() => !songLoading && !audio.paused && audio.currentTime > .2, 8000); await w(1800); jmSeek(10.5); await until(() => audio.currentTime > 10.4, 3000); pausen = 0; };
        playList([lt.id, ids[1]], 0, "lib"); await ende(); await until(() => S.qi === 1, 5000); const p1 = pausen; await w(900);
        ok("Falsche Länge: nächstes Lied ohne Pause", S.qi === 1 && p1 === 0 && !audio.paused && audio.currentTime > .2 && audio.currentTime < 3, {qi:S.qi, pausen:p1, t:audio.currentTime});
        S.repeat = "one"; playList([lt.id, ids[1]], 0, "lib"); await ende(); await w(3500); ok("Falsche Länge: Song wiederholen", S.qi === 0 && !audio.paused && audio.currentTime < 5, [S.qi, audio.currentTime]); S.repeat = "off";
        playList([ids[1], lt.id], 1, "lib"); await ende(); await w(2500); ok("Falsche Länge: letztes Lied hält an", audio.paused && S.qi === 1, [audio.paused, S.qi, audio.currentTime]);
        S.sleepEnd = true; playList([lt.id, ids[1]], 0, "lib"); S.sleepEnd = true; await ende(); await w(2500); ok("Falsche Länge: Schlaf-Timer hält an", audio.paused && S.qi === 0, [audio.paused, S.qi]); S.sleepEnd = false;
        delete audio.pause; await deleteTrack(lt.id, true); setCarMode(m); }
      ok("Auto-Protokoll", CARLOG.length > 3 && CARLOG.length <= 80, CARLOG.slice(-3));
      for(const id of ids) await deleteTrack(id, true); setXf(1); return L.join("\n");
    }
    await until(() => XF.cur && XF.cur.id === ids[0] && !audio.paused, 15000);
    ok("1. Lied mit Überblenden geladen", XF.cur && XF.cur.next === ids[1] && XF.cur.at > 2 && XF.cur.at <= 3.01, XF.cur);
    await until(() => PRE.id === ids[1] && PRE.xf, 15000);
    ok("nächstes vorbereitet (mit Überblenden zum 3.)", PRE.id === ids[1] && PRE.xf && PRE.xf.next === ids[2], [PRE.id, PRE.xf]);
    const at = XF.cur.at; jmSeek(audio.duration - at - .4); await w(1000);
    ok("im Überblend-Teil noch das 1. Lied", S.queue[S.qi] === ids[0], [S.qi, audio.currentTime]);
    await until(() => S.queue[S.qi] === ids[1] && audio.currentTime > 0, 5000); await w(200);
    ok("am Ende Wechsel, 2. Lied läuft hinter der Blende weiter", S.queue[S.qi] === ids[1] && audio.currentTime > at - .35 && audio.currentTime < at + 1 && !audio.paused, [S.qi, audio.currentTime, at]);
    // --- nahtloser Wechsel: misst, wie lange beim Wechsel gar nichts läuft ---
    const gap = async sec => {
      setXf(sec); jmPause(); playList(ids, 0, "lib"); const nah = () => PRE.id === ids[1] && (!sec || (PRE.xf && XF.cur && XF.cur.next === ids[1]));
      await until(nah, 15000); const n0 = SP.log.length;
      jmSeek(audio.duration - 3.5); await until(() => S.qi === 0 && audio.currentTime > audio.duration - 2.5, 6000);
      let last = performance.now(), max = 0, p = [], to = last + 5000, seen = 0;
      while(performance.now() < to && (!seen || performance.now() < seen + 800)){
        await new Promise(r => setTimeout(r, 4));
        const now = performance.now(), q = PLAYERS.map(a => a.paused ? -1 : a.currentTime);
        if(q.some((v, k) => v > 0 && v !== p[k])){ max = Math.max(max, now - last); last = now; } p = q;
        if(!seen && S.qi === 1) seen = now;
      }
      return {ms:Math.round(max), qi:S.qi, spielt:!audio.paused, ersatz:SP.log.length - n0, log:SP.log.slice(-1)[0]};
    };
    // lange Lieder: das nächste läuft stumm mit und wird gleichauf umgeschaltet
    const vorher = ids.slice(); await importFiles([4, 5, 6].map(i => T.wav(34, 300 + i * 60, `XF${i} - Lang${i}.wav`))); await w(300);
    ids.splice(0, 3, ...[4, 5, 6].map(i => S.tracks.find(t => t.title === "Lang" + i).id));
    setXf(1); playList(ids, 0, "lib"); await until(() => PRE.id === ids[1] && PRE.xf && PRE.xf.ex && XF.cur && XF.cur.ex, 20000);
    ok("Länge ohne Anhang", XF.cur && Math.abs(effDur(S.tracks.find(t => t.id === ids[0])) - 34) < .5, [audio.duration, XF.cur, effDur(trackById(ids[0]))]);
    for(let r = 0; r < 2; r++){
      const at = XF.cur.at, n0 = SP.log.length; jmSeek(audio.duration - XF.cur.ex - 1.5); await w(700);
      let last = performance.now(), max = 0, p = [], von = last, seen = 0;
      while(performance.now() - von < 12000 && (!seen || performance.now() < seen + 1000)){
        await new Promise(q => setTimeout(q, 4)); const now = performance.now(), q = PLAYERS.map(a => a.paused || (a === spare) ? -1 : a.currentTime);
        if(q.some((v, k) => v > 0 && v !== p[k])){ max = Math.max(max, now - last); last = now; } p = q;
        if(!seen && S.qi === r + 1) seen = now;
      }
      ok("Nahtlos zu Lied " + (r + 2), S.qi === r + 1 && !audio.paused && !audio.muted === !spare.muted && SP.log.length === n0 + 1 && max < 150, {luecke:Math.round(max), qi:S.qi, t:audio.currentTime, log:SP.log.slice(-1)[0], lead:SP.lead, spur:JSON.stringify(SP.trace)});
      if(r === 0) await until(() => PRE.id === ids[2] && XF.cur && XF.cur.ex, 15000);
    }
    // frisch gestartet: erst Original, dann Tausch gegen die laute Fassung; danach Reihenfolge ändern
    const lauf = async (bis, ms) => { let last = performance.now(), max = 0, sprung = 0, p = [], v = -1, t = last; const von = last;
      while(performance.now() - von < ms && !bis()){ await new Promise(q => setTimeout(q, 4)); const now = performance.now(), a = audio.paused ? -1 : audio.currentTime;
        if(a > 0 && a !== v){ if(v > 0) sprung = Math.max(sprung, Math.abs((a - v) - (now - t) / 1000)); max = Math.max(max, now - last); last = now; v = a; t = now; } }
      return {luecke:Math.round(max), sprung:+sprung.toFixed(3)}; };
    CAR.jobs.clear(); PRE.id = null; const m0 = SP.log.length; playList(ids, 0, "lib"); await until(() => audio.currentTime > .2 && !songLoading, 8000);
    const mTausch = await lauf(() => SP.log.length > m0, 15000), mTauschB = await lauf(() => false, 700);
    ok("Tausch nach dem Start ohne Lücke", SP.log.length === m0 + 1 && XF.cur && XF.cur.next === ids[1] && Math.max(mTausch.luecke, mTauschB.luecke) < 150 && Math.max(mTausch.sprung, mTauschB.sprung) < .15, [mTausch, mTauschB, SP.log.slice(-1)[0], SP.lead, JSON.stringify(SP.trace)]);
    // Lied mit 2 s Stille am Anfang: die fehlt in der lauten Fassung, trotzdem muss dieselbe Stelle kommen
    { const ab = await T.wav(34, 300, "x.wav").arrayBuffer(), dv = new DataView(ab), ra = dv.getUint32(24, true), bp = dv.getUint16(32, true);
      new Uint8Array(ab, 44, ra * 2 * bp).fill(dv.getUint16(34, true) === 8 ? 128 : 0);
      await importFiles([new File([ab], "XF9 - Stille.wav", {type:"audio/wav"})]); const sid = S.tracks.find(t => t.title === "Stille").id;
      playList([sid, ids[1]], 0, "lib"); const u0 = () => SP.log.slice(-1)[0], alt = u0(); await until(() => audio.currentTime > .1 && !songLoading, 5000); await w(100);
      let a = 0, ta = 0; const t9 = performance.now(); while(u0() === alt && performance.now() - t9 < 12000){ a = audio.currentTime; ta = performance.now(); await w(4); }
      const v = a + (performance.now() - ta) / 1000 - audio.currentTime;
      ok("Stille am Anfang: Tausch an derselben Stelle", u0() !== alt && LEADS[curURL] > 1.8 && Math.abs(v - LEADS[curURL]) < .06, [v, LEADS[curURL], u0()]);
      await deleteTrack(sid, true); playList(ids, 0, "lib"); await until(() => XF.cur && XF.cur.next === ids[1] && !SP.run, 15000); }
    await until(() => PRE.id === ids[1], 10000); const m1 = SP.log.length; S.queue.splice(1, 2, ids[2], ids[1]); PRE.id = null; preloadNext();
    const mReihe = await lauf(() => SP.log.length > m1, 12000);
    ok("Reihenfolge geändert: Ende neu gemischt ohne Lücke", XF.cur && XF.cur.next === ids[2] && mReihe.luecke < 150 && mReihe.sprung < .15, [mReihe, XF.cur, SP.log.slice(-1)[0]]);
    playList(ids, 0, "lib"); await until(() => PRE.id === ids[1] && XF.cur && XF.cur.ex, 15000);
    jmSeek(audio.duration - XF.cur.ex + .2); await until(() => SP.run, 3000); togglePlay(); await w(700);
    ok("Pause beim Umschalten: beide still", audio.paused && spare.paused && !SP.run, [audio.paused, spare.paused]);
    for(const id of ids) await deleteTrack(id, true); ids.splice(0, 3, ...vorher);
    setXf(3); playList(ids, 1, "lib"); await until(() => XF.cur && XF.cur.id === ids[1] && !audio.paused, 15000);
    // Reihenfolge geändert: falsches Ende nicht abspielen, nächstes Lied von vorne
    await until(() => XF.cur && XF.cur.id === ids[1], 8000);
    jmSeek(.1); await w(600); playNext(ids[0]); await w(200);
    jmSeek(audio.duration - XF.cur.at - .3);
    await until(() => S.queue[S.qi] === ids[0], 4000); await w(250);
    ok("geänderte Reihenfolge: richtiges Lied von vorne", S.queue[S.qi] === ids[0] && audio.currentTime < 1.2, [S.qi, audio.currentTime]);
    // Wiederholen 1: kein Überblenden
    S.repeat = "one"; playList(ids, 2, "lib"); await until(() => !songLoading && !audio.paused, 8000); await w(2500);
    ok("Song wiederholen: kein Überblenden", !XF.cur, XF.cur); S.repeat = "off";
    // Ende der Liste: kein Überblenden
    playList(ids, 2, "lib"); await until(() => !songLoading && !audio.paused, 8000); await w(2500);
    ok("letztes Lied: kein Überblenden", !XF.cur, XF.cur);
    // Überblenden aus
    setXf(0); playList(ids, 0, "lib"); await until(() => !songLoading && !audio.paused, 8000); await w(2500);
    ok("Überblenden aus", !XF.cur, XF.cur);
    // --- CarPlay weiterspielen ---
    audio.pause(); await w(200); RESUME.on = true; jmCarPlay(); await w(800);
    ok("CarPlay verbunden: spielt weiter", !audio.paused);
    audio.pause(); await w(200); RESUME.on = false; jmCarPlay(); await w(800);
    ok("CarPlay aus: bleibt pausiert", audio.paused);
    RESUME.on = true;
    // Einstellungen zeigen die neuen Knöpfe
    const html = $("main").innerHTML;
    ok("Modi enthalten Nur lauter", CAR_MODES.laut === "Nur lauter");
    for(const id of ids) await deleteTrack(id, true);
  }catch(e){ L.push("FAIL Ausnahme " + (e.stack || e)); }
  setXf(1);
  return L.join("\n");
};
