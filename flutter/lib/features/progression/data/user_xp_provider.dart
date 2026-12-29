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

  final seedCache = ref.read(bootstrapSeedCacheProvider);
  if (seedCache.isBootstrapping) {
    await seedCache.waitForPendingBootstrap();
    if (!isCurrentSession(ref, session)) return null;
  }
  final seeded = seedCache.consumeUserXp(userId);
  final xp = seeded ?? await ref.watch(userApiProvider).getUserXp(userId);
  if (!isCurrentSession(ref, session)) return null;
  if (xp != null) {
    ref
        .read(xpGainsProvider.notifier)
        .observe('user:$userId', xp.totalXp, xp.currentLevel);
  }
  return xp;
}
