const CACHE_NAME = '__OFFLINE_CACHE_NAME__';
const CACHE_PREFIX = 'stickit-app-';
const VERSION = '__OFFLINE_VERSION__';
const ASSETS = __OFFLINE_ASSETS__;
const ASSET_PATHS = new Set(Object.keys(ASSETS));
const INSTALL_BATCH = 8;

const SUPPORTS_DART2WASM = (() => {
  try {
    return typeof WebAssembly === 'object' &&
      WebAssembly.validate(new Uint8Array([0,97,115,109,1,0,0,0,1,5,1,95,1,120,0])) &&
      WebAssembly.validate(new Uint8Array([0,97,115,109,1,0,0,0,1,5,1,96,0,1,123,3,2,1,0,10,10,1,8,0,65,0,253,15,253,98,11])) &&
      !WebAssembly.validate(new Uint8Array([0,97,115,109,1,0,0,0,1,4,1,96,0,0,2,23,1,14,119,97,115,109,58,106,115,45,115,116,114,105,110,103,4,99,97,115,116,0,0]), { builtins: ['js-string'] }) &&
      WebAssembly.validate(new Uint8Array([0,97,115,109,1,0,0,0,1,4,1,96,0,0,3,2,1,0,10,13,1,11,0,2,64,31,64,1,2,0,11,11,11]));
  } catch {
    return false;
  }
})();

let cachePromise = null;
function openAppCache() {
  return cachePromise || (cachePromise = caches.open(CACHE_NAME));
}

let reloadLegacyClients = false;

function shouldPrecache(path) {
  if (path === '/assets/NOTICES') return false;
  if (SUPPORTS_DART2WASM) {
    if (path === '/main.dart.js') return false;
    if (path.startsWith('/canvaskit/')) {
      return path === '/canvaskit/skwasm.js' || path === '/canvaskit/skwasm.wasm';
    }
    return true;
  }
  if (path === '/main.dart.wasm' || path === '/main.dart.mjs') return false;
  if (path.startsWith('/canvaskit/')) {
    return path === '/canvaskit/canvaskit.js' ||
      path === '/canvaskit/canvaskit.wasm' ||
      path === '/canvaskit/chromium/canvaskit.js' ||
      path === '/canvaskit/chromium/canvaskit.wasm';
  }
  return true;
}

function assetUrl(path) {
  return new URL(path, self.registration.scope).href;
}

async function sha256(response) {
  const digest = await crypto.subtle.digest('SHA-256', await response.clone().arrayBuffer());
  return Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, '0')).join('');
}

async function reusable(path, previousCaches) {
  for (const cache of previousCaches) {
    const response = await cache.match(assetUrl(path));
    if (response && await sha256(response) === ASSETS[path]) return response;
  }
  return null;
}

// External: an HTTP cache or CDN can answer with a file from another build, so every build uses its own URLs.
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
    const cache = await openAppCache();
    const previousCaches = await Promise.all((await caches.keys())
      .filter((name) => name.startsWith(CACHE_PREFIX) && name !== CACHE_NAME)
      .map((name) => caches.open(name)));
    const paths = Object.keys(ASSETS).filter(shouldPrecache);
    let alreadyCached = 0;
    for (let index = 0; index < paths.length; index += INSTALL_BATCH) {
      const batch = paths.slice(index, index + INSTALL_BATCH);
      const results = await Promise.all(batch.map((path) => cacheAsset(cache, previousCaches, path)));
      alreadyCached += results.filter(Boolean).length;
    }

    const previous = self.registration.active;
    if (!previous) return;
    const previousVersion = new URL(previous.scriptURL).searchParams.get('v');
    const sameBuild = previousVersion === VERSION ||
      (previousVersion === null && alreadyCached === paths.length);
    if (sameBuild) {
      await self.skipWaiting();
    } else if (previousVersion === null) {
      reloadLegacyClients = true;
      await self.skipWaiting();
    }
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
      const cache = await openAppCache();
      const shell = await cache.match(assetUrl('/index.html'));
      return shell || fetch(request);
    })());
    return;
  }

  if (!ASSET_PATHS.has(url.pathname)) return;
  event.respondWith((async () => {
    const cache = await openAppCache();
    const cached = await cache.match(assetUrl(url.pathname));
    if (cached) return cached;
    try {
      const response = await download(url.pathname);
      await cache.put(assetUrl(url.pathname), response.clone());
      return response;
    } catch {
      return fetch(request);
    }
  })());
});
