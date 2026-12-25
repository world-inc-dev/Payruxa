const CACHE_NAME = 'payruxa-shell-v93';
const BASE_URL = new URL('./', self.location.href);
const SHELL_URLS = [
  BASE_URL.href,
  new URL('index.html', BASE_URL).href,
  new URL('privacy.html', BASE_URL).href,
  new URL('404.html', BASE_URL).href,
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

  // Keep installed-app launches lightweight: serve cached shell assets immediately.
  // The versioned precache is refreshed during service-worker installation, so the
  // app receives each release without a network revalidation on every asset request.
  event.respondWith((async () => {
    const cached = await caches.match(request);
    if (cached) return cached;

    try {
      const fresh = await fetch(request);
      if (fresh && fresh.ok) {
        const cache = await caches.open(CACHE_NAME);
        await cache.put(request, fresh.clone()).catch(error => {
          console.warn('[Payruxa] Cache write failed.', error);
        });
      }
      return fresh;
    } catch (error) {
      console.warn('[Payruxa] Network request failed; using cached shell when available.', error);
      if (request.mode === 'navigate') {
        const shell = await caches.match(BASE_URL.href);
        if (shell) return shell;
      }
      return Response.error();
    }
  })());
});
