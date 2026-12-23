import 'package:buff_lisa/features/navigation/data/navigation_provider.dart';
import 'package:buff_lisa/features/profile/data/profile_tab_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

const int profileNavigationIndex = 4;

void openOwnProfile(
  BuildContext context,
  WidgetRef ref, {
  ProfileTab tab = ProfileTab.pins,
}) {
  ref.read(profileTabProvider.notifier).select(tab);
  ref.read(navigationStateProvider.notifier).setIndex(profileNavigationIndex);
  final router = GoRouter.maybeOf(context);
  if (router == null) return;
  if (router.canPop() ||
      router.routeInformationProvider.value.uri.path != '/home') {
    context.goNamed('home');
  }
}

void openUserProfile(
  BuildContext context,
  WidgetRef ref, {
  required String userId,
  required bool isCurrentUser,
}) {
  if (isCurrentUser) {
    openOwnProfile(context, ref);
  } else {
    context.pushNamed('userProfile', pathParameters: {'id': userId});
  }
}
