import 'dart:async';

/// Serializes sync triggers, fences follow-up work by session, schedules
/// periodic foreground delta syncs, reacts to network reconnects, and retries
/// queued offline uploads.
class SyncCoordinator {
  SyncCoordinator({
    required this.sync,
    DateTime Function()? now,
    this.resumeCooldown = const Duration(minutes: 1),
    this.retryDelays = defaultRetryDelays,
    this.periodicInterval,
    this.pendingRetryDelays = defaultPendingRetryDelays,
  }) : _now = now ?? DateTime.now;

  /// A failed sync leaves a new, cleared, or offline-reconnecting account out
  /// of date, so it is repeated before waiting for the next trigger.
  static const defaultRetryDelays = [
    Duration(seconds: 3),
    Duration(seconds: 10),
    Duration(seconds: 30),
    Duration(minutes: 2),
  ];

  /// Default periodic background delta sync cadence while foregrounded & online.
  static const defaultPeriodicInterval = Duration(minutes: 2);

  /// Faster retry cadence while offline pins are still waiting in the outbox.
  static const defaultPendingRetryDelays = [
    Duration(seconds: 15),
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 2),
  ];

  final List<Duration> retryDelays;
  final Duration? periodicInterval;
  final List<Duration> pendingRetryDelays;
  final Future<void> Function(bool Function() isCurrent) sync;
  final DateTime Function() _now;
  final Duration resumeCooldown;

  Object? _session;
  int _epoch = 0;
  int? _runningEpoch;
  DateTime? _lastStarted;
  Future<void>? _inFlight;
  bool _disposed = false;
  bool _online = true;
  bool _foreground = true;
  bool _hasPendingUploads = false;

  Timer? _retry;
  Timer? _periodic;
  Timer? _pendingRetry;
  int _failures = 0;
  int _pendingAttempts = 0;

  void _cancelTimers() {
    _retry?.cancel();
    _retry = null;
    _periodic?.cancel();
    _periodic = null;
    _pendingRetry?.cancel();
    _pendingRetry = null;
  }

  void _resetRetries() {
    _retry?.cancel();
    _retry = null;
    _failures = 0;
  }

  void _resetPendingRetry() {
    _pendingRetry?.cancel();
    _pendingRetry = null;
    _pendingAttempts = 0;
  }

  void _scheduleRetry() {
    if (_disposed || _session == null || !_online) return;
    if (_failures < retryDelays.length) {
      _retry?.cancel();
      _retry = Timer(retryDelays[_failures++], () {
        // SyncState reports the failure; there is no caller to receive it.
        unawaited(_request(force: true).catchError((Object _) {}));
      });
      return;
    }
    // Even after bounded failure retries stop, keep retrying queued offline
    // pins on a calmer cadence while online and foregrounded.
    if (_hasPendingUploads) {
      _schedulePendingRetry();
    }
  }

  void _schedulePeriodicIfEligible() {
    _periodic?.cancel();
    _periodic = null;
    final interval = periodicInterval;
    if (_disposed ||
        interval == null ||
        _session == null ||
        !_foreground ||
        !_online ||
        _inFlight != null) {
      return;
    }
    _periodic = Timer(interval, () {
      _periodic = null;
      if (_disposed || _session == null || !_foreground || !_online) return;
      unawaited(_request(force: true).catchError((Object _) {}));
    });
  }

  void _schedulePendingRetry() {
    if (_disposed ||
        !_hasPendingUploads ||
        _session == null ||
        !_foreground ||
        !_online ||
        _inFlight != null ||
        _retry?.isActive == true ||
        _pendingRetry?.isActive == true ||
        pendingRetryDelays.isEmpty) {
      return;
    }
    final index = _pendingAttempts < pendingRetryDelays.length
        ? _pendingAttempts++
        : pendingRetryDelays.length - 1;
    _pendingRetry = Timer(pendingRetryDelays[index], () {
      _pendingRetry = null;
      if (_disposed ||
          !_hasPendingUploads ||
          _session == null ||
          !_foreground ||
          !_online) {
        return;
      }
      unawaited(_request(force: true).catchError((Object _) {}));
    });
  }

  Future<void> setSession(Object? session) {
    if (_disposed || identical(session, _session)) return Future.value();
    _session = session;
    _epoch++;
    _cancelTimers();
    _failures = 0;
    _pendingAttempts = 0;
    _lastStarted = null;
    if (session == null) return Future.value();
    return _request(force: true);
  }

  Future<void> refresh() {
    _resetRetries();
    _resetPendingRetry();
    return _request(force: true);
  }

  Future<void> resume() {
    // Retries give up after a while. Coming back to the app starts them again.
    if (_retry?.isActive != true) _failures = 0;
    if (_pendingRetry?.isActive != true) _pendingAttempts = 0;
    if (!_online) return Future.value();
    final future = _request(force: false);
    _schedulePeriodicIfEligible();
    if (_hasPendingUploads) _schedulePendingRetry();
    return future;
  }

  /// Updates whether the device currently has network connectivity.
  /// Transitioning from offline -> online immediately triggers a sync to pull
  /// missed changes and flush any queued offline pins.
  Future<void> setOnline(bool online) {
    if (_disposed || _online == online) return Future.value();
    _online = online;
    if (!online) {
      _cancelTimers();
      return Future.value();
    }
    _resetRetries();
    _resetPendingRetry();
    if (_session == null) return Future.value();
    return _request(force: true);
  }

  /// Pauses periodic background polling while the app/tab is hidden or paused,
  /// and re-arms it when foregrounded again.
  void setForeground(bool foreground) {
    if (_disposed || _foreground == foreground) return;
    _foreground = foreground;
    if (!foreground) {
      _periodic?.cancel();
      _periodic = null;
      _pendingRetry?.cancel();
      _pendingRetry = null;
      return;
    }
    _schedulePeriodicIfEligible();
    if (_hasPendingUploads) _schedulePendingRetry();
  }

  /// Tracks whether there are offline pins waiting in the local outbox so the
  /// coordinator can keep retrying delivery while online and foregrounded.
  void setHasPendingUploads(bool hasPending) {
    if (_disposed || _hasPendingUploads == hasPending) return;
    _hasPendingUploads = hasPending;
    if (!hasPending) {
      _resetPendingRetry();
      return;
    }
    _pendingAttempts = 0;
    _schedulePendingRetry();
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
    _retry = null;
    _periodic?.cancel();
    _periodic = null;
    _pendingRetry?.cancel();
    _pendingRetry = null;
    _lastStarted = now;
    _runningEpoch = epoch;
    bool isCurrent() => !_disposed && _session != null && epoch == _epoch;
    late final Future<void> run;
    run =
        Future<void>.microtask(() async {
          if (!isCurrent()) return;
          try {
            await sync(isCurrent);
            if (isCurrent()) {
              _resetRetries();
              if (!_hasPendingUploads) {
                _resetPendingRetry();
              }
            }
          } catch (_) {
            if (isCurrent()) _scheduleRetry();
            rethrow;
          }
        }).whenComplete(() {
          if (identical(_inFlight, run)) {
            _inFlight = null;
            _runningEpoch = null;
          }
          if (isCurrent()) {
            if (_retry?.isActive != true) {
              _schedulePeriodicIfEligible();
              if (_hasPendingUploads) {
                _schedulePendingRetry();
              }
            }
          }
        });
    return _inFlight = run;
  }

  void dispose() {
    _disposed = true;
    _cancelTimers();
    _session = null;
    _epoch++;
  }
}
