import 'dart:async';

import 'package:buff_lisa/data/entity/group_entity.dart';
import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/data/service/group_service.dart';
import 'package:buff_lisa/data/service/pin_service.dart';
import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class GroupDetailsState {
  const GroupDetailsState({required this.group});
  final GroupEntity? group;
  RemoteImageReference? get profileImage => group == null
      ? null
      : RemoteImageReference(kind: RemoteImageKind.group, id: group!.groupId);
}

final groupDetailsProvider = StreamProvider.autoDispose
    .family<GroupDetailsState, String>((ref, groupId) {
      final controller = StreamController<GroupDetailsState>();
      GroupEntity? group;
      var metadataReady = false;
      var metadataFailed = false;

      void emit() {
        if (!metadataReady || metadataFailed || controller.isClosed) return;
        controller.add(GroupDetailsState(group: group));
      }

      ref.listen(groupMetadataProvider(groupId), (_, next) {
        next.when(
          data: (metadata) {
            group = metadata;
            metadataReady = true;
            emit();
          },
          loading: () {},
          error: (error, stackTrace) {
            if (controller.isClosed) return;
            metadataFailed = true;
            controller.addError(error, stackTrace);
            unawaited(controller.close());
          },
        );
      }, fireImmediately: true);
      ref.onDispose(() {
        unawaited(controller.close());
      });
      return controller.stream;
    });

final groupDetailsPinsProvider = Provider.autoDispose
    .family<AsyncValue<List<PinEntity>?>, String>((ref, groupId) {
      final pins = ref.watch(pinGroupServiceProvider(groupId));
      return pins.when(
        data: (values) {
          final sorted = values.toList()
            ..sort((a, b) => b.creationDate.compareTo(a.creationDate));
          return AsyncData<List<PinEntity>?>(sorted);
        },
        loading: () => const AsyncLoading<List<PinEntity>?>(),
        error: (error, stackTrace) =>
            AsyncError<List<PinEntity>?>(error, stackTrace),
      );
    });
