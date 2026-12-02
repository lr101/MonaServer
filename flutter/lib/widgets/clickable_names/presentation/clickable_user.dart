import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:buff_lisa/features/profile/presentation/open_profile.dart';

class ClickableUser extends ConsumerWidget {
  final String userId;
  final Widget child;

  const ClickableUser({super.key, required this.userId, required this.child});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isCurrentUser = ref.watch(
      globalDataServiceProvider.select((e) => e.userId == userId),
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => openUserProfile(
        context,
        ref,
        userId: userId,
        isCurrentUser: isCurrentUser,
      ),
      child: child,
    );
  }
}
