import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/features/progression/data/group_xp_provider.dart';
import 'package:buff_lisa/features/progression/data/user_xp_provider.dart';
import 'package:buff_lisa/features/progression/data/xp_gain_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

Future<void> readXpBestEffort(
  Ref ref,
  String userId, {
  String? groupId,
  bool refresh = false,
}) async {
  final gains = ref.read(xpGainsProvider.notifier);
  final readUserXp = refresh || !gains.hasBaseline('user:$userId');
  final readGroupXp =
      groupId != null && (refresh || !gains.hasBaseline('group:$groupId'));

  Future<void> readUser() async {
    if (!readUserXp) return;
    try {
      if (refresh) ref.invalidate(userXpProvider(userId));
      await ref
          .read(userXpProvider(userId).future)
          .timeout(const Duration(seconds: 3));
    } catch (error, stack) {
      reportFailure(FailureSite.xpRefresh, error, stack);
    }
  }

  Future<void> readGroup(String id) async {
    if (!readGroupXp) return;
    try {
      if (refresh) ref.invalidate(groupProgressionProvider(id));
      await ref
          .read(groupProgressionProvider(id).future)
          .timeout(const Duration(seconds: 3));
    } catch (error, stack) {
      reportFailure(FailureSite.xpRefresh, error, stack);
    }
  }

  await Future.wait([readUser(), if (groupId != null) readGroup(groupId)]);
}
