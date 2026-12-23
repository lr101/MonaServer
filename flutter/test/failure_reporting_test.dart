import 'dart:async';
import 'dart:io';

import 'package:buff_lisa/app/bootstrap.dart';
import 'package:buff_lisa/app/failure_reporting.dart';
import 'package:buff_lisa/core/async/settled.dart';
import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/core/sync/sync_coordinator.dart';
import 'package:buff_lisa/data/config/openapi_config.dart';
import 'package:buff_lisa/data/diagnostics/failure_classifier.dart';
import 'package:buff_lisa/data/repository/image_repository.dart';
import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/bootstrap_sync_service.dart';
import 'package:buff_lisa/data/service/photo_library.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:openapi/api.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/failure_reports.dart';

class _SecretException implements Exception {
  @override
  String toString() =>
      'https://api.test/pin/42?token=s3cret alice@example.com 48.137,11.575';
}

class _BrokenException implements Exception {
  @override
  String toString() => throw StateError('no text');
}

class _Preferences implements SharedPreferences {
  _Preferences(this.save);

  final Future<bool> Function() save;

  @override
  Future<bool> setString(String key, String value) => save();

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  test('release output holds only site, category and type', () {
    final reports = captureFailureReports();
    reportFailure(FailureSite.sync, _SecretException(), StackTrace.current);
    expect(
      describeFailure(reports.single, releaseMode: true),
      'failure site=sync category=unexpected type=_SecretException',
    );
    expect(
      describeFailure(reports.single, releaseMode: false),
      allOf(contains('s3cret'), contains('failure_reporting_test.dart')),
    );
  });

  test('a site and category repeat only after five minutes', () {
    var now = DateTime(2026);
    final reports = captureFailureReports(now: () => now);
    void fail(FailureSite site, Object error) =>
        reportFailure(site, error, StackTrace.empty);

    fail(FailureSite.sync, StateError('a'));
    fail(FailureSite.sync, ArgumentError('b'));
    expect(reports, hasLength(1));
    fail(FailureSite.sync, const FormatException());
    fail(FailureSite.startup, StateError('a'));
    expect(reports, hasLength(3));
    now = now.add(const Duration(minutes: 4, seconds: 59));
    fail(FailureSite.sync, StateError('a'));
    expect(reports, hasLength(3));
    now = now.add(const Duration(seconds: 1));
    fail(FailureSite.sync, StateError('a'));
    expect(reports, hasLength(4));
  });

  test('a broken reporter never throws into the app', () {
    installFailureReporter(
      FailureReporter(
        classify: classifyFailure,
        now: DateTime.now,
        write: (report) => describeFailure(report, releaseMode: false),
      ),
    );
    reportFailure(FailureSite.sync, _BrokenException(), StackTrace.empty);

    final reports = captureFailureReports();
    reportFailure(FailureSite.sync, _BrokenException(), StackTrace.empty);
    expect(reports, hasLength(1));
  });

  test('routine failures are not classified for reporting', () {
    const key = BatchReadKey(BatchReadKind.pinImage, 'p');
    for (final error in [
      TimeoutException('slow'),
      const SocketException('offline'),
      const HandshakeException('captive portal'),
      http.ClientException('offline'),
      ApiException.withInner(
        400,
        'offline',
        const SocketException('offline'),
        StackTrace.empty,
      ),
      ApiException(408, null),
      ApiException(429, null),
      ApiException(503, null),
      const BatchReadFailure(key, 502),
      const BatchReadFailure(key, 404),
      const BatchReadDisposedException(),
      const PhotoRevokedException(),
      const ImageDownloadException(404),
      const PermissionDeniedException('no'),
      const LocationServiceDisabledException(),
      const InvalidRefreshCredentialsException(),
      NetworkImageLoadException(statusCode: 404, uri: Uri()),
    ]) {
      expect(classifyFailure(error), isNull, reason: '$error');
    }
  });

  test('unexpected failures get a category', () {
    const key = BatchReadKey(BatchReadKind.pinImage, 'p');
    for (final (error, category) in [
      (ApiException(400, null), FailureCategory.rejected),
      (ApiException(500, null), FailureCategory.server),
      (const BatchReadFailure(key, 403), FailureCategory.rejected),
      (const ImageDownloadException(403), FailureCategory.rejected),
      (const FileSystemException('full'), FailureCategory.storage),
      (const FormatException('bad'), FailureCategory.malformedData),
      (PlatformException(code: 'x'), FailureCategory.platform),
      (MissingPluginException(), FailureCategory.platform),
      (StateError('bug'), FailureCategory.programming),
      (Exception('?'), FailureCategory.unexpected),
    ]) {
      expect(classifyFailure(error), category, reason: '$error');
    }
  });

