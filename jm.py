# JustMusic-Downloader fuer a-Shell.
# Der Kurzbefehl "JustMusic Laden" holt diese Datei bei jedem Start neu und fuehrt sie aus.
# Er laedt die Songs und packt alle neuen Downloads in EINE Datei: Dokumente/JustMusic/Abholen.tar
# Die App holt nur noch diese eine Datei ab und packt sie selbst aus.
import os
import re
import sys
import tarfile

os.chdir(os.path.expanduser("~/Documents"))
DIR = "JustMusic"
PKG = os.path.join(DIR, "Abholen.tar")
os.makedirs(DIR, exist_ok=True)

args = sys.argv[1:]
neu = False
if args and args[0] == "NEU":  # App meldet: alles bisherige ist schon abgeholt
    neu = True
    args = args[1:]

# Nur saubere YouTube-Links annehmen (keine Optionen, keine fremden Seiten)
LINK = re.compile(r"^https://www\.youtube\.com/(watch\?v=[A-Za-z0-9_-]{11}|playlist\?list=[A-Za-z0-9_-]{10,64})$")
links = [a for a in args if LINK.match(a)]

# "have:ID,ID,..." = diese Songs hat die App schon mit Audio -> nicht nochmal laden
HAVE = re.compile(r"^have:([A-Za-z0-9_-]{11},)*[A-Za-z0-9_-]{11}$")
have = set()
for a in args:
    if HAVE.match(a):
        have.update(a[5:].split(","))

if neu and os.path.exists(PKG):
    os.remove(PKG)

# Was schon im Abholen-Paket liegt, auch nicht nochmal laden
if os.path.exists(PKG):
    try:
        with tarfile.open(PKG) as t:
            have.update(n.split(".")[0] for n in t.getnames() if not n.startswith("list_"))
    except tarfile.TarError:
        pass

if links:
    import json
    import yt_dlp
    videos = []
    for link in links:
        if "playlist?list=" not in link:
            videos.append(link)
            continue
        # Playlist: erst nur die Liste der Songs holen (schnell, ohne Download)
        list_id = link.split("list=")[1]
        print("JustMusic: lese Playlist ...")
        try:
            with yt_dlp.YoutubeDL({"extract_flat": "in_playlist", "quiet": True, "ignoreerrors": True}) as ydl:
                info = ydl.extract_info(link, download=False) or {}
        except Exception as e:
            print("Playlist nicht lesbar:", e)
            continue
        ids = [e.get("id") for e in (info.get("entries") or []) if e and re.match(r"^[A-Za-z0-9_-]{11}$", e.get("id") or "")]
        # Liste fuer die App: welche Songs in welcher Reihenfolge in die Playlist gehoeren
        with open(os.path.join(DIR, "list_%s.json" % list_id), "w") as f:
            json.dump({"list": list_id, "title": info.get("title") or "", "ids": ids}, f)
        new = [i for i in ids if i not in have]
        print("Playlist: %d Songs, %d schon da, %d werden geladen." % (len(ids), len(ids) - len(new), len(new)))
        videos += ["https://www.youtube.com/watch?v=" + i for i in new]
        have.update(new)
    if videos:
        print("JustMusic: lade %d Song(s) ..." % len(videos))
        try:
            yt_dlp.main([
                "--no-playlist", "--ignore-errors", "--no-mtime",
                "-f", "bestaudio[ext=m4a]/bestaudio",
                "-o", DIR + "/%(id)s.%(ext)s",
            ] + videos)
        except SystemExit:
            pass

AUDIO = re.compile(r"^([A-Za-z0-9_-]{11}\.(m4a|mp4|webm|opus|ogg|mp3|aac)|list_[A-Za-z0-9_-]{10,64}\.json)$")
files = [f for f in os.listdir(DIR) if AUDIO.match(f)]
files.sort(key=lambda f: os.path.getmtime(os.path.join(DIR, f)))  # Download-Reihenfolge

if files:
    mode = "a" if os.path.exists(PKG) else "w"
    with tarfile.open(PKG, mode, format=tarfile.USTAR_FORMAT) as t:
        for f in files:
            t.add(os.path.join(DIR, f), arcname=f)
    for f in files:
        os.remove(os.path.join(DIR, f))

count = lists = 0
if os.path.exists(PKG):
    with tarfile.open(PKG) as t:
        names = t.getnames()
        count = len([n for n in names if not n.startswith("list_")])
        lists = len(set(n for n in names if n.startswith("list_")))

print("")
print("==============================")
print(" FERTIG: %d Song(s) bereit." % count)
if lists:
    print(" + %d Playlist(s) zum Vervollstaendigen" % lists)
print(" Zurueck zu JustMusic ->")
print(" Downloads abholen")
print("==============================")
