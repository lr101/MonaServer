import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/data/database/account_session.dart';
import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:openapi/api.dart';

final publicUserProgressionProvider =
    FutureProvider.family<ProfileProgressionDto?, String>((ref, userId) async {
      if (!ref.watch(accountSessionProvider).isActive) return null;
      try {
        final result = await ref
            .watch(batchReadCoalescerProvider)
            .readKey(BatchReadKey(BatchReadKind.userProgression, userId));
        return result.progression;
      } catch (error, stack) {
        reportFailure(FailureSite.xpRefresh, error, stack);
        return null;
      }
    });
