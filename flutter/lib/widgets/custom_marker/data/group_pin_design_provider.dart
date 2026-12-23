import 'package:buff_lisa/data/config/openapi_config.dart';
import 'package:buff_lisa/data/database/account_session.dart';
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
      final seedCache = ref.read(bootstrapSeedCacheProvider);
      if (seedCache.isBootstrapping) {
        await seedCache.waitForPendingBootstrap();
        if (!session.isActive) return null;
      }
      final seeded = seedCache.consumeGroupPinDesignCatalog(groupId);
      if (seeded != null) return seeded;
      return await ref
          .watch(groupPinDesignsApiProvider)
          .getGroupPinDesignCatalog(groupId);
    });
