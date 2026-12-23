import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:buff_lisa/app/update/app_update_source.dart';
import 'package:web/web.dart' as web;

/// Page-side bridge injected by `tool/generate_offline_web.dart`.
extension type _AppUpdateBridgeJs._(JSObject _) implements JSObject {
  external bool isReady();
  external void apply();
  external JSFunction subscribe(JSFunction callback);
}

/// Reports a new build once the service worker has fully downloaded it.
class WebUpdateSource implements AppUpdateSource {
  WebUpdateSource._(this._bridge) {
    _unsubscribe = _bridge.subscribe(_report.toJS);
  }

  final _AppUpdateBridgeJs _bridge;
  final _available = StreamController<void>.broadcast();
  late final JSFunction _unsubscribe;

  void _report() {
    if (!_available.isClosed) _available.add(null);
  }

  @override
  String get message => 'A new version of Stick-It is ready. Reload to use it.';

  @override
  String get actionLabel => 'Reload now';

  @override
  Stream<void> get onAvailable => _available.stream;

  // The page script polls for deployments itself; only read its state here.
  @override
  Future<void> check() async {
    if (_bridge.isReady()) _report();
  }

  @override
  Future<void> apply() async => _bridge.apply();

  @override
  void dispose() {
    _unsubscribe.callAsFunction();
    unawaited(_available.close());
  }
}

/// Debug builds have no generated worker and therefore no bridge.
AppUpdateSource? createAppUpdateSource() {
  final raw = web.window.getProperty<JSAny?>('__stickItAppUpdate'.toJS);
  if (raw.isUndefinedOrNull) return null;
  return WebUpdateSource._(raw! as _AppUpdateBridgeJs);
}
