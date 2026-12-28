import 'dart:async';

import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/data/service/photo_library.dart';
import 'package:buff_lisa/features/pin/presentation/pin_presence_range.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:openapi/api.dart';

final pinPhotoHistoryProvider =
    StreamProvider.autoDispose.family<List<PinPhotoDto>, String>(
      (ref, pinId) => ref.watch(photoLibraryProvider).watchHistory(pinId),
      retry: (_, _) => null,
    );

bool canAddPinPhotoHere(Position? userPosition, PinEntity pin) {
  return pin.lastSynced != null &&
      userPosition != null &&
      userPosition.accuracy.isFinite &&
      userPosition.accuracy >= 0 &&
      userPosition.accuracy <= 50 &&
      isPinWithinPresenceRange(userPosition, pin);
}

class PinPhotoUploadRetry {
  PinPhotoRequestDto? _pendingRequest;

  PinPhotoRequestDto? get pendingRequest => _pendingRequest;

  PinPhotoRequestDto prepare(PinPhotoRequestDto request) =>
      _pendingRequest ??= request;

  void handleApiFailure(ApiException error) {
    if (!isAmbiguousPinPhotoFailure(error)) clear();
  }

  void clear() => _pendingRequest = null;

  Future<PinPhotoDto?> submit(
    Future<PinPhotoDto?> Function(PinPhotoRequestDto request) send,
  ) async {
    final request = _pendingRequest;
    if (request == null) {
      throw StateError('No pin photo upload is pending.');
    }
    final response = await send(request);
    _pendingRequest = null;
    return response;
  }
}

bool isAmbiguousPinPhotoFailure(ApiException error) =>
    error.code == 408 || error.code >= 500 || error.innerException != null;
