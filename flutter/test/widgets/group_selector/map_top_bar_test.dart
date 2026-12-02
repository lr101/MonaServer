import 'dart:convert';
import 'dart:typed_data';

import 'package:buff_lisa/data/database/account_session.dart';
import 'package:buff_lisa/data/entity/user_entity.dart';
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:buff_lisa/data/service/image_service.dart';
import 'package:buff_lisa/data/service/user_service.dart';
import 'package:buff_lisa/data/service/view_service.dart';
import 'package:buff_lisa/features/achievement/data/achievement_provider.dart';
import 'package:buff_lisa/features/navigation/data/navigation_provider.dart';
import 'package:buff_lisa/features/profile/data/profile_tab_provider.dart';
import 'package:buff_lisa/features/progression/data/user_xp_provider.dart';
import 'package:buff_lisa/util/theme/data/material_theme.dart';
import 'package:buff_lisa/widgets/custom_marker/data/default_group_image.dart';
import 'package:buff_lisa/widgets/group_selector/presentation/map_top_bar.dart';
import 'package:buff_lisa/widgets/group_selector/service/group_order_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openapi/api.dart';

final Uint8List _avatarBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO7+8l8AAAAASUVORK5CYII=',
);

void main() {
  UserAchievementsDtoInner makeAchievement({
    required int id,
    required bool claimed,
    required bool claimable,
  }) {
    return UserAchievementsDtoInner(
      achievementId: id,
      name: 'Achievement $id',
      description: 'Desc $id',
      claimed: claimed,
      claimable: claimable,
      thresholdValue: 10,
      currentValue: claimable ? 10 : 4,
      thresholdUp: true,
    );
  }

  Widget buildHarness({
    required Size size,
    Brightness brightness = Brightness.light,
    UserXpDto? xp,
    List<UserAchievementsDtoInner> achievements = const [],
    List<String> activeGroupIds = const ['g1', 'g2'],
    List<String> allGroupIds = const ['g1', 'g2'],
    ViewState viewState = ViewState.group,
    String username = 'stickitviewer',
  }) {
    final theme = MaterialTheme(ThemeData().textTheme);
    return ProviderScope(
      overrides: [
        accountSessionProvider.overrideWithValue(AccountSession(true)),
        userIdProvider.overrideWithValue('alice'),
        currentUserProvider.overrideWith(
          (ref) => UserEntity(
            userId: 'alice',
            username: username,
            ttl: DateTime(2027),
            onlySession: false,
          ),
        ),
        getUserProfileSmallProvider('alice')
            .overrideWith((ref) => Stream.value(_avatarBytes)),
        defaultErrorImageProvider.overrideWithValue(_avatarBytes),
        userXpProvider('alice').overrideWith((ref) => xp),
        achievementsProvider.overrideWith(
          () => _StaticAchievements(achievements),
        ),
        groupActiveServiceProvider.overrideWithValue(activeGroupIds),
        groupOrderServiceProvider.overrideWith(
          () => _StaticGroupOrder(allGroupIds),
        ),
        viewServiceProvider.overrideWith(() => _StaticViewService(viewState)),
      ],
      child: MaterialApp(
        theme: brightness == Brightness.light ? theme.light() : theme.dark(),
        home: MediaQuery(
          data: MediaQueryData(size: size),
          child: const Scaffold(
            body: Padding(padding: EdgeInsets.all(16), child: MapTopBar()),
          ),
        ),
      ),
    );
  }

  testWidgets(
    'renders split-corner game HUD with XP, level, rewards badge, and filter on narrow phone',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        buildHarness(
          size: const Size(360, 800),
          xp: UserXpDto(
            currentLevel: 6,
            totalXp: 675,
            currentLevelXp: 450,
            nextLevelXp: 700,
          ),
          achievements: [
            makeAchievement(id: 1, claimed: false, claimable: true),
            makeAchievement(id: 2, claimed: false, claimable: true),
            makeAchievement(id: 3, claimed: true, claimable: false),
          ],
          activeGroupIds: const ['g1'],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('map-top-bar')), findsOneWidget);
      expect(find.byKey(const ValueKey('map-player-hud-pill')), findsOneWidget);
      expect(find.byKey(const ValueKey('map-hud-level-badge')), findsOneWidget);
      expect(find.text('stickitviewer'), findsOneWidget);
      expect(find.text('Lv 6'), findsOneWidget);
      expect(find.text('675 XP · 25 to Lv 7'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('map-achievements-badge')),
        findsOneWidget,
      );
      expect(find.text('2'), findsOneWidget);
      expect(find.byKey(const ValueKey('map-filter-button')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('map-filter-active-dot')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'hides rewards badge and active filter dot when no rewards or filters are active on wide dark layout',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        buildHarness(
          size: const Size(1280, 800),
          brightness: Brightness.dark,
          xp: UserXpDto(
            currentLevel: 10,
            totalXp: 5000,
            currentLevelXp: 5000,
            nextLevelXp: 5000,
          ),
          achievements: [
            makeAchievement(id: 1, claimed: true, claimable: false),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Lv 10'), findsOneWidget);
      expect(find.text('5000 XP · Max level'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('map-achievements-badge')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('map-filter-active-dot')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'HUD opens the navigation Profile tab instead of a separate profile route',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(buildHarness(size: const Size(360, 800)));
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(MapTopBar)),
      );
      container.read(navigationStateProvider.notifier).setIndex(2);

      await tester.tap(find.byKey(const ValueKey('map-achievements-button')));
      await tester.pumpAndSettle();
      expect(container.read(navigationStateProvider), 4);
      expect(container.read(profileTabProvider), ProfileTab.achievements);
      expect(find.byType(MapTopBar), findsOneWidget);

      container.read(navigationStateProvider.notifier).setIndex(2);
      await tester.tap(find.byKey(const ValueKey('map-player-hud-pill')));
      await tester.pumpAndSettle();
      expect(container.read(navigationStateProvider), 4);
      expect(container.read(profileTabProvider), ProfileTab.pins);
    },
  );
}

class _StaticAchievements extends Achievements {
  _StaticAchievements(this._items);

  final List<UserAchievementsDtoInner> _items;

  @override
  Future<List<UserAchievementsDtoInner>> build() async => _items;
}

class _StaticGroupOrder extends GroupOrderService {
  _StaticGroupOrder(this._ids);

  final List<String> _ids;

  @override
  List<String> build() => _ids;
}

class _StaticViewService extends ViewService {
  _StaticViewService(this._state);

  final ViewState _state;

  @override
  ViewState build() => _state;
}
