import 'dart:async';

import 'package:buff_lisa/data/entity/group_entity.dart';
import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:buff_lisa/data/service/group_service.dart';
import 'package:buff_lisa/data/service/like_service.dart';
import 'package:buff_lisa/data/service/photo_library.dart';
import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:buff_lisa/data/service/syncing_service.dart';
import 'package:buff_lisa/data/service/user_service.dart';
import 'package:buff_lisa/features/pin/data/pin_entries.dart';
import 'package:buff_lisa/features/profile/presentation/other_user_profile.dart';
import 'package:buff_lisa/features/profile/presentation/user_profile.dart';
import 'package:buff_lisa/features/progression/data/public_user_progression_provider.dart';
import 'package:buff_lisa/features/progression/data/user_xp_provider.dart';
import 'package:buff_lisa/widgets/custom_marker/data/default_group_image.dart';
import 'package:buff_lisa/widgets/image_grid/presentation/square_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openapi/api.dart';
import 'package:transparent_image/transparent_image.dart';

import '../../support/pin_image_test_cache.dart';

void main() {
  late PinImageTestCache cache;
  setUp(() {
    PaintingBinding.instance.imageCache.clear();
    cache = PinImageTestCache()..install();
  });
  tearDown(() async {
    await cache.dispose();
  });
  for (final ownProfile in [true, false]) {
    for (final kind in ['loading', 'thumbnail', 'photo thumbnail']) {
      testWidgets(
        '${ownProfile ? 'own' : 'other'} profile opens selected pin detail for a $kind tile',
        (tester) async {
          final userId = ownProfile ? 'viewer' : 'alice';
          final photoId = kind == 'photo thumbnail' ? 'update-photo' : null;
          final gate = Completer<void>();
          if (kind == 'loading') {
            cache.gates['https://images.test/photo.png'] = gate;
          }
          final sources = createTestImageSources();
          sources.registry.register(
            BatchReadKind.pinImageThumbnail,
            'pin',
            'https://images.test/photo.png',
          );
          final entry = PinEntity(
            pinId: 'pin',
            latitude: 0,
            longitude: 0,
            creator: userId,
            creationDate: DateTime(2026),
            groupId: 'group',
            photoId: photoId,
            photoThumbnailUrl: 'https://images.test/photo.png',
            ttl: DateTime(2026),
            onlySession: true,
          );
          final router = GoRouter(
            initialLocation: '/profile',
            routes: [
              GoRoute(
                path: '/profile',
                builder: (context, state) => ownProfile
                    ? const UserProfile()
                    : const OtherUserProfile(userId: 'alice'),
              ),
              GoRoute(
                name: 'viewImage',
                path: '/details/:id',
                builder: (context, state) => Scaffold(
                  body: Text(
                    'Details ${state.pathParameters['id']} ${state.uri.queryParameters['photo'] ?? 'original'}',
                  ),
                ),
              ),
              GoRoute(
                name: 'userPhotoFeed',
                path: '/feed/:id/:entryId',
                builder: (context, state) => Scaffold(
                  body: Text('Photo ${state.pathParameters['entryId']}'),
                ),
              ),
            ],
          );
          addTearDown(router.dispose);
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                remoteImageSourcesProvider.overrideWithValue(sources),
                userIdProvider.overrideWithValue('viewer'),
                profileGridEntriesProvider(userId)
                    .overrideWith((ref) => Stream.value([entry])),
                galleryStatusProvider(PhotoScope(userId: userId)).overrideWith(
                  (ref) => Stream.value((pinCount: 1, hasMore: false)),
                ),
                userLikeServiceProvider(userId).overrideWith(_EmptyLikes.new),
                initialSyncCompleteProvider.overrideWithValue(true),
                userGroupServiceProvider.overrideWith(_EmptyGroups.new),
                currentUserProvider.overrideWith((ref) => null),
                userXpProvider('viewer').overrideWith((ref) => null),
                userByIdUsernameProvider(userId).overrideWith((ref) => userId),
                userByIdSelectedBatchProvider(userId)
                    .overrideWith((ref) => null),
                userByIdDescriptionProvider(userId).overrideWith((ref) => null),
                userByIdBestSeasonProvider(userId).overrideWith((ref) => null),
                publicUserProgressionProvider(userId)
                    .overrideWith((ref) => null),

                defaultErrorImageProvider.overrideWithValue(kTransparentImage),
              ],
              child: MaterialApp.router(routerConfig: router),
            ),
          );
          for (var i = 0; i < 10; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
            await tester.pump(const Duration(milliseconds: 200));
          }
          if (kind == 'loading') {
            expect(find.byType(SquareImage).hitTestable(), findsOneWidget);
          }
          await tester.pump(const Duration(seconds: 11));
          await tester.tap(find.byType(SquareImage));
          if (kind == 'loading') gate.complete();
          await tester.pumpAndSettle();
          expect(
            find.text('Details pin ${photoId ?? 'original'}'),
            findsOneWidget,
          );
          expect(find.text('User feed'), findsNothing);
        },
      );
    }
  }
}

class _EmptyLikes extends UserLikeService {
  @override
  Future<UserLikesDto> build(String userId) async => UserLikesDto(likeCount: 0);
}

class _EmptyGroups extends UserGroupService {
  @override
  Stream<List<GroupEntity>> build() => Stream.value([]);
}
