import 'package:flutter_riverpod/flutter_riverpod.dart';

enum ProfileTab { pins, achievements }

class ProfileTabNotifier extends Notifier<ProfileTab> {
  @override
  ProfileTab build() => ProfileTab.pins;

  void select(ProfileTab tab) => state = tab;
}

final profileTabProvider = NotifierProvider<ProfileTabNotifier, ProfileTab>(
  ProfileTabNotifier.new,
);