  group('global hooks', () {
    late FlutterExceptionHandler? originalFlutter;
    late bool Function(Object, StackTrace)? originalPlatform;
    late List<FlutterErrorDetails> presented;

    setUp(() {
      originalFlutter = FlutterError.onError;
      originalPlatform = PlatformDispatcher.instance.onError;
      presented = [];
      FlutterError.onError = presented.add;
    });
    tearDown(() {
      FlutterError.onError = originalFlutter;
      PlatformDispatcher.instance.onError = originalPlatform;
    });

    for (final releaseMode in [true, false]) {
      test('report framework and async errors, release $releaseMode', () {
        final reports = captureFailureReports();
        installFailureHooks(releaseMode: releaseMode);

        FlutterError.reportError(
          FlutterErrorDetails(exception: StateError('build')),
        );
        final handled = PlatformDispatcher.instance.onError!(
          StateError('async'),
          StackTrace.empty,
        );

        expect(reports.map((report) => report.site), [
          FailureSite.flutterFramework,
          FailureSite.uncaughtAsync,
        ]);
        expect(presented, hasLength(releaseMode ? 0 : 1));
        expect(handled, releaseMode);
      });
    }

    for (final releaseMode in [true, false]) {
      test('guard unawaited futures once, release $releaseMode', () async {
        final reports = captureFailureReports();
        installFailureHooks(releaseMode: releaseMode);
        final presentError = FlutterError.presentError;
        addTearDown(() => FlutterError.presentError = presentError);
        FlutterError.presentError = presented.add;
        final launched = Completer<void>();
        guardUncaughtFailures(() async {
          await Future<void>.delayed(Duration.zero);
          unawaited(Future<void>.error(StateError('dropped')));
          Timer.run(launched.complete);
        }, releaseMode: releaseMode);
        await launched.future;
        expect(reports.single.site, FailureSite.uncaughtAsync);
        expect(presented, hasLength(releaseMode ? 0 : 1));
      });
    }

    test('skip errors Flutter marks as silent', () {
      final reports = captureFailureReports();
      installFailureHooks(releaseMode: true);
      FlutterError.reportError(
        FlutterErrorDetails(exception: StateError('image'), silent: true),
      );
      expect(reports, isEmpty);
    });
  });

  test('startup failures are reported and startup still continues', () async {
    final reports = captureFailureReports();
    var initialized = false;
    await bootstrapApplication<String>(
      apiHostOverride: '',
      loadConfiguration: () async => {'API_HOST': 'https://api.example'},
      captureLaunchData: () async => throw StateError('link'),
      initializeWithLaunchData: (_, launchData) async {
        initialized = launchData == null;
        throw StateError('database');
      },
      initialize: (_) async => const SizedBox(),
    );
    expect(initialized, isTrue);
    expect(reports.map((report) => report.site), [
      FailureSite.launchLink,
      FailureSite.startup,
    ]);
  });

  test('a failed session expiry is reported and still rejects', () async {
    final reports = captureFailureReports();
    final manager = AccessTokenManager(
      refreshAccessToken: () async =>
          throw ApiException(410, 'refresh token expired'),
      onInvalidCredentials: () async => throw StateError('storage'),
    );
    addTearDown(manager.dispose);
    await expectLater(
      manager.refresh(),
      throwsA(isA<InvalidRefreshCredentialsException>()),
    );
    expect(reports.single.site, FailureSite.sessionExpiry);
  });

  for (final (name, save) in [
    ('fails later', () => Future<bool>.error(StateError('disk'))),
    ('returns false', () => Future.value(false)),
  ]) {
    test('achievements are reported when saving $name', () async {
      final reports = captureFailureReports();
      final cache = BootstrapSeedCache(sharedPreferences: _Preferences(save));
      addTearDown(cache.dispose);
      await cache.persistAchievements('user', const []);
      expect(reports.single.site, FailureSite.achievementCache);
    });
  }

  testWidgets('automatic sync retries stay quiet offline and report bugs', (
    tester,
  ) async {
    final reports = captureFailureReports(now: () => DateTime(2026));
    Object error = const SocketException('offline');
    var runs = 0;
    final coordinator = SyncCoordinator(
      sync: (_) async {
        runs++;
        throw error;
      },
    );
    addTearDown(coordinator.dispose);
    await expectLater(
      coordinator.setSession(Object()),
      throwsA(isA<SocketException>()),
    );
    await tester.pump(const Duration(seconds: 3));
    expect(runs, 2);
    expect(reports, isEmpty);
    error = StateError('bug');
    await tester.pump(const Duration(seconds: 10));
    await tester.pump(const Duration(seconds: 30));
    expect(runs, 4);
    expect(reports.single.site, FailureSite.sync);
  });

  test('settled waits for a failed operation and lets a queue go on', () async {
    final first = Completer<void>();
    final order = <String>[];
    final next = settled(first.future).then((_) => order.add('next'));
    await Future<void>.delayed(Duration.zero);
    expect(order, isEmpty);
    first.completeError(StateError('failed'));
    await next;
    expect(order, ['next']);
  });
}
