/* Sova PWA worker: статика — stale-while-revalidate, API — только сеть.
   API под кэш не попадает сознательно: plan и ledger живые, кэшировать их
   значит показывать устаревший план как свежий. */

const CACHE = "sova-static-v1";

self.addEventListener("install", (event) => {
  event.waitUntil(caches.open(CACHE).then((cache) => cache.addAll([
    "./",
    "./styles.css",
    "./app.js",
    "./vendor/index.js",
    "./vendor/client.js",
    "./vendor/types.js",
    "./vendor/logic/format.js",
    "./manifest.json",
    "./icon-owl.svg",
  ])));
  self.skipWaiting();
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches.keys().then((keys) =>
      Promise.all(keys.filter((key) => key !== CACHE).map((key) => caches.delete(key)))
    )
  );
  self.clients.claim();
});

self.addEventListener("fetch", (event) => {
  const url = new URL(event.request.url);
  if (event.request.method !== "GET" || url.pathname.startsWith("/api/")) return;
  event.respondWith(
    caches.open(CACHE).then(async (cache) => {
      const cached = await cache.match(event.request);
      const network = fetch(event.request)
        .then((response) => {
          if (response.ok) cache.put(event.request, response.clone());
          return response;
        })
        .catch(() => cached);
      event.waitUntil(network);
      return cached || network;
    })
  );
});
