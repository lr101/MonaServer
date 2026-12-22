import 'dart:async';

/// Serializes explicit sync triggers and fences follow-up work by session.
/// This is an in-process coordinator, not a durable upload queue.
class SyncCoordinator {
  SyncCoordinator({
    required this.sync,
    DateTime Function()? now,
    this.resumeCooldown = const Duration(minutes: 1),
    this.retryDelays = defaultRetryDelays,
  }) : _now = now ?? DateTime.now;

  /// A failed first sync leaves a new or cleared account without data, so it is
  /// repeated before waiting for the next resume or manual refresh.
  static const defaultRetryDelays = [
    Duration(seconds: 3),
    Duration(seconds: 10),
    Duration(seconds: 30),
    Duration(minutes: 2),
  ];

  final List<Duration> retryDelays;
  final Future<void> Function(bool Function() isCurrent) sync;
  final DateTime Function() _now;
  final Duration resumeCooldown;
  Object? _session;
  int _epoch = 0;
  int? _runningEpoch;
  DateTime? _lastStarted;
  Future<void>? _inFlight;
  bool _disposed = false;
  Timer? _retry;
  int _failures = 0;

  void _resetRetries() {
    _retry?.cancel();
    _retry = null;
    _failures = 0;
  }

  void _scheduleRetry() {
    if (_failures >= retryDelays.length) return;
    _retry = Timer(retryDelays[_failures++], () {
      // SyncState reports the failure; there is no caller to receive it.
      unawaited(_request(force: true).catchError((Object _) {}));
    });
  }

  Future<void> setSession(Object? session) {
    if (_disposed || identical(session, _session)) return Future.value();
    _session = session;
    _epoch++;
    _resetRetries();
    _lastStarted = null;
    return _request(force: true);
  }

  Future<void> refresh() {
    _resetRetries();
    return _request(force: true);
  }

  Future<void> resume() {
    // Retries give up after a while. Coming back to the app starts them again.
    if (_retry?.isActive != true) _failures = 0;
    return _request(force: false);
  }

  Future<void> _request({required bool force}) {
    if (_disposed || _session == null) return Future.value();
    final epoch = _epoch;
    final running = _inFlight;
    if (running != null) {
      if (_runningEpoch == epoch) return running;
      // A new account waits for old transport work to finish. Old failures do
      // not prevent the replacement session from getting its initial sync.
      return running
          .then<void>((_) {}, onError: (Object _, StackTrace _) {})
          .then<void>((_) {
            if (_disposed || epoch != _epoch) return Future<void>.value();
            return _request(force: force);
          });
    }
    final now = _now();
    if (!force &&
        _lastStarted != null &&
        now.difference(_lastStarted!) < resumeCooldown) {
      return Future.value();
    }
    _retry?.cancel();
    _lastStarted = now;
    _runningEpoch = epoch;
    bool isCurrent() => !_disposed && _session != null && epoch == _epoch;
    return _inFlight =
        Future<void>.microtask(() async {
          if (!isCurrent()) return;
          try {
            await sync(isCurrent);
            if (isCurrent()) _resetRetries();
          } catch (_) {
            if (isCurrent()) _scheduleRetry();
            rethrow;
          }
        }).whenComplete(() {
          _inFlight = null;
          _runningEpoch = null;
        });
  }

  void dispose() {
    _disposed = true;
    _resetRetries();
    _session = null;
    _epoch++;
  }
}
