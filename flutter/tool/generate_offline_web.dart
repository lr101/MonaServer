import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

/// Build identifier served without caching; see [generateOfflineWeb].
const versionFile = 'app-version.json';

/// Page-side update protocol injected into the release `index.html`.
///
/// The page reads [versionFile] with a unique URL, so no HTTP cache between
/// browser and server can hide a deployment, and registers the worker under
/// `offline-sw.js?v=<build>`. A changed URL makes the browser install the new
/// worker even if an intermediary still holds the old script. The installed
/// worker waits until the app is safe to replace: before Flutter draws its
/// first frame, or while the page is hidden. While the app is visible, it
/// offers the reload in a popup through `window.__stickItAppUpdate` instead.
/// Activation then reloads every open page onto the new build.
const _registrationScript = r'''
(function () {
  if (!('serviceWorker' in navigator)) return;
  var container = navigator.serviceWorker;
  var controlled = Boolean(container.controller);
  var started = false;
  var reloading = false;
  var registration = null;
  var checkInterval = 15 * 60 * 1000;
  var listeners = [];

  function reload() {
    if (reloading) return;
    reloading = true;
    window.location.reload();
  }

  function isReady() {
    return Boolean(started && container.controller &&
      registration && registration.waiting);
  }

  function notifyReady() {
    if (!isReady()) return;
    listeners.slice().forEach(function (listener) {
      try { listener(); } catch (_) {}
    });
  }

  container.addEventListener('controllerchange', function () {
    if (!controlled) { controlled = true; return; }
    reload();
  });

  function activateWaiting() {
    var waiting = registration && registration.waiting;
    if (!waiting || !container.controller) return;
    if (!started || document.visibilityState === 'hidden') {
      waiting.postMessage({ type: 'activate-update' });
    } else {
      notifyReady();
    }
  }

  window.__stickItAppUpdate = {
    isReady: isReady,
    subscribe: function (listener) {
      listeners.push(listener);
      return function () {
        listeners = listeners.filter(function (item) { return item !== listener; });
      };
    },
    // Activation triggers controllerchange, which reloads. The timer covers a
    // worker that another tab already activated or that never responds.
    apply: function () {
      var waiting = registration && registration.waiting;
      if (waiting) waiting.postMessage({ type: 'activate-update' });
      setTimeout(reload, waiting ? 5000 : 0);
    }
  };

  function track(worker) {
    if (!worker) return;
    worker.addEventListener('statechange', function () {
      if (worker.state === 'installed') activateWaiting();
    });
  }

  function watch(next) {
    if (!next || next === registration) return;
    registration = next;
    track(next.installing);
    next.addEventListener('updatefound', function () { track(next.installing); });
  }

  function register() {
    return fetch('app-version.json?t=' + Date.now(), { cache: 'no-store' })
      .then(function (response) {
        if (!response.ok) throw new Error('version ' + response.status);
        return response.json();
      })
      .then(function (body) {
        if (!/^[0-9a-f]{64}$/.test(body && body.version)) throw new Error('version');
        return container.register('offline-sw.js?v=' + body.version);
      })
      .catch(function () {
        // Offline or no version file: keep the installed build.
        return container.getRegistration().then(function (existing) {
          return existing || container.register('offline-sw.js');
        });
      })
      .then(function (next) { watch(next); activateWaiting(); })
      .catch(function () {});
  }

  window.addEventListener('flutter-first-frame', function () { started = true; });
  document.addEventListener('visibilitychange', function () {
    if (document.visibilityState === 'hidden') activateWaiting();
    else register();
  });
  window.addEventListener('online', register);
  setInterval(function () {
    if (document.visibilityState === 'visible') register();
  }, checkInterval);
  register();
})();
''';

/// Writes a service worker for the exact Flutter release bundle in [build].
///
/// The worker caches every file of this build under a content-derived version
/// and verifies each file's SHA-256 while installing, so a stale copy from any
/// intermediate cache cannot mix builds. [versionFile] publishes that version.
Future<void> generateOfflineWeb(Directory build, {File? workerTemplate}) async {
  final index = File('${build.path}/index.html');
  final source = await index.readAsString();
  const marker = '<!-- generated-offline-registration -->';
  if (!source.contains(marker)) {
    if (!source.contains('</head>')) {
      throw StateError('Missing </head> in offline web index');
    }
    const registration = '$marker\n<script>$_registrationScript</script>\n';
    await index.writeAsString(
      source.replaceFirst('</head>', '$registration</head>'),
    );
  }
  final root = build.absolute.path;
  final files = await build
      .list(recursive: true, followLinks: false)
      .where((entry) => entry is File)
      .cast<File>()
      .toList();

  final assets = <String, String>{};
  for (final file in files) {
    final relative = file.absolute.path
        .substring(root.length + 1)
        .replaceAll(Platform.pathSeparator, '/');
    if (relative == 'offline-sw.js' ||
        relative == versionFile ||
        relative == 'flutter_service_worker.js' ||
        relative.endsWith('.map') ||
        relative.endsWith('.symbols')) {
      continue;
    }
    assets['/$relative'] = sha256.convert(await file.readAsBytes()).toString();
  }

  const required = [
    '/index.html',
    '/flutter_bootstrap.js',
    '/main.dart.js',
    '/main.dart.mjs',
    '/main.dart.wasm',
    '/sqlite3.wasm',
    '/drift_worker.js',
    '/assets/config',
  ];
  for (final path in required) {
    if (!assets.containsKey(path)) {
      throw StateError('Missing required offline web asset: $path');
    }
  }

  final paths = assets.keys.toList()..sort();
  final contents = paths.map((path) => '$path:${assets[path]}').join('\n');
  final version = sha256.convert(utf8.encode(contents)).toString();
  final template = await (workerTemplate ?? File('tool/offline-sw.template.js'))
      .readAsString();
  final worker = template
      .replaceAll('__OFFLINE_CACHE_NAME__', 'stickit-app-$version')
      .replaceAll('__OFFLINE_VERSION__', version)
      .replaceAll(
        '__OFFLINE_ASSETS__',
        jsonEncode({for (final path in paths) path: assets[path]}),
      );
  await File('${build.path}/offline-sw.js').writeAsString(worker);
  // Open pages poll this uncached file to learn about a newer deployment.
  await File('${build.path}/$versionFile')
      .writeAsString('${jsonEncode({'version': version})}\n');
}

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln(
      'Usage: dart run tool/generate_offline_web.dart <build/web>',
    );
    exitCode = 64;
    return;
  }
  await generateOfflineWeb(Directory(args.single));
}
