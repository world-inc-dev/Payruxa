const CACHE_NAME = 'payruxa-shell-v149';
const BASE_URL = new URL('./', self.location.href);
const SHELL_URLS = [
  BASE_URL.href,
  new URL('index.html', BASE_URL).href,
  new URL('privacy.html', BASE_URL).href,
  new URL('404.html', BASE_URL).href,
  new URL('manifest.webmanifest', BASE_URL).href,
  new URL('app-icon.svg?v=23', BASE_URL).href,
  new URL('app-icon-512.png?v=1', BASE_URL).href,
  new URL('app-icon-180.png?v=1', BASE_URL).href,
  new URL('payruxa-platform.css?v=20261226-50', BASE_URL).href,
  new URL('payruxa-landing-mint-teal.css?v=20261226-4', BASE_URL).href,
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
        keys.filter(key => key !== CACHE_NAME && (key.startsWith('genzbag-') || key.startsWith('payruxa-')))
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
  // Always revalidate document navigations first. Stale cached HTML can flash old UI.
  if (request.mode === 'navigate') {
    event.respondWith((async () => {
      try {
        const fresh = await fetch(request, { cache: 'no-store' });
        if (fresh && fresh.ok) {
          const cache = await caches.open(CACHE_NAME);
          await cache.put(request, fresh.clone()).catch(() => {});
          await cache.put(BASE_URL.href, fresh.clone()).catch(() => {});
        }
        return fresh;
      } catch (error) {
        console.warn('[Payruxa] Navigation refresh failed; using cached shell.', error);
        const cached = await caches.match(request) || await caches.match(BASE_URL.href);
        return cached || Response.error();
      }
    })());
    return;
  }

  // Versioned assets remain cache-first for fast installed-app launches.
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
      return Response.error();
    }
  })());
});
