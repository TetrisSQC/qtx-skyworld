// Service worker: makes SkyWorld installable and lets it start without a
// network once it has been opened. The app itself is cached (stale while
// revalidate); map imagery, elevation and vector tiles that were already
// flown over are kept in a capped cache, so a revisited area loads offline.
const VERSION = 'v3';
const APP = `ff-app-${VERSION}`;
const TILES = `ff-tiles-${VERSION}`;
const MAX_TILES = 6000;
const SHELL = ['./', 'index.html', 'manifest.webmanifest', 'airports.tsv.gz', 'navaids.tsv.gz', 'icons/icon-192.png', 'icons/icon-512.png', 'about.jpg'];
const TILE_HOSTS = ['server.arcgisonline.com', 's3.amazonaws.com', 'tiles.openfreemap.org'];

self.addEventListener('install', (e) => {
  e.waitUntil(caches.open(APP).then((c) => c.addAll(SHELL)).then(() => self.skipWaiting()));
});

self.addEventListener('activate', (e) => {
  e.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(keys.filter((k) => k.startsWith('ff-') && k !== APP && k !== TILES).map((k) => caches.delete(k))))
      .then(() => self.clients.claim()),
  );
});

let puts = 0;
async function trimTiles() {
  const c = await caches.open(TILES);
  const keys = await c.keys();
  // oldest first (insertion order)
  for (let i = 0; i < keys.length - MAX_TILES; i++) await c.delete(keys[i]);
}

async function tile(req) {
  const c = await caches.open(TILES);
  const hit = await c.match(req);
  if (hit) return hit;
  const res = await fetch(req);
  if (res.ok) {
    c.put(req, res.clone());
    if (++puts % 200 === 0) trimTiles();
  }
  return res;
}

async function app(req) {
  const c = await caches.open(APP);
  const hit = await c.match(req, { ignoreSearch: true });
  const net = fetch(req)
    .then((res) => {
      if (res.ok) c.put(req, res.clone());
      return res;
    })
    .catch(() => null);
  if (hit) return hit;
  const res = await net;
  if (res) return res;
  if (req.mode === 'navigate') return (await c.match('index.html')) || Response.error();
  return Response.error();
}

self.addEventListener('fetch', (e) => {
  const req = e.request;
  if (req.method !== 'GET') return;
  // range requests (night_lights.bin is read in parts) go straight to the network:
  // a cached part would answer for any other part
  if (req.headers.has('range')) return;
  const url = new URL(req.url);
  if (TILE_HOSTS.includes(url.hostname)) {
    // only the tile pyramids, not the TileJSON (it names the current tile version)
    if (url.hostname === 'tiles.openfreemap.org' && !/\/\d+\/\d+\/\d+\.pbf$/.test(url.pathname)) return;
    if (url.hostname === 's3.amazonaws.com' && !url.pathname.startsWith('/elevation-tiles-prod/')) return;
    e.respondWith(tile(req));
    return;
  }
  // the proxies (live weather, traffic, FlightGear files): always fresh from the network
  if (url.origin === self.location.origin && url.pathname.endsWith('.php')) return;
  if (url.origin === self.location.origin) {
    if (req.mode === 'navigate') {
      // network first for the page itself, so a new version shows up at once
      e.respondWith(fetch(req).catch(() => caches.match('index.html')));
      return;
    }
    e.respondWith(app(req));
  }
});
