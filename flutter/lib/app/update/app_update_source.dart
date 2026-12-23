import 'package:buff_lisa/app/update/app_update_source_native.dart'
    if (dart.library.js_interop) 'package:buff_lisa/app/update/app_update_source_web.dart'
    as impl;

abstract class AppUpdateSource {
  String get message;
  String get actionLabel;

  Stream<void> get onAvailable;

  Future<void> check();

  Future<void> apply();

  void dispose();
}

AppUpdateSource? createAppUpdateSource() => impl.createAppUpdateSource();
