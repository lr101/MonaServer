import 'dart:async';

import 'package:buff_lisa/app/update/app_update_source.dart';
import 'package:flutter/foundation.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:url_launcher/url_launcher.dart';

class PlayStoreUpdateSource implements AppUpdateSource {
  final _available = StreamController<void>.broadcast();
  bool _immediateAllowed = false;

  @override
  String get message =>
      'A new version of Stick-It is available on Google Play.';

  @override
  String get actionLabel => 'Update';

  @override
  Stream<void> get onAvailable => _available.stream;

  @override
  Future<void> check() async {
    try {
      final info = await InAppUpdate.checkForUpdate();
      _immediateAllowed = info.immediateUpdateAllowed;
      switch (info.updateAvailability) {
        case UpdateAvailability.updateAvailable:
          if (!_available.isClosed) _available.add(null);
        case UpdateAvailability.developerTriggeredUpdateInProgress:
          if (_immediateAllowed) await InAppUpdate.performImmediateUpdate();
        case UpdateAvailability.unknown:
        case UpdateAvailability.updateNotAvailable:
          break;
      }
    } catch (_) {
      // External: Google Play is unavailable for sideloaded and local installs.
    }
  }

  @override
  Future<void> apply() async {
    if (_immediateAllowed) {
      try {
        final result = await InAppUpdate.performImmediateUpdate();
        if (result != AppUpdateResult.inAppUpdateFailed) return;
      } catch (_) {}
    }
    try {
      await launchUrl(
        Uri.parse(
          'https://play.google.com/store/apps/details?id=com.TheGermanApps.buff_lisa',
        ),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {}
  }

  @override
  void dispose() => unawaited(_available.close());
}

AppUpdateSource? createAppUpdateSource() =>
    defaultTargetPlatform == TargetPlatform.android
    ? PlayStoreUpdateSource()
    : null;
