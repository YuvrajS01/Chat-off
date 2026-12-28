// Lets the app open without internet. It keeps the files of the app itself and
// nothing else: no messages, no attachments, no addresses that were visited.
const store = 'tacitly-app';
const shell = ['/', '/flutter_bootstrap.js'];
const build = (p) => /^\/v-[^/]+\//.exec(p)?.[0];

addEventListener('install', (e) => {
  skipWaiting();
  e.waitUntil(caches.open(store).then((c) => c.addAll(shell)));
});
addEventListener('activate', (e) => e.waitUntil(clients.claim()));

async function keep(url, r) {
  if (r.ok && r.type === 'basic') await (await caches.open(store)).put(url, r);
}

// The server's copy when there is one, so that a new version is never held back.
async function fresh(e, url) {
  const old = await caches.match(url);
  const net = fetch(e.request).then((r) => {
    // Any page of the app is the same file, but a failing server is not it.
    if (r.ok) e.waitUntil(keep(url, r.clone()));
    return r;
  });
  if (!old) return net;
  net.catch(() => {});
  const slow = new Promise((go) => setTimeout(go, 4000));
  return Promise.race([net, slow]).then((r) => (r && r.status < 500 ? r : old), () => old);
}

addEventListener('fetch', (e) => {
  const u = new URL(e.request.url);
  if (e.request.method !== 'GET' || u.origin !== location.origin) return;
  if (e.request.mode === 'navigate') {
    // /i is an invite, which is the app too. The part after # stays in the browser.
    if (u.pathname === '/' || u.pathname === '/i') e.respondWith(fresh(e, '/'));
  } else if (u.pathname === shell[1]) {
    e.respondWith(fresh(e, shell[1]));
  } else if (build(u.pathname) && !e.request.headers.has('range')) {
    e.respondWith(caches.match(u.pathname).then((hit) => hit || fetch(e.request).then((r) => {
      e.waitUntil(keep(u.pathname, r.clone()));
      return r;
    })));
  }
});

// Once the app is up it says which files it took. Those of older versions go.
addEventListener('message', (e) => e.waitUntil((async () => {
  const c = await caches.open(store), base = e.data.base;
  if (!build(base)) return;
  for (const p of e.data.files) {
    if (build(p) === base && !(await c.match(p))) await fetch(p).then((r) => keep(p, r), () => {});
  }
  for (const r of await c.keys()) {
    const b = build(new URL(r.url).pathname);
    if (b && b !== base) await c.delete(r);
  }
})()));
