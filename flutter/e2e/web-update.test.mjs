import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { once } from 'node:events';
import { mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import { test } from 'node:test';
import { chromium } from '@playwright/test';

import { createStaticServer } from './static_server.mjs';

const flutterRoot = fileURLToPath(new URL('../', import.meta.url));
const run = promisify(execFile);

// A synthetic release bundle: the real generator and worker, with a bootstrap
// that only records which build is running.
async function writeBuild(root, build, { firstFrame = true } = {}) {
  const files = {
    'index.html': '<!doctype html><html><head><title>update probe</title></head>' +
      '<body><script src="flutter_bootstrap.js"></script></body></html>',
    'flutter_bootstrap.js': `window.BUILD = ${JSON.stringify(build)};` +
      (firstFrame ? "window.dispatchEvent(new Event('flutter-first-frame'));" : ''),
    'main.dart.js': `// ${build}`,
    'main.dart.mjs': '// unchanged',
    'main.dart.wasm': 'unchanged',
    'sqlite3.wasm': 'unchanged',
    'drift_worker.js': '// unchanged',
    'assets/config': 'API_HOST=http://127.0.0.1',
  };
  for (const [path, contents] of Object.entries(files)) {
    await mkdir(dirname(join(root, path)), { recursive: true });
    await writeFile(join(root, path), contents);
  }
  await run('dart', ['run', 'tool/generate_offline_web.dart', root], { cwd: flutterRoot });
}

// Stands in for an HTTP cache or CDN that keeps answering with old bytes.
function createServer(staticRoot, stale, staleHits) {
  const files = createStaticServer({ staticRoot });
  const handler = files.listeners('request')[0];
  files.removeAllListeners('request');
  files.on('request', (request, response) => {
    const path = new URL(request.url, 'http://localhost').pathname;
    if (stale.has(path)) {
      staleHits.push(request.url);
      response.writeHead(200, { 'content-type': 'application/javascript' });
      response.end(stale.get(path));
      return;
    }
    handler(request, response);
  });
  return files;
}

async function hasWaitingWorker(page) {
  return page.evaluate(async () => Boolean((await navigator.serviceWorker.getRegistration())?.waiting));
}

async function waitFor(condition) {
  const deadline = Date.now() + 20_000;
  while (!condition()) {
    if (Date.now() > deadline) throw new Error('Condition not reached');
    await new Promise((resolve) => setTimeout(resolve, 50));
  }
}

// Polls across the reloads that an activated update performs.
async function waitForBuild(page, build) {
  const deadline = Date.now() + 20_000;
  for (;;) {
    try {
      if (await page.evaluate(() => window.BUILD) === build) return;
    } catch {
      // The page navigated between polls.
    }
    if (Date.now() > deadline) throw new Error(`Build ${build} did not load`);
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
}

async function hide(page) {
  await page.evaluate(() => {
    Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => 'hidden' });
    document.dispatchEvent(new Event('visibilitychange'));
  });
}

test('an open app moves to a new deployment without mixing builds', { timeout: 120_000 }, async () => {
  const root = await mkdtemp(join(tmpdir(), 'stickit-update-'));
  const stale = new Map();
  const staleHits = [];
  const server = createServer(root, stale, staleHits);
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const url = `http://127.0.0.1:${server.address().port}/`;
  const browser = await chromium.launch();
  try {
    await writeBuild(root, 'A');
    const context = await browser.newContext();
    const page = await context.newPage();
    await page.goto(url);
    await page.waitForFunction(() => Boolean(navigator.serviceWorker.controller), null, { timeout: 20_000 });
    assert.equal(await page.evaluate(() => window.BUILD), 'A');

    // A running app keeps its build while visible, then switches once hidden.
    await writeBuild(root, 'B', { firstFrame: false });
    await page.reload();
    assert.equal(await page.evaluate(() => window.BUILD), 'A');
    await page.waitForFunction(async () =>
      Boolean((await navigator.serviceWorker.getRegistration())?.waiting), null, { timeout: 20_000 });
    assert.equal(await page.evaluate(() => window.BUILD), 'A');
    await hide(page);
    await waitForBuild(page, 'B');

    // A cache that serves another build's file fails verification: the app
    // stays on its complete current build instead of mixing files.
    await writeBuild(root, 'C');
    stale.set('/flutter_bootstrap.js', "window.BUILD = 'B';");
    await page.reload();
    assert.equal(await page.evaluate(() => window.BUILD), 'B');
    await waitFor(() => staleHits.some((hit) => hit.startsWith('/flutter_bootstrap.js?v=')));
    await page.waitForFunction(async () =>
      (await navigator.serviceWorker.getRegistration()).installing === null, null, { timeout: 20_000 });
    assert.equal(await hasWaitingWorker(page), false);
    assert.equal(await page.evaluate(() => window.BUILD), 'B');

    // Once the cache recovers, a page that has not drawn its first frame
    // switches immediately.
    stale.clear();
    await page.reload();
    await waitForBuild(page, 'C');

    // A visible running app offers the update and reloads only on request.
    await page.evaluate(() => {
      window.offers = 0;
      window.__stickItAppUpdate.subscribe(() => { window.offers += 1; });
    });
    assert.equal(await page.evaluate(() => window.__stickItAppUpdate.isReady()), false);
    await writeBuild(root, 'D');
    await page.evaluate(() => window.dispatchEvent(new Event('online')));
    await page.waitForFunction(() => window.offers > 0, null, { timeout: 20_000 });
    assert.equal(await page.evaluate(() => window.__stickItAppUpdate.isReady()), true);
    assert.equal(await page.evaluate(() => window.BUILD), 'C');
    await page.evaluate(() => window.__stickItAppUpdate.apply());
    await waitForBuild(page, 'D');

    const version = await (await fetch(`${url}app-version.json`)).json();
    const scriptURL = await page.evaluate(() => navigator.serviceWorker.controller?.scriptURL);
    assert.equal(new URL(scriptURL).searchParams.get('v'), version.version);
    const caches = await page.evaluate(() => caches.keys());
    assert.deepEqual(caches, [`stickit-app-${version.version}`]);
  } finally {
    await browser.close();
    server.closeAllConnections();
    await new Promise((resolve) => server.close(resolve));
    await rm(root, { recursive: true, force: true });
  }
});
