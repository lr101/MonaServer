import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tool/generate_offline_web.dart';

void main() {
  test('debug shell does not register the generated release worker', () async {
    final source = await File('web/index.html').readAsString();
    expect(source, isNot(contains('offline-sw.js')));
  });

  test(
    'offline worker caches release assets and versions their contents',
    () async {
      final build = await Directory.systemTemp.createTemp('offline-web-build-');
      addTearDown(() => build.delete(recursive: true));

      Future<void> put(String path, String contents) async {
        final file = File('${build.path}/$path');
        await file.parent.create(recursive: true);
        await file.writeAsString(contents);
      }

      await put('index.html', '<html><head></head></html>');
      await put('flutter_bootstrap.js', 'bootstrap');
      await put('main.dart.js', 'javascript build');
      await put('main.dart.mjs', 'wasm bootstrap');
      await put('main.dart.wasm', 'wasm build');
      await put('sqlite3.wasm', 'database');
      await put('drift_worker.js', 'worker');
      await put('assets/config', 'API_HOST=example');
      await put('assets/images/logo.png', 'image');
      await put('main.dart.js.map', 'debug map');

      await generateOfflineWeb(build);
      final firstIndex = await File('${build.path}/index.html').readAsString();
      expect(firstIndex, contains("'offline-sw.js?v=' + body.version"));
      expect(firstIndex, contains("'app-version.json?t=' + Date.now()"));
      final first = await File('${build.path}/offline-sw.js').readAsString();
      for (final path in [
        '/index.html',
        '/flutter_bootstrap.js',
        '/main.dart.js',
        '/main.dart.mjs',
        '/main.dart.wasm',
        '/sqlite3.wasm',
        '/drift_worker.js',
        '/assets/config',
        '/assets/images/logo.png',
      ]) {
        expect(first, contains('"$path"'));
      }
      expect(first, isNot(contains('main.dart.js.map')));
      final firstVersion = await File('${build.path}/app-version.json')
          .readAsString();
      final version = RegExp('"version":"([0-9a-f]{64})"')
          .firstMatch(firstVersion)!
          .group(1)!;
      expect(first, contains("const VERSION = '$version';"));
      expect(first, contains("'stickit-app-$version'"));
      expect(first, isNot(contains('"/app-version.json"')));
      expect(first, isNot(contains('__OFFLINE_')));
      // Each asset carries the SHA-256 the worker verifies while installing.
      expect(
        first,
        contains(
          '"/main.dart.js":'
          '"${sha256.convert(utf8.encode('javascript build'))}"',
        ),
      );

      await put('main.dart.js', 'changed javascript build');
      await generateOfflineWeb(build);
      final secondIndex = await File('${build.path}/index.html').readAsString();
      expect(
        '<!-- generated-offline-registration -->'
            .allMatches(secondIndex)
            .length,
        1,
      );
      final second = await File('${build.path}/offline-sw.js').readAsString();
      expect(second, isNot(first));
      expect(second, contains('"/main.dart.js"'));
      final secondVersion = await File('${build.path}/app-version.json')
          .readAsString();
      expect(secondVersion, isNot(firstVersion));
    },
  );
}
