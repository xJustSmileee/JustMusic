// JustMusic Offline-Speicher fuer die App selbst (Songs liegen separat in IndexedDB)
const VERSION = "justmusic-v0.31.8";
const FILES = ["./flora-top.png","./flora-recent.png","./flora-actions.png","./flora-foot.png","./flora-mini-player.png","./flora-vine-left.png","./flora-vine-right.png","./flora-header-wings.png","./flora-icon-library.png","./", "./index.html", "./manifest.webmanifest", "./icon-180.png", "./icon-512.png",
  "./theme/pink-bg.jpg", "./theme/pink-lib.jpg", "./theme/pink-cat.jpg", "./theme/pink-pls.jpg", "./theme/pink-add.jpg", "./theme/pink-set.jpg",
  "./theme/fee-bg.jpg", "./theme/fee-lib.jpg", "./theme/fee-cat.jpg", "./theme/fee-pls.jpg", "./theme/fee-add.jpg", "./theme/fee-set.jpg",
  "./theme/stern-bg.jpg", "./theme/stern-lib.jpg", "./theme/stern-cat.jpg", "./theme/stern-pls.jpg", "./theme/stern-add.jpg", "./theme/stern-set.jpg",
  "./theme/gold-bg.jpg", "./theme/gold-lib.jpg", "./theme/mai-bg.jpg", "./theme/mai-lib.jpg"];

self.addEventListener("install", e => {
  e.waitUntil(caches.open(VERSION).then(c => c.addAll(FILES.map(f => new Request(f, {cache: "reload"})))).then(() => self.skipWaiting()));
});
self.addEventListener("activate", e => {
  e.waitUntil(caches.keys()
    .then(keys => Promise.all(keys.filter(k => k !== VERSION).map(k => caches.delete(k))))
    .then(() => self.clients.claim()));
});
// Erst aus dem Speicher (sofort, auch offline), im Hintergrund aktualisieren
self.addEventListener("fetch", e => {
  const url = new URL(e.request.url);
  if (e.request.method !== "GET" || url.origin !== location.origin) return;
  e.respondWith(caches.open(VERSION).then(async cache => {
    const key = e.request.mode === "navigate" ? "./index.html" : e.request;
    const cached = await cache.match(key, {ignoreSearch: true});
    const fresh = fetch(e.request).then(r => {
      if (r.ok) cache.put(key, r.clone());
      return r;
    }).catch(() => cached);
    return cached || fresh;
  }));
});


