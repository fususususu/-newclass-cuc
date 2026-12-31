const name = "cuc-calendar-v21",
  base = self.registration.scope;
const urls = [
  "./",
  "index.html",
  "style.css",
  "app.mjs",
  "tools.mjs",
  "places.mjs",
  "campus.png",
  "login.mjs",
  "windows.mjs",
  "school.mjs",
  "bookmark.mjs",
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
    Promise.all(
      ["v2", "v3", "v4", "v5", "v6", "v7", "v8", "v9", "v10", "v11", "v12", "v13", "v14", "v15", "v16", "v17", "v18"].map((v) =>
        caches.delete("cuc-calendar-" + v),
      ),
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
