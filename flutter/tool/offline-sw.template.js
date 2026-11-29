const CACHE_NAME = '__OFFLINE_CACHE_NAME__';
const CACHE_PREFIX = 'stickit-app-';
const VERSION = '__OFFLINE_VERSION__';
// Maps every cached path to the SHA-256 of the file in this exact build.
const ASSETS = __OFFLINE_ASSETS__;
const ASSET_PATHS = new Set(Object.keys(ASSETS));
const INSTALL_BATCH = 8;

// Set during install when the previous worker predates the update protocol.
// Such pages cannot ask for activation, so this worker reloads them itself.
let reloadLegacyClients = false;

function assetUrl(path) {
  return new URL(path, self.registration.scope).href;
}

async function sha256(response) {
  const digest = await crypto.subtle.digest('SHA-256', await response.clone().arrayBuffer());
  return Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, '0')).join('');
}

// Reuses an identical file from an older app cache so an update downloads
// only the files that changed.
async function reusable(path, previousCaches) {
  for (const cache of previousCaches) {
    const response = await cache.match(assetUrl(path));
    if (response && await sha256(response) === ASSETS[path]) return response;
  }
  return null;
}

// The version query gives every build distinct URLs, so an HTTP cache, proxy
// or CDN between browser and server cannot answer with a file from another
// build. The hash check rejects anything that still does.
async function download(path) {
  const url = new URL(path, self.registration.scope);
  url.searchParams.set('v', VERSION);
  const response = await fetch(new Request(url.href, { cache: 'reload', credentials: 'same-origin' }));
  if (!response.ok) throw new Error(`Failed to fetch ${path}: ${response.status}`);
  if (await sha256(response) !== ASSETS[path]) {
    throw new Error(`Fetched ${path} does not belong to app build ${VERSION}`);
  }
  return response;
}

async function cacheAsset(cache, previousCaches, path) {
  if (await cache.match(assetUrl(path))) return true;
  const response = await reusable(path, previousCaches) || await download(path);
  await cache.put(assetUrl(path), response);
  return false;
}

self.addEventListener('install', (event) => {
  event.waitUntil((async () => {
    const cache = await caches.open(CACHE_NAME);
    const previousCaches = await Promise.all((await caches.keys())
      .filter((name) => name.startsWith(CACHE_PREFIX) && name !== CACHE_NAME)
      .map((name) => caches.open(name)));
    const paths = Object.keys(ASSETS);
    let alreadyCached = 0;
    for (let index = 0; index < paths.length; index += INSTALL_BATCH) {
      const batch = paths.slice(index, index + INSTALL_BATCH);
      const results = await Promise.all(batch.map((path) => cacheAsset(cache, previousCaches, path)));
      alreadyCached += results.filter(Boolean).length;
    }

    const previous = self.registration.active;
    if (!previous) return; // First install activates without waiting.
    const previousVersion = new URL(previous.scriptURL).searchParams.get('v');
    const sameBuild = previousVersion === VERSION ||
      (previousVersion === null && alreadyCached === paths.length);
    if (sameBuild) {
      // Re-registration of the running build: nothing visible changes.
      await self.skipWaiting();
    } else if (previousVersion === null) {
      reloadLegacyClients = true;
      await self.skipWaiting();
    }
    // Otherwise wait until an open page reports a safe moment to switch.
  })());
});

self.addEventListener('message', (event) => {
  if (event.data && event.data.type === 'activate-update') {
    event.waitUntil(self.skipWaiting());
  }
});

self.addEventListener('activate', (event) => {
  const activation = (async () => {
    for (const name of await caches.keys()) {
      if (name.startsWith(CACHE_PREFIX) && name !== CACHE_NAME) {
        await caches.delete(name);
      }
    }
    await self.clients.claim();
  })();
  event.waitUntil(activation);
  if (reloadLegacyClients) {
    reloadLegacyClients = false;
    // Navigate only after activation: fetch events, including the reload's
    // own requests, are queued until the activate event settles.
    activation.then(async () => {
      const windows = await self.clients.matchAll({ type: 'window' });
      await Promise.all(windows.map((client) => client.navigate(client.url).catch(() => null)));
    }).catch(() => {});
  }
});

self.addEventListener('fetch', (event) => {
  const request = event.request;
  if (request.method !== 'GET') return;
  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;
  if (/^\/(?:api|public|monaserver|swagger-ui)(?:\/|$)/.test(url.pathname) ||
      url.pathname === '/healthz') return;

  if (request.mode === 'navigate') {
    event.respondWith((async () => {
      const shell = await caches.match(assetUrl('/index.html'), { cacheName: CACHE_NAME });
      return shell || fetch(request);
    })());
    return;
  }

  if (!ASSET_PATHS.has(url.pathname)) return;
  event.respondWith((async () => {
    const cached = await caches.match(assetUrl(url.pathname), { cacheName: CACHE_NAME });
    return cached || fetch(request);
  })());
});
