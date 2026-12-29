import 'dart:async';

import 'package:buff_lisa/data/entity/group_entity.dart';
import 'package:buff_lisa/data/entity/member_entity.dart';
import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:buff_lisa/data/service/group_details_service.dart';
import 'package:buff_lisa/data/service/member_service.dart';
import 'package:buff_lisa/data/service/photo_library.dart';
import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:buff_lisa/features/group_overview/presentation/sub_widgets/group_overview.dart';
import 'package:buff_lisa/features/pin/data/pin_entries.dart';
import 'package:buff_lisa/features/progression/data/group_xp_provider.dart';
import 'package:buff_lisa/widgets/custom_marker/data/default_group_image.dart';
import 'package:buff_lisa/widgets/image_grid/presentation/square_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:transparent_image/transparent_image.dart';

import '../../support/finders.dart';
import '../../support/pin_image_test_cache.dart';

void main() {
  for (final photoId in <String?>[null, 'update']) {
    testWidgets(
      'group ${photoId ?? 'original'} photo opens the selected pin detail',
      (tester) async {
        final cache = PinImageTestCache()..install();
        addTearDown(cache.dispose);
        final slow = Completer<void>();
        cache.gates['https://test/update-thumb'] = slow;
        final group = GroupEntity(
          groupId: 'group',
          name: 'Group',
          visibility: 0,
          userIsMember: true,
          ttl: DateTime(2026),
          onlySession: false,
        );
        final entries = [
          PinEntity(
            pinId: 'place',
            photoId: photoId,
            photoThumbnailUrl: 'https://test/update-thumb',
            photoUrl: 'https://test/update-full',
            latitude: 0,
            longitude: 0,
            creator: 'viewer',
            groupId: 'group',
            creationDate: DateTime(2026),
            ttl: DateTime(2026),
            onlySession: false,
          ),
        ];
        final router = GoRouter(
          initialLocation: '/group',
          routes: [
            GoRoute(
              path: '/group',
              builder: (_, _) => GroupOverview(
                groupId: 'group',
                details: GroupDetailsState(group: group),
              ),
            ),
            GoRoute(
              path: '/details/:id',
              name: 'viewImage',
              builder: (_, state) => Scaffold(
                body: Text(
                  'Details ${state.pathParameters['id']} ${state.uri.queryParameters['photo'] ?? 'original'}',
                ),
              ),
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              remoteImageSourcesProvider.overrideWithValue(
                createTestImageSources(),
              ),
              userIdProvider.overrideWithValue('viewer'),
              defaultErrorImageProvider.overrideWithValue(kTransparentImage),
              memberServiceProvider('group').overrideWith(_EmptyMembers.new),
              groupProgressionProvider('group').overrideWith((ref) => null),
              galleryStatusProvider(const PhotoScope(groupId: 'group'))
                  .overrideWith(
                    (ref) => Stream.value((pinCount: 1, hasMore: false)),
                  ),
              groupPinEntriesProvider('group')
                  .overrideWith((ref) => Stream.value(entries)),
            ],
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pump();
        await tester.tap(findTooltip('Pins'));
        await tester.pump(const Duration(milliseconds: 500));
        await pumpImageLoads(tester);
        expect(find.byType(SquareImage).hitTestable(), findsOneWidget);
        expect(find.byType(SquareImage).hitTestable(), findsOneWidget);
        slow.complete();
        await pumpImageLoads(tester);
        await tester.pump(const Duration(seconds: 1));
        expect(
          find.byType(CircularProgressIndicator).hitTestable(),
          findsNothing,
        );
        expect(
          find
              .descendant(
                of: find.byType(SquareImage),
                matching: find.byType(RawImage),
              )
              .hitTestable(),
          findsOneWidget,
        );
        await tester.tap(find.byKey(ValueKey(photoId ?? 'place')));
        await tester.pumpAndSettle();
        expect(
          find.text('Details place ${photoId ?? 'original'}'),
          findsOneWidget,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 11));
      },
    );
  }
}

class _EmptyMembers extends MemberService {
  @override
  Stream<List<MemberEntity>> build(String groupId) => Stream.value([]);
}
