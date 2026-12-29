import 'package:buff_lisa/data/database/database.dart';
import 'package:buff_lisa/data/repository/drift_repo.dart';
import 'package:buff_lisa/data/repository/global_data_repository.dart';
import 'package:buff_lisa/data/service/shared_preferences_service.dart';
import 'package:buff_lisa/widgets/remote_image/remote_image.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_map_tile_caching/flutter_map_tile_caching.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final clearPlatformCachesProvider = Provider<Future<void> Function()>((ref) {
  return () async {
    clearPinnedRemoteImages();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    await Future.wait([
      CachedNetworkImageProvider.defaultCacheManager.emptyCache(),
      if (!kIsWeb) _resetTileStore(),
    ]);
  };
});

// External: flutter_map_tile_caching throws when it resets a store that was never created.
Future<void> _resetTileStore() async {
  final store = const FMTCStore('tileStore').manage;
  if (await store.ready) await store.reset();
}

final accountCleanupProvider = Provider<AccountCleanup>((ref) {
  return AccountCleanup(
    ref.watch(driftRepoProvider),
    ref.watch(clearPlatformCachesProvider),
    resetSyncState: () => GlobalDataRepository.resetSyncState(
      ref.read(sharedPreferencesProvider),
    ),
    onCachesCleared: () => ref.invalidate(accountDatabaseProvider),
  );
});

class AccountCleanup {
  AccountCleanup(
    this.database,
    this.clearPlatformCaches, {
    this.resetSyncState,
    this.onCachesCleared,
  });

  final Future<void> Function()? resetSyncState;
  final void Function()? onCachesCleared;

  final AppDatabase database;
  final Future<void> Function() clearPlatformCaches;

  Future<void> clearCaches() async {
    try {
      await Future.wait([
        ?resetSyncState?.call(),
        database.transaction(() async {
          for (final table in database.allTables) {
            await database.delete(table).go();
          }
        }),
        clearPlatformCaches(),
      ]);
    } finally {
      onCachesCleared?.call();
    }
  }
}
