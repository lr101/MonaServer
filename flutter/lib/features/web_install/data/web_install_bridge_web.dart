import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/features/web_install/data/web_install_bridge.dart';
import 'package:buff_lisa/features/web_install/domain/web_install_models.dart';
import 'package:web/web.dart' as web;

extension type _PwaInstallBridgeJs._(JSObject _) implements JSObject {
  external bool isStandalone();
  external bool canPrompt();
  external JSPromise<JSString> prompt();
  external JSFunction subscribe(JSFunction callback);
}

class _BrowserWebInstallBridge implements WebInstallBridge {
  _BrowserWebInstallBridge()
    : _platform = classifyWebInstallPlatform(
        userAgent: web.window.navigator.userAgent,
        maxTouchPoints: web.window.navigator.maxTouchPoints,
      ) {
    final bridge = _readBridge();
    if (bridge != null) {
      _unsubscribe = bridge.subscribe(
        (() {
          if (!_changes.isClosed) _changes.add(null);
        }).toJS,
      );
    }
  }

  final WebInstallPlatform _platform;
  final StreamController<void> _changes = StreamController<void>.broadcast();
  JSFunction? _unsubscribe;

  _PwaInstallBridgeJs? _readBridge() {
    final raw = web.window.getProperty<JSAny?>('__stickItPwaInstall'.toJS);
    if (raw == null || raw.isUndefinedOrNull) return null;
    return raw as _PwaInstallBridgeJs;
  }

  bool _fallbackIsStandalone() {
    if (web.window.matchMedia('(display-mode: standalone)').matches ||
        web.window
            .matchMedia('(display-mode: window-controls-overlay)')
            .matches) {
      return true;
    }
    final standalone = web.window.navigator.getProperty<JSAny?>(
      'standalone'.toJS,
    );
    return standalone != null &&
        standalone.isA<JSBoolean>() &&
        (standalone as JSBoolean).toDart;
  }

  @override
  bool get isWebPlatform => true;

  @override
  bool get isStandalone =>
      _readBridge()?.isStandalone() ?? _fallbackIsStandalone();

  @override
  bool get canPromptInstall => _readBridge()?.canPrompt() ?? false;

  @override
  WebInstallPlatform get platform => _platform;

  @override
  Stream<void> get onStateChanged => _changes.stream;

  @override
  Future<WebInstallOutcome> promptInstall() async {
    final bridge = _readBridge();
    if (bridge == null) return WebInstallOutcome.unavailable;
    try {
      final result = (await bridge.prompt().toDart).toDart;
      switch (result) {
        case 'accepted':
          return WebInstallOutcome.accepted;
        case 'dismissed':
          return WebInstallOutcome.dismissed;
        default:
          return WebInstallOutcome.unavailable;
      }
    } catch (_) {
      return WebInstallOutcome.unavailable;
    }
  }

  @override
  void dispose() {
    final unsubscribe = _unsubscribe;
    _unsubscribe = null;
    if (unsubscribe != null) {
      try {
        unsubscribe.callAsFunction();
      } catch (error, stack) {
        reportFailure(FailureSite.webInstall, error, stack);
      }
    }
    unawaited(_changes.close());
  }
}

WebInstallBridge createWebInstallBridge() => _BrowserWebInstallBridge();
