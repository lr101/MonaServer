import 'package:buff_lisa/features/web_install/data/web_install_bridge_stub.dart'
    if (dart.library.js_interop) 'package:buff_lisa/features/web_install/data/web_install_bridge_web.dart'
    as impl;
import 'package:buff_lisa/features/web_install/domain/web_install_models.dart';

abstract class WebInstallBridge {
  bool get isWebPlatform;
  bool get isStandalone;
  bool get canPromptInstall;
  WebInstallPlatform get platform;
  Stream<void> get onStateChanged;

  Future<WebInstallOutcome> promptInstall();
  void dispose();
}

WebInstallBridge createWebInstallBridge() => impl.createWebInstallBridge();
