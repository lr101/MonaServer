import 'dart:async';
import 'dart:convert';

import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/data/config/openapi_config.dart';
import 'package:buff_lisa/data/database/account_session.dart';
import 'package:buff_lisa/data/dto/global_data_dto.dart';
import 'package:buff_lisa/data/entity/season_entity.dart';
import 'package:buff_lisa/data/entity/user_entity.dart';
import 'package:buff_lisa/data/repository/drift_repo.dart';
import 'package:buff_lisa/data/repository/image_repository.dart';
import 'package:buff_lisa/data/repository/user_repository.dart';
import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/bootstrap_sync_service.dart';
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:buff_lisa/data/service/remote_image_source.dart';
import 'package:flutter/foundation.dart';
import 'package:openapi/api.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'user_service.g.dart';

@riverpod
class UserService extends _$UserService {
  late IUserRepository _repo;
  late GlobalDataDto _global;

  @override
  Stream<UserEntity?> build(String userId) {
    if (!ref.watch(accountSessionProvider).isActive) return Stream.value(null);
    _repo = ref.watch(userRepositoryProvider);
    _global = ref.watch(globalDataServiceProvider);
    final userApi = ref.watch(userApiProvider);

    _loadUntilAvailable(_repo, _global, userApi);

    return _repo.watchById(userId);
  }

  static const _retryDelays = [
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 30),
    Duration(seconds: 60),
  ];

  void _loadUntilAvailable(
    IUserRepository repo,
    GlobalDataDto global,
    UsersApi userApi,
  ) {
    final owner = ref;
    Timer? retry;
    owner.onDispose(() => retry?.cancel());
    Future<void> attempt(int failures) async {
      try {
        await _updateRemoteIfMissing(repo, global, userApi);
      } catch (error) {
        if (!owner.mounted) return;
        if (error is ApiException && (error.code == 403 || error.code == 404)) {
          return;
        }
        final delay = _retryDelays[failures.clamp(0, _retryDelays.length - 1)];
        retry = Timer(delay, () => unawaited(attempt(failures + 1)));
      }
    }

    unawaited(attempt(0));
  }

  static const _staleAfter = Duration(hours: 6);

  Future<void> _updateRemoteIfMissing(
    IUserRepository repo,
    GlobalDataDto global,
    UsersApi userApi,
  ) async {
    final isCurrent = accountOperation(ref);
    try {
      final bool isCurrentUser = this.userId == global.userId;
      if (isCurrentUser) {
        final seedCache = ref.read(bootstrapSeedCacheProvider);
        if (seedCache.isBootstrapping) {
          await seedCache.waitForPendingBootstrap();
          if (!isCurrent()) return;
        }
      }
      final localUser = await repo.get(this.userId);
      if (!isCurrent()) return;
      if (localUser != null) {
        if (isCurrentUser ||
            DateTime.now().difference(localUser.ttl) <= _staleAfter) {
          return;
        }
      }
      UserInfoDto? userDto;
      try {
        final result = await ref
            .read(batchReadCoalescerProvider)
            .readKey(BatchReadKey(BatchReadKind.user, this.userId));
        userDto = result.user;
      } catch (_) {
        if (!isCurrent()) return;
        if (localUser != null) return;
        userDto = await userApi.getUser(this.userId);
      }
      if (!isCurrent() || userDto == null) return;
      final fresh = UserEntity.fromDto(userDto, false, keepAlive: isCurrentUser);
      await repo.put(fresh);
    } catch (_) {
      if (isCurrent()) rethrow;
    }
  }

  Future<String?> changeUser({
    String? password,
    String? email,
    Uint8List? profilePicture,
    String? description,
    String? username,
    int? selectedBatch,
    String? selectedBatchColor,
  }) async {
    final repo = _repo;
    final operationRef = ref;
    final isCurrent = accountOperation(ref);
    final images = ref.read(userImageRepoProvider);
    try {
      final userApi = ref.watch(userApiProvider);
      final result = await userApi.updateUser(
        this.userId,
        UserUpdateDto(
          password: password,
          email: email,
          description: description,
          username: username,
          selectedBatch: selectedBatch,
          selectedBatchColor: selectedBatchColor,
          image: profilePicture == null ? null : base64Encode(profilePicture),
        ),
      );

      if (!operationRef.mounted || !isCurrent()) return "Session ended";
      final userEntity = state.value;
      if (result != null && userEntity != null) {
        final userDto = userEntity.copyUserWith(
          result,
          selectedBatch,
          selectedBatchColor,
        );
        await repo.put(userDto);
        if (!isCurrent()) return null;
        if (profilePicture != null) {
          await replaceRemoteImage(
            operationRef,
            kind: RemoteImageKind.user,
            id: this.userId,
            thumbnailUrl: result.profileImageSmall,
            imageUrl: result.profileImage,
          );
          if (!operationRef.mounted || !isCurrent()) return null;
          unawaited(
            images
                .overrideUrl(this.userId, result.profileImage!, true)
                .then<void>(
                  (_) {},
                  onError: (Object error, StackTrace stack) {
                    reportFailure(FailureSite.profileImages, error, stack);
                  },
                ),
          );
        }
      }
      return null;
    } on ApiException catch (e) {
      return e.message ?? "Something unexpected happened";
    }
  }
}

@riverpod
Future<String?> userByIdUsername(Ref ref, String userId) async {
  return await ref.watch(
    userServiceProvider(userId).selectAsync((e) => e?.username),
  );
}

@riverpod
Future<int?> userByIdSelectedBatch(Ref ref, String userId) async {
  return await ref.watch(
    userServiceProvider(userId).selectAsync((e) => e?.selectedBatch),
  );
}

@riverpod
Future<String?> userByIdDescription(Ref ref, String userId) async {
  return await ref.watch(
    userServiceProvider(userId).selectAsync((e) => e?.description),
  );
}

@riverpod
Future<SeasonEntity?> userByIdBestSeason(Ref ref, String userId) async {
  return await ref.watch(
    userServiceProvider(userId).selectAsync((e) => e?.bestSeason),
  );
}

@riverpod
FutureOr<UserEntity?> currentUser(Ref ref) {
  if (!ref.watch(accountSessionProvider).isActive) return null;
  final userId = ref.watch(userIdProvider);
  return ref.watch(userServiceProvider(userId)).asData?.value;
}
