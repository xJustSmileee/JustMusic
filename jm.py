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

if neu and os.path.exists(PKG):
    os.remove(PKG)

if links:
    print("JustMusic: lade %d Link(s) ..." % len(links))
    import yt_dlp
    try:
        yt_dlp.main([
            "--no-playlist", "--ignore-errors", "--no-mtime",
            "-f", "bestaudio[ext=m4a]/bestaudio",
            "-o", DIR + "/%(id)s.%(ext)s",
        ] + links)
    except SystemExit:
        pass

AUDIO = re.compile(r"^[A-Za-z0-9_-]{11}\.(m4a|mp4|webm|opus|ogg|mp3|aac)$")
files = [f for f in os.listdir(DIR) if AUDIO.match(f)]
files.sort(key=lambda f: os.path.getmtime(os.path.join(DIR, f)))  # Download-Reihenfolge

if files:
    mode = "a" if os.path.exists(PKG) else "w"
    with tarfile.open(PKG, mode, format=tarfile.USTAR_FORMAT) as t:
        for f in files:
            t.add(os.path.join(DIR, f), arcname=f)
    for f in files:
        os.remove(os.path.join(DIR, f))

count = 0
if os.path.exists(PKG):
    with tarfile.open(PKG) as t:
        count = len(t.getnames())

print("")
print("==============================")
print(" FERTIG: %d Song(s) bereit." % count)
print(" Zurueck zu JustMusic ->")
print(" Downloads abholen")
print("==============================")
