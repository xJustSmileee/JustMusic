// Gezielte Tests für die behobenen Fehler
window.T2 = async () => {
  const L = [], w = T.w, ok = (n, c, x) => L.push((c ? "OK   " : "FAIL ") + n + (x !== undefined ? " -> " + JSON.stringify(x).slice(0, 250) : ""));
  audio.muted = true; S.repeat = "off"; S.shuffle = false;
  await importFiles([1,2,3,4,5].map(i => T.wav(3, 200 + i * 100, `K${i} - Lied${i}.wav`))); await w(300);
  const ids = S.tracks.map(t => t.id);
  try{
    // aktuelles Lied löschen -> nächstes spielt weiter
    playList(ids, 1, "lib"); await w(500);
    await deleteTrack(ids[1], true); await w(600);
    ok("aktuelles gelöscht: nächstes spielt", S.queue[S.qi] === ids[2] && !audio.paused, [S.qi, S.queue.length, audio.paused]);
    // Als Nächstes + Zufall aus -> richtiges Lied angezeigt
    playList([ids[0], ids[2]], 0, "lib"); await w(400);
    playNext(ids[4]); next(true); await w(400);
    toggleShuffle(); await w(100); toggleShuffle(); await w(100);
    ok("Als Nächstes + Zufall an/aus: gleiches Lied", S.queue[S.qi] === ids[4] && $("miniT1").textContent === trackById(ids[4]).title, [S.queue, S.qi]);
    toggleShuffle(); await w(100);
    ok("Zufall an: eingefügtes Lied bleibt drin", S.queue.includes(ids[4]) && S.queue[S.qi] === ids[4]); toggleShuffle();
    // Warteschlange-Fenster nach Liedwechsel
    playList([ids[0], ids[2], ids[3]], 0, "lib"); await w(400);
    showQueue(); await w(100); next(true); await w(300);
    $("sheet").querySelector("[data-qrm]").click(); await w(100);
    ok("veraltetes × löscht nicht das laufende", S.queue.length === 3 && S.queue[S.qi] === ids[2], [S.queue.length, S.qi]);
    closeSheet();
    // fehlende Datei am Ende -> nicht von vorne
    playList([ids[0], ids[2]], 0, "lib"); await w(400);
    await dbDel("files", ids[2]);
    jmSeek(Math.max(0, audio.duration - 0.2)); for(let i = 0; i < 70 && trackById(ids[2]).hasFile !== false; i++) await w(100); await w(300);
    ok("fehlende Datei am Ende: kein Neustart", S.qi !== 0 || audio.paused, [S.qi, audio.paused]);
    ok("fehlende Datei markiert", trackById(ids[2]).hasFile === false);
    // Download fertig -> Seite bleibt
    S.tab = "pls"; S.openPl = null; render();
    ND.busy = true; await jmNativeEvent({type:"finished", files:[], videos:[], failed:0, total:0});
    ok("nach Download bleibt man auf der Seite", S.tab === "pls" && !ND.busy, [S.tab, ND.busy]);
    // Stopp -> Sperrbildschirm leer
    stop(); await w(100);
    ok("Sperrbildschirm nach Stopp leer", !navigator.mediaSession.metadata, navigator.mediaSession.playbackState);
  }catch(e){ L.push("FAIL Ausnahme " + (e.stack || e)); }
  for(const t of [...S.tracks]) await deleteTrack(t.id, true);
  S.tab = "lib"; render();
  return L.join("\n");
};
