import 'package:buff_lisa/data/dto/global_data_dto.dart';
import 'package:buff_lisa/data/entity/group_entity.dart';
import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/data/repository/geo_json_repository.dart';
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:buff_lisa/data/service/group_service.dart';
import 'package:buff_lisa/data/service/user_service.dart';
import 'package:buff_lisa/features/map_home/presentation/selected_pin_card.dart';
import 'package:buff_lisa/util/theme/data/material_theme.dart';
import 'package:buff_lisa/widgets/custom_feed/data/like_service.dart';
import 'package:buff_lisa/widgets/pin_image/presentation/remote_pin_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openapi/api.dart';

void main() {
  setUpAll(() async {
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    await (FontLoader('Signika')
          ..addFont(rootBundle.load('assets/fonts/Signika-VariableFont.ttf')))
        .load();
  });
  PinEntity makePin({
    String? title = 'Bridge pillar piece',
    String? description = 'Spotted near the northern entrance beside the ramp.',
    bool isGone = false,
  }) => PinEntity(
    pinId: 'pin-1',
    latitude: 49.013,
    longitude: 8.404,
    creationDate: DateTime(2022, 11, 5),
    creator: 'user-1',
    contributorUsername: 'daniel',
    groupId: 'group-1',
    title: title,
    description: description,
    isGone: isGone,
    ttl: DateTime(2099),
    onlySession: false,
  );

  GroupEntity makeGroup() => GroupEntity(
    groupId: 'group-1',
    name: 'Tornado Da Vinci',
    visibility: 1,
    userIsMember: true,
    ttl: DateTime(2099),
    onlySession: false,
  );

  Future<void> pumpCard(
    WidgetTester tester, {
    required PinEntity pin,
    double width = 360,
    double textScale = 1.0,
    Brightness brightness = Brightness.dark,
    VoidCallback? onOpenDetails,
    VoidCallback? onClose,
    String? areaName = 'Karlsruhe (Stadtkreis)',
  }) async {
    tester.view.physicalSize = Size(width, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final theme = MaterialTheme(ThemeData.light().textTheme);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          globalDataServiceProvider.overrideWithValue(
            const GlobalDataDto(
              userId: 'user-1',
              refreshToken: null,
              cameras: [],
            ),
          ),
          groupMetadataProvider('group-1')
              .overrideWith((ref) => Stream.value(makeGroup())),
          userByIdUsernameProvider('user-1').overrideWith((ref) => 'daniel'),
          zoomGidProvider.overrideWith((ref) => (null, areaName)),
          likeServiceProvider(pin.entryId).overrideWith(_StubLikes.new),
        ],
        child: MaterialApp(
          theme: brightness == Brightness.light ? theme.light() : theme.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: SelectedPinCard(
                  pin: pin,
                  onOpenDetails: onOpenDetails ?? () {},
                  onClose: onClose ?? () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'omits duplicate pin thumbnail and shows description, status, and full metadata',
    (tester) async {
      var opened = false;
      var closed = false;
      await pumpCard(
        tester,
        pin: makePin(isGone: true),
        width: 360,
        onOpenDetails: () => opened = true,
        onClose: () => closed = true,
      );

      // The photo is shown only on the selected map pin, not duplicated here.
      expect(find.byType(RemotePinImage), findsNothing);
      expect(find.byKey(const ValueKey('selected-pin-card')), findsOneWidget);

      // Title, description preview, gone status, group, author, date, and area.
      expect(find.text('Bridge pillar piece'), findsOneWidget);
      expect(
        find.text('Spotted near the northern entrance beside the ramp.'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('selected-pin-gone-badge')),
        findsOneWidget,
      );
      expect(find.text('Marked gone'), findsOneWidget);
      expect(find.text('Tornado Da Vinci'), findsOneWidget);
      expect(find.text('daniel'), findsOneWidget);
      expect(find.text('2022-11-05'), findsOneWidget);
      expect(find.text('Karlsruhe (Stadtkreis)'), findsOneWidget);

      // Primary action stays on a single line even on a 360 px narrow phone.
      final viewDetailsText = tester.widget<Text>(find.text('View details'));
      expect(viewDetailsText.maxLines, 1);
      expect(viewDetailsText.softWrap, isFalse);

      await tester.tap(find.text('View details'));
      expect(opened, isTrue);

      await tester.tap(find.byTooltip('Close preview'));
      expect(closed, isTrue);
    },
  );

  testWidgets('falls back cleanly when pin has no title or description', (
    tester,
  ) async {
    await pumpCard(
      tester,
      pin: makePin(title: null, description: null),
      width: 428,
      brightness: Brightness.light,
    );

    expect(find.byType(RemotePinImage), findsNothing);
    // Group name serves as the title and is not duplicated in the metadata wrap.
    expect(find.text('Tornado Da Vinci'), findsOneWidget);
    expect(find.byKey(const ValueKey('selected-pin-gone-badge')), findsNothing);
    expect(find.text('daniel'), findsOneWidget);
    expect(find.text('2022-11-05'), findsOneWidget);
    expect(find.text('Karlsruhe (Stadtkreis)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('does not overflow on narrow phone with large text scaling', (
    tester,
  ) async {
    await pumpCard(tester, pin: makePin(isGone: true), textScale: 1.4);

    expect(find.byType(RemotePinImage), findsNothing);
    expect(find.text('View details'), findsOneWidget);
    expect(find.text('Open group'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _StubLikes extends LikeService {
  @override
  Future<PinLikeDto> build(String pinId) async =>
      PinLikeDto(likeCount: 3, likedByUser: false);
}
