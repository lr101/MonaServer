import 'dart:async';

import 'package:buff_lisa/data/config/openapi_config.dart';
import 'package:buff_lisa/data/database/account_session.dart';
import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/bootstrap_sync_service.dart';
import 'package:buff_lisa/features/progression/data/xp_gain_provider.dart';
import 'package:openapi/api.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'user_xp_provider.g.dart';

@riverpod
Future<UserXpDto?> userXp(Ref ref, String userId) async {
  if (!ref.watch(accountSessionProvider).isActive) return null;

  final session = watchSession(ref);
  if (session.userId != userId) return null;

  void observeAsync(UserXpDto xp) {
    scheduleMicrotask(() {
      if (!isCurrentSession(ref, session)) return;
      ref
          .read(xpGainsProvider.notifier)
          .observe('user:$userId', xp.totalXp, xp.currentLevel);
    });
  }

  final seedCache = ref.read(bootstrapSeedCacheProvider);
  final seeded = seedCache.consumeUserXp(userId);
  if (seeded != null) {
    observeAsync(seeded);
    return seeded;
  }

  final persisted = seedCache.consumePersistedUserXp(userId);
  if (persisted != null) {
    observeAsync(persisted);
    return persisted;
  }

  if (seedCache.isBootstrapping) {
    await seedCache.waitForPendingBootstrap();
    if (!isCurrentSession(ref, session)) return null;
    final afterBootstrap = seedCache.consumeUserXp(userId);
    if (afterBootstrap != null) {
      ref
          .read(xpGainsProvider.notifier)
          .observe(
            'user:$userId',
            afterBootstrap.totalXp,
            afterBootstrap.currentLevel,
          );
      return afterBootstrap;
    }
  }

  final xp = await ref.watch(userApiProvider).getUserXp(userId);
  if (!isCurrentSession(ref, session)) return null;
  if (xp != null) {
    unawaited(seedCache.persistUserXp(userId, xp));
    ref
        .read(xpGainsProvider.notifier)
        .observe('user:$userId', xp.totalXp, xp.currentLevel);
  }
  return xp;
}
