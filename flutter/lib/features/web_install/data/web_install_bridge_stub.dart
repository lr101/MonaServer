import 'package:buff_lisa/features/web_install/data/web_install_bridge.dart';
import 'package:buff_lisa/features/web_install/domain/web_install_models.dart';

class _StubWebInstallBridge implements WebInstallBridge {
  @override
  bool get isWebPlatform => false;

  @override
  bool get isStandalone => false;

  @override
  bool get canPromptInstall => false;

  @override
  WebInstallPlatform get platform => WebInstallPlatform.unsupported;

  @override
  Stream<void> get onStateChanged => const Stream<void>.empty();

  @override
  Future<WebInstallOutcome> promptInstall() async =>
      WebInstallOutcome.unavailable;

  @override
  void dispose() {}
}

WebInstallBridge createWebInstallBridge() => _StubWebInstallBridge();
