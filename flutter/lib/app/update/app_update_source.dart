import 'package:buff_lisa/app/update/app_update_source_native.dart'
    if (dart.library.js_interop) 'package:buff_lisa/app/update/app_update_source_web.dart'
    as impl;

/// Platform hook that detects and installs newer Stick-It releases.
abstract class AppUpdateSource {
  String get message;
  String get actionLabel;

  /// Emits whenever an update is ready to offer; may repeat for one release.
  Stream<void> get onAvailable;

  /// Looks for an update and reports it through [onAvailable]. Never throws.
  Future<void> check();

  /// Installs the update. The app normally restarts or reloads as a result.
  Future<void> apply();

  void dispose();
}

/// Returns null on platforms without an update channel.
AppUpdateSource? createAppUpdateSource() => impl.createAppUpdateSource();
