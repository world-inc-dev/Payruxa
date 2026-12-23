const CACHE_NAME = 'payruxa-shell-v88';
const BASE_URL = new URL('./', self.location.href);
const SHELL_URLS = [
  BASE_URL.href,
  new URL('index.html', BASE_URL).href,
  new URL('manifest.webmanifest', BASE_URL).href,
  new URL('app-icon.svg?v=13', BASE_URL).href,
  new URL('payruxa-wordmark.svg', BASE_URL).href,
  new URL('professional-ui.css?v=20261222-3', BASE_URL).href,
  new URL('payruxa-dashboard-redesign.css?v=20261223-9', BASE_URL).href,
  new URL('marketplace.js?v=10', BASE_URL).href
];

self.addEventListener('install', event => {
  event.waitUntil(
    caches.open(CACHE_NAME)
      .then(cache => cache.addAll(SHELL_URLS))
      .then(() => self.skipWaiting())
  );
});

self.addEventListener('activate', event => {
  event.waitUntil(
    caches.keys()
      .then(keys => Promise.all(
        keys.filter(key => (key.startsWith('genzbag-shell-') || key.startsWith('payruxa-shell-')) && key !== CACHE_NAME)
          .map(key => caches.delete(key))
      ))
      .then(() => self.clients.claim())
  );
});

self.addEventListener('fetch', event => {
  const request = event.request;
  const url = new URL(request.url);
  if (request.method !== 'GET' || url.origin !== self.location.origin) return;

  // Serve the current shell/assets from cache immediately, then refresh the cache
  // in the background. A fresh service-worker version precaches the new release.
  const networkUpdate = fetch(request, { cache: 'no-cache' }).then(async response => {
    if (response && response.ok) {
      const cache = await caches.open(CACHE_NAME);
      await cache.put(request, response.clone()).catch(error => {
        console.warn('[Payruxa] Cache write failed.', error);
      });
    }
    return response;
  }).catch(error => {
    console.warn('[Payruxa] Network refresh failed; using cached content when available.', error);
    return null;
  });
  event.waitUntil(networkUpdate.then(() => undefined));

  event.respondWith((async () => {
    const cached = await caches.match(request);
    if (cached) return cached;

    const fresh = await networkUpdate;
    if (fresh) return fresh;
    if (request.mode === 'navigate') {
      const shell = await caches.match(BASE_URL.href);
      if (shell) return shell;
    }
    return Response.error();
  })());
});
