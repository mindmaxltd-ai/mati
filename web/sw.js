// The app opens without a connection; money always needs the server.
const V = 'mati-v11', FILES = ['./', 'style.css', 'config.js', 'api.js', 'demo.js', 'help.js', 'app.js', 'vendor/qrcode.js', 'vendor/anek-bn.woff2', 'vendor/anek-lat.woff2', 'logo.webp', 'emblem.png', 'vendor/leaflet.js', 'vendor/leaflet.css', 'icon-192.png', 'manifest.webmanifest'];
self.addEventListener('install', e => e.waitUntil(caches.open(V).then(c => c.addAll(FILES)).then(() => self.skipWaiting())));
self.addEventListener('activate', e => e.waitUntil(caches.keys().then(k => Promise.all(k.filter(x => x !== V).map(x => caches.delete(x)))).then(() => self.clients.claim())));
self.addEventListener('fetch', e => {
  const u = new URL(e.request.url); if (e.request.method !== 'GET' || u.origin !== location.origin) return;
  e.respondWith(fetch(e.request).then(r => { if (r.ok) { const c = r.clone(); caches.open(V).then(x => x.put(e.request, c)); } return r; }).catch(() => caches.match(e.request, { ignoreSearch: true }).then(r => r || caches.match('./'))));
});

// Web Push: the server sends an encrypted title and text, nothing else.
self.addEventListener('push', e => { let d = {}; try { d = e.data.json(); } catch {} e.waitUntil(self.registration.showNotification(d.title || 'মাটি', { body: d.body || '', icon: 'icon-192.png', badge: 'icon-192.png', tag: 'mati', renotify: true, lang: 'bn', data: { go: './?go=news' } })); });
self.addEventListener('notificationclick', e => { e.notification.close(); e.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then(c => { const w = c[0]; if (w) { w.postMessage('news'); return w.focus(); } return self.clients.openWindow(e.notification.data.go); })); });
