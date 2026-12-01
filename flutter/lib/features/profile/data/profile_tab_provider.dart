import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Tabs of the signed-in user's profile in the main navigation.
enum ProfileTab { pins, achievements }

/// The tab the Profile destination should show.
///
/// Other screens (for example the map HUD) switch to the Profile destination
/// and set this instead of pushing a second profile route, so the navigation
/// bar's Profile stays the only instance of the signed-in user's profile.
class ProfileTabNotifier extends Notifier<ProfileTab> {
  @override
  ProfileTab build() => ProfileTab.pins;

  void select(ProfileTab tab) => state = tab;
}

final profileTabProvider = NotifierProvider<ProfileTabNotifier, ProfileTab>(
  ProfileTabNotifier.new,
);
