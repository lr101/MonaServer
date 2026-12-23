import 'dart:async';
import 'dart:typed_data';

import 'package:buff_lisa/data/repository/image_repository.dart';
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:buff_lisa/data/service/group_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'image_service.g.dart';

@riverpod
Stream<Uint8List?> getUserProfile(Ref ref, String userId) {
  final repo = ref.watch(userImageRepoProvider);
  final isUser = ref.watch(userIdProvider) == userId;
  return _watchImage(repo, userId, keepAlive: isUser);
}

@riverpod
Stream<Uint8List?> groupProfilePictureById(Ref ref, String groupId) {
  final repo = ref.watch(groupProfileRepoProvider);
  return _watchImage(repo, groupId, keepAlive: _isMember(ref, groupId));
}

@riverpod
Stream<Uint8List?> groupProfilePictureSmallById(Ref ref, String groupId) {
  final repo = ref.watch(groupProfileSmallRepoProvider);
  return _watchImage(repo, groupId, keepAlive: _isMember(ref, groupId));
}

bool _isMember(Ref ref, String groupId) =>
    ref.watch(
      userGroupServiceProvider.select(
        (groups) => groups.value?.any((group) => group.groupId == groupId),
      ),
    ) ??
    false;

/// Byte access for editing, map composition, and explicit offline retention.
/// Display widgets use RemoteImage and its package cache instead.
Stream<Uint8List?> _watchImage(
  IImageRepository repository,
  String id, {
  required bool keepAlive,
}) {
  late final StreamController<Uint8List?> controller;
  StreamSubscription<Uint8List?>? watcher;
  Uint8List? displayedImage;
  var displayed = false;
  var cancelled = false;
  final requestCancellation = ImageRequestCancellation();

  void showImage(Uint8List? bytes) {
    if (cancelled) return;
    if (bytes == null || bytes.isEmpty) {
      if (bytes == null && !displayed) {
        displayed = true;
        controller.add(null);
      }
      return;
    }
    if (identical(displayedImage, bytes)) return;
    displayed = true;
    displayedImage = bytes;
    controller.add(bytes);
  }

  void showError(Object error, StackTrace stackTrace) {
    if (!cancelled) controller.addError(error, stackTrace);
  }

  Future<void> fetch() async {
    try {
      showImage(
        await repository.fetchImage(
          id,
          keepAlive,
          cancellation: requestCancellation,
        ),
      );
    } catch (error, stackTrace) {
      showError(error, stackTrace);
    }
  }

  controller = StreamController<Uint8List?>(
    onListen: () {
      watcher = repository
          .watchImageBytes(id)
          .listen(showImage, onError: showError);
      unawaited(fetch());
    },
    onCancel: () async {
      cancelled = true;
      requestCancellation.cancel();
      await watcher?.cancel();
      await controller.close();
    },
  );
  return controller.stream;
}
