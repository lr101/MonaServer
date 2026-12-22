import 'dart:async';

import 'package:buff_lisa/app/lifecycle/connectivity_source.dart';
import 'package:buff_lisa/core/sync/network_connectivity.dart';
import 'package:buff_lisa/core/sync/sync_coordinator.dart';
import 'package:buff_lisa/data/database/account_session.dart';
import 'package:buff_lisa/data/repository/pending_pin_repository.dart';
import 'package:buff_lisa/data/service/bootstrap_sync_service.dart';
import 'package:buff_lisa/data/service/photo_library.dart';
import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:buff_lisa/data/service/syncing_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final syncCoordinatorProvider = Provider<SyncCoordinator>((ref) {
  ref.watch(syncingServiceProvider.notifier);
  final coordinator = SyncCoordinator(
    periodicInterval: SyncCoordinator.defaultPeriodicInterval,
    sync: (isCurrent) => ref
        .read(syncingServiceProvider.notifier)
        .syncToBackend(isActive: isCurrent),
  );
  ref.onDispose(coordinator.dispose);
  return coordinator;
});

/// Owns app lifecycle, network connectivity, and pending-outbox observation;
/// the provider owns the coordinator for this application scope. Detaching the
/// widget pauses work without leaking listeners or timers.
class AppSyncLifecycle extends ConsumerStatefulWidget {
  const AppSyncLifecycle({required this.child, super.key});
  final Widget child;
  @override
  ConsumerState<AppSyncLifecycle> createState() => _AppSyncLifecycleState();
}

class _AppSyncLifecycleState extends ConsumerState<AppSyncLifecycle> {
  late final SyncCoordinator _coordinator;
  late final AppLifecycleListener _lifecycle;
  late final ProviderSubscription<AccountSession> _session;
  ProviderSubscription<AsyncValue<Set<String>>>? _pendingPins;
  StreamSubscription<bool>? _connectivitySub;
  bool _disposed = false;
  bool _wasOnline = true;

  @override
  void initState() {
    super.initState();
    _coordinator = ref.read(syncCoordinatorProvider);
    _session = ref.listenManual(accountSessionProvider, (_, session) {
      if (session.isActive) {
        // Arm the bootstrap barrier synchronously before child routes (such as
        // MapTopBar) mount and issue duplicate per-resource REST requests.
        // Isolated lifecycle tests may omit OpenAPI bootstrap overrides.
        try {
          if (ref.read(bootstrapSyncApiProvider) != null) {
            ref.read(bootstrapSeedCacheProvider).beginBootstrap();
          }
        } catch (_) {}
      }
      _automatically(
        _coordinator.setSession(session.isActive ? session : null),
      );
    }, fireImmediately: true);

    try {
      _pendingPins = ref.listenManual(pendingPinIdsProvider, (_, next) {
        final hasPending = next.value?.isNotEmpty == true;
        _coordinator.setHasPendingUploads(hasPending);
      }, fireImmediately: true);
    } catch (_) {
      // Isolated lifecycle tests may omit database/outbox overrides.
    }

    _attachConnectivity();

    _lifecycle = AppLifecycleListener(
      onShow: () => _coordinator.setForeground(true),
      onHide: () => _coordinator.setForeground(false),
      onPause: () => _coordinator.setForeground(false),
      onResume: () {
        _coordinator.setForeground(true);
        _automatically(_coordinator.resume());
        if (ref.read(photoLibraryProvider.exists)) {
          _automatically(ref.read(photoLibraryProvider).refreshActive());
        }
        ref.read(remoteImageRetrySignalProvider.notifier).trigger();
      },
    );
  }

  void _attachConnectivity() {
    NetworkConnectivity connectivity;
    try {
      connectivity = ref.read(networkConnectivityProvider);
    } catch (_) {
      return;
    }
    unawaited(
      connectivity
          .isOnline()
          .then((online) {
            if (_disposed) return;
            _handleConnectivityChange(online);
          })
          .catchError((Object _) {}),
    );
    _connectivitySub = connectivity.onStatusChanged.listen(
      _handleConnectivityChange,
      onError: (Object _) {},
    );
  }

  void _handleConnectivityChange(bool online) {
    if (_disposed) return;
    final reconnected = online && !_wasOnline;
    _wasOnline = online;
    _automatically(_coordinator.setOnline(online));
    if (reconnected) {
      if (ref.read(photoLibraryProvider.exists)) {
        _automatically(ref.read(photoLibraryProvider).refreshActive());
      }
      ref.read(remoteImageRetrySignalProvider.notifier).trigger();
    }
  }

  void _automatically(Future<void> operation) {
    // SyncState exposes failures to UI. Do not leak background Future errors or
    // log request payloads, account identifiers or raw transport errors.
    unawaited(operation.catchError((Object _) {}));
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_connectivitySub?.cancel());
    _pendingPins?.close();
    _lifecycle.dispose();
    _session.close();
    _automatically(_coordinator.setSession(null));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
