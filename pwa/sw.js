const name = "cuc-calendar-v28",
  base = self.registration.scope;
const urls = [
  "./",
  "index.html",
  "style.css",
  "app.mjs",
  "account-sync.mjs",
  "planner-sync.mjs",
  "tools.mjs",
  "places.mjs",
  "campus.png",
  "login.mjs",
  "windows.mjs",
  "school.mjs",
  "bookmark.mjs",
  "direct", "receive", "receive.js",
  "direct.html",
  "shortcut.html",
  "shortcut.txt",
  "archive-worker.js",
  "plist.js",
  "reader.js",
  "parser.js",
  "qrcode.js",
  "config.mjs",
  "ical.mjs",
  "vault.mjs",
  "manifest.webmanifest",
  "180.png",
  "192.png",
  "512.png",
].map((p) => new URL(p, base).href);
self.oninstall = (e) =>
  e.waitUntil(caches.open(name).then((c) => c.addAll(urls)));
self.onactivate = (e) =>
  e.waitUntil(
    caches.keys().then(keys =>
      Promise.all(keys
        .filter(key => /^cuc-calendar-v\d+$/.test(key) &&
          Number(key.slice("cuc-calendar-v".length)) < Number(name.slice("cuc-calendar-v".length)))
        .map(key => caches.delete(key)))
    ).then(() => self.clients.claim()),
  );
self.onfetch = (e) => {
  if (e.request.method !== "GET" || !urls.includes(e.request.url)) return;
  if (["parser.js", "campus.png"].some((file) => e.request.url === new URL(file, base).href)) {
    e.respondWith(caches.open(name).then(async c => (await c.match(e.request)) || fetch(e.request)));
    return;
  }
  e.respondWith(
    fetch(e.request, { cache: "no-cache" })
      .then((r) => {
        if (!r.ok) throw Error();
        return r;
      })
      .catch(() => caches.open(name).then((c) => c.match(e.request))),
  );
};
