import 'package:buff_lisa/data/config/openapi_config.dart';
import 'package:buff_lisa/data/database/account_session.dart';
import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/bootstrap_sync_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:openapi/api.dart';

final groupPinDesignCatalogProvider =
    FutureProvider.family<GroupPinDesignCatalogDto?, String>((
      ref,
      groupId,
    ) async {
      final session = ref.watch(accountSessionProvider);
      if (!session.isActive) return null;
      final identity = watchSession(ref);
      final userId = identity.userId ?? '';
      final seedCache = ref.read(bootstrapSeedCacheProvider);
      final seeded = seedCache.consumeGroupPinDesignCatalog(groupId);
      if (seeded != null) return seeded;
      if (userId.isNotEmpty) {
        final persisted = seedCache.consumePersistedGroupPinDesignCatalog(
          userId,
          groupId,
        );
        if (persisted != null) return persisted;
      }
      if (seedCache.isBootstrapping) {
        await seedCache.waitForPendingBootstrap();
        if (!session.isActive) return null;
        final afterBootstrap = seedCache.consumeGroupPinDesignCatalog(groupId);
        if (afterBootstrap != null) return afterBootstrap;
      }
      final catalog = await ref
          .watch(groupPinDesignsApiProvider)
          .getGroupPinDesignCatalog(groupId);
      if (catalog != null && session.isActive) {
        seedCache.updateGroupPinDesignCatalog(groupId, catalog);
      }
      return catalog;
    });
