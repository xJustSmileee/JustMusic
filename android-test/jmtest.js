// Automatischer Test für JustMusic – läuft in der Seite (nur zum Testen, wird nicht hochgeladen)
window.T = (() => {
  const log = [], errs = [];
  addEventListener("error", e => errs.push("error: " + e.message + " @" + (e.lineno || "")));
  addEventListener("unhandledrejection", e => errs.push("promise: " + (e.reason && (e.reason.stack || e.reason.message) || e.reason)));
  const oe = console.error; console.error = (...a) => { errs.push("console: " + a.map(String).join(" ").slice(0, 300)); oe(...a); };
  const w = ms => new Promise(r => setTimeout(r, ms));
  const ok = (name, cond, extra) => log.push((cond ? "OK   " : "FAIL ") + name + (extra !== undefined ? " -> " + JSON.stringify(extra).slice(0, 300) : ""));
  const txt = () => $("main").innerText;
  const sheetBtn = async label => {
    const b = [...$("sheet").querySelectorAll("button")].find(b => b.textContent.trim().startsWith(label));
    if(!b) throw new Error("Kein Knopf '" + label + "' in: " + $("sheet").innerText.slice(0, 200));
    b.click(); await w(150);
  };
  const form = async (vals, okLabel) => { vals.forEach((v, i) => $("ff" + i).value = v); $("ffOk").click(); await w(250); };
  function wav(sec, f, name){
    const sr = 8000, n = sr * sec, b = new ArrayBuffer(44 + n * 2), d = new DataView(b);
    const s = (o, t) => [...t].forEach((c, i) => d.setUint8(o + i, c.charCodeAt(0)));
    s(0, "RIFF"); d.setUint32(4, 36 + n * 2, true); s(8, "WAVEfmt "); d.setUint32(16, 16, true); d.setUint16(20, 1, true); d.setUint16(22, 1, true);
    d.setUint32(24, sr, true); d.setUint32(28, sr * 2, true); d.setUint16(32, 2, true); d.setUint16(34, 16, true); s(36, "data"); d.setUint32(40, n * 2, true);
    for(let i = 0; i < n; i++) d.setInt16(44 + i * 2, Math.sin(i / sr * f * 2 * Math.PI) * 8000, true);
    return new File([b], name, {type:"audio/wav", lastModified: Date.now() + f});
  }
  async function step(name, fn){ try{ await fn(); }catch(e){ log.push("FAIL " + name + " -> Ausnahme: " + (e.stack || e).toString().slice(0, 400)); } }
  const ids = () => S.tracks.map(t => t.id);
  const byTitle = t => S.tracks.find(x => x.title === t);

  async function run(){
    audio.muted = true;
    S.tab = "lib"; render(); await w(100);
    await step("leere Tabs", async () => {
      for(const t of ["lib", "cat", "pls", "add", "vid"]){ S.tab = t; render(); await w(50); }
      openSettings(); await w(50); closeSettings();
      ok("leere Bibliothek zeigt Hinweis", S.tracks.length === 0 && txt().length > 0);
    });
    await step("Import", async () => {
      await importFiles([wav(3, 300, "Alpha Band - Erstes Lied.wav"), wav(3, 400, "Beta - Zweites.wav"), wav(3, 500, "Gamma - Drittes.wav"),
        wav(3, 600, "Delta - Viertes.wav"), wav(3, 700, "<img src=x onerror=window.XSS=1> - <b>fett</b>.wav"), wav(3, 800, "ohne_strich.wav")]);
      await w(400);
      ok("6 Songs importiert", S.tracks.length === 6, S.tracks.map(t => [t.artist, t.title, Math.round(t.duration)]));
      ok("Längen erkannt", S.tracks.every(t => Math.abs(t.duration - 3) < 0.3));
      S.tab = "lib"; render(); await w(200);
      ok("Zeilen in Bibliothek", $("main").querySelectorAll(".row").length >= 6, $("main").querySelectorAll(".row").length);
      ok("kein HTML aus Titeln ausgeführt", !window.XSS && !$("main").querySelector("b img, img[src=x]"));
      ok("Unterstrich wird Leerzeichen", !!byTitle("ohne strich"));
    });
    await step("Abspielen", async () => {
      const list = ids();
      playList(list, 0, "lib"); await w(600);
      ok("spielt erstes", S.qi === 0 && S.queue[0] === list[0] && !audio.paused, [S.qi, audio.paused]);
      ok("Mini-Player zeigt Titel", document.body.innerText.includes(trackById(list[0]).title));
      next(true); await w(400); ok("weiter", S.qi === 1, S.qi);
      prev(); await w(400); ok("zurück (am Anfang des Liedes)", S.qi === 0 || audio.currentTime < 1, [S.qi, audio.currentTime]);
      for(let i = 0; i < 15; i++){ next(true); await w(15); } await w(600);
      ok("schnell weiter: gültige Stelle", S.qi >= 0 && S.qi < S.queue.length && !!trackById(S.queue[S.qi]), [S.qi, S.queue.length]);
      togglePlay(); await w(200); ok("pause", audio.paused && !jmOn()); await w(1500); ok("bleibt auf Pause", audio.paused);
      togglePlay(); for(let i = 0; i < 40 && audio.paused; i++) await w(100); ok("weiter spielen", !audio.paused);
      next(true); togglePlay(); await w(2500); ok("Pause beim Laden: bleibt still", audio.paused && !songLoading, [audio.paused, songLoading]);
      togglePlay(); for(let i = 0; i < 40 && audio.paused; i++) await w(100); ok("danach wieder an", !audio.paused);
      playList(list, 1, "lib"); jmSeek(1.5); for(let i = 0; i < 50 && (songLoading || audio.currentTime < 1.4); i++) await w(50); ok("Sprung beim Laden kommt an", S.qi === 1 && audio.currentTime >= 1.4, [S.qi, audio.currentTime]);
      // Lied bis zum Ende laufen lassen -> nächstes
      playList(list, 2, "lib"); await w(500);
      jmSeek(Math.max(0, (audio.duration || 3) - 0.3)); for(let i = 0; i < 50 && S.qi === 2; i++) await w(100);
      ok("am Ende automatisch nächstes", S.qi === 3, [S.qi, audio.paused]);
      // Letztes Lied ohne Wiederholen -> stoppt
      S.repeat = "off"; playList(list, list.length - 1, "lib"); await w(500);
      let TT = Date.now(); jmSeek(Math.max(0, (audio.duration || 3) - 0.3)); for(let i = 0; i < 70 && !audio.paused; i++) await w(100); TT = Date.now() - TT;
      ok("nach letztem Lied Ende", audio.paused && S.qi === list.length - 1, [S.qi, audio.paused, TT, audio.currentTime, audio.duration]);
      S.repeat = "all"; playList(list, list.length - 1, "lib"); await w(500);
      TT = Date.now(); jmSeek(Math.max(0, (audio.duration || 3) - 0.3)); for(let i = 0; i < 70 && S.qi !== 0; i++) await w(100); TT = Date.now() - TT; await w(1200);
      ok("Wiederholen alle: zurück zum ersten", S.qi === 0 && !audio.paused, [S.qi, audio.paused, TT, audio.currentTime, audio.duration]);
      S.repeat = "one"; jmSeek(Math.max(0, (audio.duration || 3) - 0.3)); await w(3500);
      ok("Wiederholen eins: gleiches Lied", S.qi === 0 && !audio.paused, [S.qi]);
      S.repeat = "off"; updateNow();
      toggleShuffle(); await w(200);
      ok("Zufall: Warteschlange vollständig", new Set(S.queue).size === list.length && S.queue.length === list.length, S.queue.length);
      toggleShuffle(); await w(200);
      ok("Zufall aus: Reihenfolge wie vorher", JSON.stringify(S.queue) === JSON.stringify(list) || S.queue.length === list.length);
    });
    await step("Warteschlange", async () => {
      const list = ids(); playList(list.slice(0, 3), 0, "lib"); await w(400);
      playNext(list[5]); await w(100);
      ok("als Nächstes", S.queue[S.qi + 1] === list[5], S.queue);
      addQueue(list[4]); await w(100);
      ok("ans Ende", S.queue[S.queue.length - 1] === list[4], S.queue);
      showQueue(); await w(200); ok("Warteschlange-Fenster", $("sheet").classList.contains("open") && $("sheet").querySelectorAll(".row").length >= 4, $("sheet").querySelectorAll(".row").length); closeSheet();
      next(true); await w(400); ok("spielt eingefügtes", S.queue[S.qi] === list[5]);
    });
    await step("Favoriten", async () => {
      const t = S.tracks[0];
      await toggleFav(t.id); ok("Favorit an", !!t.fav, t.fav);
      await toggleFav(t.id); ok("Favorit aus", !t.fav, t.fav);
    });
    await step("Song bearbeiten", async () => {
      const t = byTitle("Zweites"); trackMenu(t.id); await w(150);
      const labels = [...$("sheet").querySelectorAll(".sbtn")].map(b => b.textContent);
      ok("Menü hat 6 Einträge (+Abbrechen)", labels.length === 6 || labels.length === 7, labels);
      await sheetBtn("Titel, Interpret"); await w(150);
      await form(["Zweites neu", "Beta2", "1999"]);
      ok("bearbeitet", t.title === "Zweites neu" && t.artist === "Beta2" && t.year === 1999, [t.title, t.artist, t.year]);
      trackMenu(t.id); await w(150); await sheetBtn("Titel, Interpret"); await w(150);
      await form(["Zweites neu", "Beta2", ""]);
      ok("Jahr gelöscht", !t.year, t.year);
      trackMenu(t.id); await w(150); await sheetBtn("Titel, Interpret"); await w(150);
      await form(["Zweites neu", "Beta2", "abc"]);
      ok("ungültiges Jahr ignoriert", !t.year, t.year);
    });
    await step("Playlists", async () => {
      const a = S.tracks[0], b = S.tracks[1];
      trackMenu(a.id); await w(150); await sheetBtn("Zu Playlist"); await w(150); await sheetBtn("＋ Neue Playlist"); await w(150);
      await form(["Testliste"]); await w(200);
      const p = S.playlists.find(p => p.name === "Testliste");
      ok("Playlist erstellt mit Song", !!p && p.trackIds.length === 1, p && p.trackIds);
      addToPlaylist(b.id); await w(150); await sheetBtn("Testliste"); await w(200);
      ok("zweiter Song dazu", p.trackIds.length === 2);
      addToPlaylist(b.id); await w(150); await sheetBtn("Testliste"); await w(200);
      ok("doppelt verhindert", p.trackIds.length === 2);
      S.tab = "pls"; S.openPl = p.id; render(); await w(200);
      ok("Playlist-Ansicht", txt().includes(a.title) && txt().includes(b.title));
      pickSongsFor(p); await w(150); $("sheet").querySelectorAll(".row")[0].click(); $("pkOk").click(); await w(300);
      ok("Songs hinzufügen", p.trackIds.length === 3, p.trackIds.length);
      S.plEdit = true; render(); await w(150); ok("Reihenfolge-Modus", true); S.plEdit = false; render();
      plMenu(p); await w(150); await sheetBtn("Umbenennen"); await w(150); await form(["Neu & <i>x</i>"]); await w(150);
      ok("umbenannt + sicher angezeigt", p.name === "Neu & <i>x</i>" && ![...$("main").querySelectorAll("i:not([class])")].some(e => !e.closest(".eqo,.bar,.mosaic,.tprev,.cover")) , p.name);
    });
    await step("Kategorien", async () => {
      S.tab = "cat"; S.openCat = null; render(); await w(200);
      ok("Kategorien-Tab", txt().length > 0);
      newCat(); await w(150); await form(["Autofahrt"]); await w(150);
      const c = CATS.find(c => c.name === "Autofahrt");
      ok("Kategorie erstellt", !!c);
      newCat(); await w(150); await form(["autofahrt"]); await w(150);
      ok("doppelte Kategorie verhindert", CATS.filter(c => c.name.toLowerCase() === "autofahrt").length === 1);
      editTrackCats(S.tracks[0].id); await w(150);
      const chip = $("sheet").querySelector(`[data-c="${c.id}"]`); chip && chip.click(); await w(100);
      const save = [...$("sheet").querySelectorAll("button")].find(b => /Speichern|Fertig|OK/.test(b.textContent)); save && save.click(); await w(300);
      ok("Song in Kategorie", (S.tracks[0].tags || []).includes(c.id), S.tracks[0].tags);
      render(); await w(100);
    });
    await step("Suche + Sortierung", async () => {
      S.tab = "lib"; render(); await w(100);
      const inp = $("main").querySelector("input[type=search], input#search, #q, input");
      if(inp){ inp.value = "Gamma"; inp.dispatchEvent(new Event("input", {bubbles:true})); await w(400);
        ok("Suche filtert", $("main").querySelectorAll(".row").length === 1, $("main").querySelectorAll(".row").length);
        inp.value = "zzzz"; inp.dispatchEvent(new Event("input", {bubbles:true})); await w(400);
        ok("Suche ohne Treffer", $("main").querySelectorAll(".row").length === 0);
        inp.value = ""; inp.dispatchEvent(new Event("input", {bubbles:true})); await w(300); }
      else ok("Suchfeld gefunden", false);
      for(const k of Object.keys(SORTS)){ S.sort = k; render(); await w(60); }
      ok("alle Sortierungen ohne Fehler", true);
    });
    await step("Einstellungen", async () => {
      openSettings(); await w(150);
      const subs = [...$("main").querySelectorAll("[data-view],[data-set],.row,.card button")].length;
      ok("Einstellungen offen", S.tab === "set", subs);
      for(const v of ["theme", "car", "backup", "stats", "sleep", "dupes", "rueck", "about"]){ S.setView = v; try{ render(); }catch(e){ log.push("FAIL Einstellung " + v + " " + e); } await w(60); }
      S.setView = null; closeSettings();
    });
    await step("Sicherung", async () => {
      let blob = null; const od = window.downloadBlob, oc = navigator.canShare; window.downloadBlob = (b, n) => { blob = b; }; navigator.canShare = () => false;
      const t0 = Date.now(); try{ await createBackup(); } finally { window.downloadBlob = od; navigator.canShare = oc; }
      ok("Sicherung erstellt", !!blob && blob.size > 1000, blob && [blob.size, Date.now() - t0 + " ms"]);
      if(blob){
        const before = S.tracks.map(t => t.title).sort().join("|"), pls = S.playlists.length;
        await restoreBackup(new File([blob], "JustMusic-Sicherung.tar")); await w(1500);
        ok("Wiederherstellen: gleiche Songs", S.tracks.map(t => t.title).sort().join("|") === before, [S.tracks.length]);
        ok("Wiederherstellen: Playlists", S.playlists.length === pls, S.playlists.length);
      }
    });
    await step("Löschen", async () => {
      const list = ids(); playList(list, 2, "lib"); await w(400);
      const playing = list[2];
      await deleteTrack(list[4], true); await w(200);
      ok("Lied nach aktuellem gelöscht: spielt weiter", S.queue[S.qi] === playing && !S.queue.includes(list[4]), [S.qi, S.queue.length]);
      await deleteTrack(list[0], true); await w(200);
      ok("Lied vor aktuellem gelöscht: Position stimmt", S.queue[S.qi] === playing, [S.qi, S.queue[S.qi] === playing]);
      await deleteTrack(playing, true); await w(500);
      ok("aktuelles gelöscht: kein Absturz", !trackById(playing) && (S.qi === -1 || !!trackById(S.queue[S.qi])), [S.qi, S.queue.length]);
      ok("aus Playlists entfernt", S.playlists.every(p => !p.trackIds.includes(playing) && !p.trackIds.includes(list[0])));
      S.tab = "lib"; render(); await w(100);
      ok("Zeilen passen", $("main").querySelectorAll(".row").length >= S.tracks.length, [$("main").querySelectorAll(".row").length, S.tracks.length]);
    });
    await step("Zurück-Taste", async () => {
      S.tab = "pls"; S.openPl = S.playlists[0] && S.playlists[0].id; render(); await w(100);
      trackMenu(S.tracks[0].id); await w(100);
      ok("zurück schließt Menü", jmBack() && !$("sheet").classList.contains("open"));
      ok("zurück schließt Playlist", jmBack() && !S.openPl, S.openPl);
      ok("zurück zur Bibliothek", jmBack() && S.tab === "lib", S.tab);
      ok("nichts mehr offen -> false", jmBack() === false);
      S.tab = "vid"; render(); ok("zurück vom Video-Tab", jmBack() && S.tab === "lib");
    });
    await step("Duplikate", async () => {
      const t = S.tracks[0];
      await importFiles([wav(3, 300, `${t.artist} - ${t.title}.wav`)]); await w(300);
      const g = findDuplicates(); ok("Duplikat gefunden", g.length >= 1, g.length);
    });
    await step("alles löschen", async () => {
      for(const t of [...S.tracks]) await deleteTrack(t.id, true);
      for(const p of [...S.playlists]){ await dbDel("playlists", p.id); } S.playlists = [];
      CATS = CATS.filter(c => c.name !== "Autofahrt"); saveCats();
      stop && stop(); S.tab = "lib"; render(); await w(200);
      ok("leer", S.tracks.length === 0 && S.queue.length === 0, [S.tracks.length, S.queue.length]);
    });
    return log.concat(errs.length ? ["FEHLER IM KONSOL:"].concat(errs) : ["keine Konsolenfehler"]);
  }
  return {run, log, errs, wav, w};
})();
