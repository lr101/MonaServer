import 'dart:async';
import 'dart:io';

import 'package:buff_lisa/app/app.dart';
import 'package:buff_lisa/app/app_configuration.dart';
import 'package:buff_lisa/app/app_links.dart';
import 'package:buff_lisa/app/email_link_launch.dart';
import 'package:buff_lisa/app/native_app_link_source.dart';
import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/data/config/api_host.dart';
import 'package:buff_lisa/data/database/database.dart';
import 'package:buff_lisa/data/repository/drift_repo.dart';
import 'package:buff_lisa/data/repository/global_data_repository.dart';
import 'package:buff_lisa/data/service/remote_image_cache.dart';
import 'package:buff_lisa/data/service/shared_preferences_service.dart';
import 'package:buff_lisa/features/email_login/data/email_login_providers.dart';
import 'package:buff_lisa/firebase_options.dart';
import 'package:buff_lisa/util/core/cache_migrator.dart';
import 'package:buff_lisa/widgets/custom_marker/data/default_group_image.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_map_tile_caching/flutter_map_tile_caching.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

export 'package:buff_lisa/app/failure_reporting.dart'
    show launchWithFailureReporting;

Future<Map<String, String>> loadAppEnvironment() async {
  const isProduction = bool.fromEnvironment('dart.vm.product');
  await dotenv.load(fileName: isProduction ? 'config' : 'config.dev');
  final environment = Map<String, String>.of(dotenv.env);
  const apiHostFromPage = bool.fromEnvironment('API_HOST_FROM_PAGE');
  if (kIsWeb && apiHostFromPage) {
    environment['API_HOST'] = resolveApiHost(
      configuredHost: environment['API_HOST'],
      pageOrigin: Uri.base.origin,
    );
  }
  return environment;
}

Future<EmailLinkLaunchData?> captureProductionEmailLinkLaunch() =>
    captureInitialEmailLink();

Future<AppLaunchData?> captureProductionAppLaunch() async {
  if (kIsWeb) {
    final emailLink = await captureProductionEmailLinkLaunch();
    return emailLink == null ? null : AppLaunchData(emailLink: emailLink);
  }

  final uri = await NativeAppLinkSource.instance.getInitialLink();
  final launch = AppLaunchData.fromUri(uri);
  return launch.emailLink == null && launch.groupInviteLocation == null
      ? null
      : launch;
}

Future<Widget> initializeApplication(
  AppConfiguration configuration, {
  AppLaunchData? launchData,
}) async {
  dotenv.env['API_HOST'] = configuration.apiHost;
  CachedNetworkImageProvider.defaultCacheManager =
      createRemoteImageCacheManager();
  final imageCache = PaintingBinding.instance.imageCache;
  if (kIsWeb) {
    if (imageCache.maximumSizeBytes > (64 << 20)) {
      imageCache.maximumSizeBytes = 64 << 20;
    }
  } else if (imageCache.maximumSizeBytes < (150 << 20)) {
    imageCache.maximumSizeBytes = 150 << 20;
  }

  Future<void> initTileStore() async {
    if (kIsWeb) return;
    try {
      await FMTCObjectBoxBackend().initialise();
      final mgmt = const FMTCStore('tileStore').manage;
      final ready = await mgmt.ready;
      if (!ready) await mgmt.create(maxLength: 2000);
    } catch (error, stack) {
      reportFailure(FailureSite.tileStore, error, stack);
      final dir = Directory(
        path.join(
          (await getApplicationDocumentsDirectory()).absolute.path,
          'fmtc',
        ),
      );
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
      await FMTCObjectBoxBackend().initialise();
      await const FMTCStore('tileStore').manage.create(maxLength: 2000);
    }
  }

  final defaultGroupImageFuture = rootBundle.load('assets/image/pin_border.png');
  final defaultErrorImageFuture = rootBundle.load(
    'assets/image/profile_blank.jpg',
  );
  final tileStoreFuture = initTileStore();
  final firebaseFuture = kIsWeb
      ? Future<void>.value()
      : Firebase.initializeApp(
          options: DefaultFirebaseOptions.currentPlatform,
        ).then((_) => FirebaseMessaging.instance.setAutoInitEnabled(true));

  final sharedPreferences = await SharedPreferences.getInstance();
  final cacheMigrator = CacheMigrator(
    prefs: sharedPreferences,
    latestVersion: 2,
  );
  await cacheMigrator.noDatabaseMigrate();

  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  final database = AppDatabase();

  try {
    if (kIsWeb) {
      unawaited(
        database.customSelect('SELECT 1').get().then<void>((_) {}).catchError((
          Object error,
          StackTrace stack,
        ) {
          reportFailure(FailureSite.startup, error, stack);
        }),
      );
    }

    const storage = SecureStorage();

    final (
      globalData,
      defaultGroupImageData,
      defaultErrorImageData,
      _,
      _,
    ) = await (
      GlobalDataRepository.get(sharedPreferences, storage),
      defaultGroupImageFuture,
      defaultErrorImageFuture,
      tileStoreFuture,
      firebaseFuture,
    ).wait;
    final defaultGroupImage = defaultGroupImageData.buffer.asUint8List();
    final defaultErrorImage = defaultErrorImageData.buffer.asUint8List();

    return ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(sharedPreferences),
        secureStorageProvider.overrideWithValue(storage),
        globalDataOnceProvider.overrideWithValue(globalData),
        defaultGroupPinImageProvider.overrideWithValue(defaultGroupImage),
        defaultErrorImageProvider.overrideWithValue(defaultErrorImage),
        driftRepoProvider.overrideWithValue(database),
        emailLinkLaunchDataProvider.overrideWithValue(launchData?.emailLink),
        appLaunchDataProvider.overrideWithValue(launchData),
        appLinkEventsProvider.overrideWithValue(
          kIsWeb
              ? const Stream<Uri>.empty()
              : NativeAppLinkSource.instance.events,
        ),
      ],
      child: const MyApp(),
    );
  } catch (_) {
    await database.close();
    rethrow;
  }
}
