import 'dart:async';
import 'dart:collection';

import 'package:buff_lisa/data/config/openapi_config.dart';
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:openapi/api.dart';

/// The resource kinds supported by the authenticated batch-read endpoint.
enum BatchReadKind {
  pinImage,
  pinImageThumbnail,
  userImageSmall,
  userImage,
  groupImageSmall,
  groupImage,
  groupPinImage,
  user,
  pinLikes,
  userProgression,
  groupProgression,
}

/// A single, de-duplicatable resource read.
class BatchReadKey {
  const BatchReadKey(this.kind, this.id);

  final BatchReadKind kind;
  final String id;

  @override
  bool operator ==(Object other) =>
      other is BatchReadKey && other.kind == kind && other.id == id;

  @override
  int get hashCode => Object.hash(kind, id);
}

BatchReadItemKindEnum batchItemKind(BatchReadKind kind) => switch (kind) {
  BatchReadKind.pinImage => BatchReadItemKindEnum.pinImage,
  BatchReadKind.pinImageThumbnail => BatchReadItemKindEnum.pinImageThumbnail,
  BatchReadKind.userImageSmall => BatchReadItemKindEnum.userImageSmall,
  BatchReadKind.userImage => BatchReadItemKindEnum.userImage,
  BatchReadKind.groupImageSmall => BatchReadItemKindEnum.groupImageSmall,
  BatchReadKind.groupImage => BatchReadItemKindEnum.groupImage,
  BatchReadKind.groupPinImage => BatchReadItemKindEnum.groupPinImage,
  BatchReadKind.user => BatchReadItemKindEnum.user,
  BatchReadKind.pinLikes => BatchReadItemKindEnum.pinLikes,
  BatchReadKind.userProgression => BatchReadItemKindEnum.userProgression,
  BatchReadKind.groupProgression => BatchReadItemKindEnum.groupProgression,
};

BatchReadResultKindEnum batchResultKind(BatchReadItemKindEnum kind) =>
    switch (kind) {
      BatchReadItemKindEnum.pinImage => BatchReadResultKindEnum.pinImage,
      BatchReadItemKindEnum.pinImageThumbnail =>
        BatchReadResultKindEnum.pinImageThumbnail,
      BatchReadItemKindEnum.userImageSmall =>
        BatchReadResultKindEnum.userImageSmall,
      BatchReadItemKindEnum.userImage => BatchReadResultKindEnum.userImage,
      BatchReadItemKindEnum.groupImageSmall =>
        BatchReadResultKindEnum.groupImageSmall,
      BatchReadItemKindEnum.groupImage => BatchReadResultKindEnum.groupImage,
      BatchReadItemKindEnum.groupPinImage =>
        BatchReadResultKindEnum.groupPinImage,
      BatchReadItemKindEnum.user => BatchReadResultKindEnum.user,
      BatchReadItemKindEnum.pinLikes => BatchReadResultKindEnum.pinLikes,
      BatchReadItemKindEnum.userProgression =>
        BatchReadResultKindEnum.userProgression,
      BatchReadItemKindEnum.groupProgression =>
        BatchReadResultKindEnum.groupProgression,
      _ => throw ArgumentError.value(kind, 'kind'),
    };

BatchReadKind batchReadKind(BatchReadResultKindEnum kind) => switch (kind) {
  BatchReadResultKindEnum.pinImage => BatchReadKind.pinImage,
  BatchReadResultKindEnum.pinImageThumbnail => BatchReadKind.pinImageThumbnail,
  BatchReadResultKindEnum.userImageSmall => BatchReadKind.userImageSmall,
  BatchReadResultKindEnum.userImage => BatchReadKind.userImage,
  BatchReadResultKindEnum.groupImageSmall => BatchReadKind.groupImageSmall,
  BatchReadResultKindEnum.groupImage => BatchReadKind.groupImage,
  BatchReadResultKindEnum.groupPinImage => BatchReadKind.groupPinImage,
  BatchReadResultKindEnum.user => BatchReadKind.user,
  BatchReadResultKindEnum.pinLikes => BatchReadKind.pinLikes,
  BatchReadResultKindEnum.userProgression => BatchReadKind.userProgression,
  BatchReadResultKindEnum.groupProgression => BatchReadKind.groupProgression,
  _ => throw ArgumentError.value(kind, 'kind'),
};

typedef BatchReadTransport = Future<List<BatchReadResult>> Function(
  List<BatchReadItem> items,
);

/// Adapts the generated client to the small transport used by the coalescer.
class BatchReadApiTransport {
  BatchReadApiTransport(this._api);

  final BatchApi _api;

  Future<List<BatchReadResult>> call(List<BatchReadItem> items) async =>
      (await _api.batchRead(BatchReadRequest(requests: items)))?.results ?? [];
}

class BatchReadFailure implements Exception {
  const BatchReadFailure(this.key, this.status);

  final BatchReadKey key;
  final int status;

  @override
  String toString() =>
      'Batch read failed for ${key.kind.name}:${key.id} ($status)';
}

class BatchReadDisposedException implements Exception {
  const BatchReadDisposedException();
}

/// Identifies one authenticated client session.
///
/// User IDs alone are insufficient: logging out and back in as the same
/// account must invalidate work started with the old token.
class SessionIdentity {
  const SessionIdentity({
    required this.userId,
    required this.refreshToken,
    this.epoch = 0,
  });

  final String? userId;
  final String? refreshToken;

  /// Separates work from before and after a local data reset.
  final int epoch;

  @override
  bool operator ==(Object other) =>
      other is SessionIdentity &&
      other.userId == userId &&
      other.refreshToken == refreshToken &&
      other.epoch == epoch;

  @override
  int get hashCode => Object.hash(userId, refreshToken, epoch);

  @override
  String toString() => 'SessionIdentity(userId: $userId)';
}

/// Coalesces independent cache misses for the lifetime of one authenticated
/// API client. Results deliberately are not cached here: each repository owns
/// its own cache policy, including negative and stale-value behavior.
class BatchReadCoalescer {
  BatchReadCoalescer({
    required BatchReadTransport read,
    this.window = const Duration(milliseconds: 12),
    this.maxConcurrentBatches = 2,
    this.onResult,
  }) : _read = read;

  static const maxItemsPerRequest = 100;

  final BatchReadTransport _read;
  final Duration window;
  final int maxConcurrentBatches;
  final void Function(BatchReadKey key, BatchReadResult result)? onResult;
  final Map<BatchReadKey, Completer<BatchReadResult>> _requests = {};
  final Map<BatchReadKey, Completer<BatchReadResult>> _pending = {};
  final Set<Completer<BatchReadResult>> _inFlight = {};
  final Queue<List<MapEntry<BatchReadKey, Completer<BatchReadResult>>>>
  _queuedChunks = Queue();
  Timer? _timer;
  int _activeBatches = 0;
  bool _disposed = false;

  Future<BatchReadResult> readKey(BatchReadKey key) {
    if (_disposed)
      return Future<BatchReadResult>.error(const BatchReadDisposedException());
    final existing = _requests[key];
    if (existing != null) return existing.future;

    final completer = Completer<BatchReadResult>();
    _requests[key] = completer;
    _pending[key] = completer;
    _timer ??= Timer(window, _flush);
    return completer.future;
  }

  void _flush() {
    _timer = null;
    if (_disposed || _pending.isEmpty) return;

    final batch = Map<BatchReadKey, Completer<BatchReadResult>>.from(_pending);
    _pending.clear();
    _inFlight.addAll(batch.values);
    final entries = batch.entries.toList(growable: false);
    final chunks = <List<MapEntry<BatchReadKey, Completer<BatchReadResult>>>>[];
    for (var index = 0; index < entries.length; index += maxItemsPerRequest) {
      chunks.add(
        entries.sublist(
          index,
          (index + maxItemsPerRequest).clamp(0, entries.length),
        ),
      );
    }
    _queuedChunks.addAll(chunks);
    _pumpChunks();
  }

  void _pumpChunks() {
    if (_disposed) return;
    final limit = maxConcurrentBatches < 1 ? 1 : maxConcurrentBatches;
    while (_activeBatches < limit && _queuedChunks.isNotEmpty) {
      final chunk = _queuedChunks.removeFirst();
      _activeBatches++;
      unawaited(_readChunk(chunk));
    }
  }

  Future<void> _readChunk(
    List<MapEntry<BatchReadKey, Completer<BatchReadResult>>> chunk,
  ) async {
    try {
      final results = await _read([
        for (final entry in chunk)
          BatchReadItem(kind: batchItemKind(entry.key.kind), id: entry.key.id),
      ]);
      if (_disposed) return;
      final resultByKey = <BatchReadKey, BatchReadResult>{
        for (final result in results)
          BatchReadKey(batchReadKind(result.kind), result.id): result,
      };
      for (final entry in chunk) {
        final result = resultByKey[entry.key];
        if (result == null) {
          entry.value.completeError(BatchReadFailure(entry.key, 502));
        } else if (result.status >= 200 && result.status < 300) {
          onResult?.call(entry.key, result);
          entry.value.complete(result);
        } else {
          entry.value.completeError(BatchReadFailure(entry.key, result.status));
        }
        if (identical(_requests[entry.key], entry.value)) {
          _requests.remove(entry.key);
        }
      }
    } catch (error, stackTrace) {
      if (!_disposed) {
        for (final entry in chunk) {
          entry.value.completeError(error, stackTrace);
          if (identical(_requests[entry.key], entry.value)) {
            _requests.remove(entry.key);
          }
        }
      }
    } finally {
      _inFlight.removeAll(chunk.map((entry) => entry.value));
      _activeBatches--;
      _pumpChunks();
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    const error = BatchReadDisposedException();
    for (final completer in [..._pending.values, ..._inFlight]) {
      if (!completer.isCompleted) completer.completeError(error);
    }
    _pending.clear();
    _queuedChunks.clear();
    _inFlight.clear();
    _requests.clear();
  }
}

DateTime? _parseAmzDate(String value) {
  final trimmed = value.trim();
  if (trimmed.length != 16 ||
      trimmed[8] != 'T' ||
      (trimmed[15] != 'Z' && trimmed[15] != 'z')) {
    return null;
  }
  final year = int.tryParse(trimmed.substring(0, 4));
  final month = int.tryParse(trimmed.substring(4, 6));
  final day = int.tryParse(trimmed.substring(6, 8));
  final hour = int.tryParse(trimmed.substring(9, 11));
  final minute = int.tryParse(trimmed.substring(11, 13));
  final second = int.tryParse(trimmed.substring(13, 15));
  if (year == null ||
      month == null ||
      day == null ||
      hour == null ||
      minute == null ||
      second == null) {
    return null;
  }
  return DateTime.utc(year, month, day, hour, minute, second);
}

/// Parses S3 SigV4 (`X-Amz-Date` + `X-Amz-Expires`) or SigV2 (`Expires`)
/// expiration timestamps from a presigned URL, or returns null when absent.
///
/// Scans the raw query string directly to avoid `Uri.tryParse` +
/// `queryParameters` map allocations when registering hundreds of synced URLs.
DateTime? presignedUrlExpiresAt(String url) {
  final queryStart = url.indexOf('?');
  if (queryStart < 0 || queryStart + 1 >= url.length) return null;
  final hashIndex = url.indexOf('#', queryStart + 1);
  final queryEnd = hashIndex < 0 ? url.length : hashIndex;

  String? amzDate;
  String? amzExpires;
  String? epochExpires;

  var pos = queryStart + 1;
  while (pos < queryEnd) {
    var amp = url.indexOf('&', pos);
    if (amp < 0 || amp > queryEnd) amp = queryEnd;
    final eq = url.indexOf('=', pos);
    if (eq > pos && eq < amp) {
      final keyLen = eq - pos;
      if (keyLen == 10 && _equalsIgnoreAsciiCase(url, pos, 'x-amz-date')) {
        amzDate = _decodeQueryValue(url.substring(eq + 1, amp));
      } else if (keyLen == 13 &&
          _equalsIgnoreAsciiCase(url, pos, 'x-amz-expires')) {
        amzExpires = _decodeQueryValue(url.substring(eq + 1, amp));
      } else if (keyLen == 7 && _equalsIgnoreAsciiCase(url, pos, 'expires')) {
        epochExpires = _decodeQueryValue(url.substring(eq + 1, amp));
      }
    }
    pos = amp + 1;
  }
  if (amzDate != null && amzExpires != null) {
    final signedAt = _parseAmzDate(amzDate);
    final seconds = int.tryParse(amzExpires);
    if (signedAt != null && seconds != null && seconds >= 0) {
      return signedAt.add(Duration(seconds: seconds));
    }
  }
  if (epochExpires != null) {
    final epochSeconds = int.tryParse(epochExpires);
    if (epochSeconds != null && epochSeconds > 0) {
      return DateTime.fromMillisecondsSinceEpoch(
        epochSeconds * 1000,
        isUtc: true,
      );
    }
  }
  return null;
}

bool _equalsIgnoreAsciiCase(String source, int offset, String lowerTarget) {
  for (var i = 0; i < lowerTarget.length; i++) {
    var c = source.codeUnitAt(offset + i);
    if (c >= 0x41 && c <= 0x5A) c += 0x20;
    if (c != lowerTarget.codeUnitAt(i)) return false;
  }
  return true;
}

String _decodeQueryValue(String raw) {
  if (!raw.contains('%') && !raw.contains('+')) return raw;
  try {
    return Uri.decodeQueryComponent(raw);
  } catch (_) {
    return raw;
  }
}

/// Returns true when [url] carries a presigned expiration timestamp that has
/// already passed or is within [margin] of expiring.
bool isPresignedUrlExpired(
  String url, {
  DateTime? now,
  Duration margin = const Duration(seconds: 30),
}) {
  final expiresAt = presignedUrlExpiresAt(url);
  if (expiresAt == null) return false;
  final threshold = (now ?? DateTime.now()).toUtc().add(margin);
  return !expiresAt.isAfter(threshold);
}

class _SuppliedImageUrl {
  const _SuppliedImageUrl(this.value, this.expiresAt, this.renewed);

  final String value;
  final DateTime expiresAt;
  final bool renewed;
}

/// A small LRU registry for short-lived URLs supplied with sync/list DTOs.
/// It has no byte data and is disposed with the authenticated API session.
class SuppliedImageUrlRegistry {
  SuppliedImageUrlRegistry({
    this.maxEntries = 1000,
    this.urlTtl = const Duration(minutes: 5),
    this.expiryMargin = const Duration(seconds: 30),
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now;

  final int maxEntries;
  final Duration urlTtl;
  final Duration expiryMargin;
  final DateTime Function() _now;
  final LinkedHashMap<BatchReadKey, _SuppliedImageUrl> _urls = LinkedHashMap();

  final _changes = StreamController<BatchReadKey>.broadcast();
  final Map<String, Set<void Function(BatchReadKey)>> _idListeners = {};

  Stream<BatchReadKey> get changes => _changes.stream;

  /// Subscribes only to URL registrations matching [id] and one of [kinds].
  Stream<BatchReadKey> watchKeys(String id, Set<BatchReadKind> kinds) {
    late StreamController<BatchReadKey> controller;
    void onKey(BatchReadKey key) {
      if (kinds.contains(key.kind) && !controller.isClosed) {
        controller.add(key);
      }
    }

    controller = StreamController<BatchReadKey>(
      onListen: () {
        if (_changes.isClosed) {
          unawaited(controller.close());
          return;
        }
        _idListeners.putIfAbsent(id, () => {}).add(onKey);
      },
      onCancel: () {
        final listeners = _idListeners[id];
        if (listeners != null) {
          listeners.remove(onKey);
          if (listeners.isEmpty) _idListeners.remove(id);
        }
      },
    );
    return controller.stream;
  }

  void dispose() {
    _idListeners.clear();
    unawaited(_changes.close());
  }

  /// Publishes new metadata URLs so mounted consumers can retry. Endpoint
  /// results are already consumed by their requesting image load and pass
  /// [notify] as false to avoid recursively retrying a failed download.
  void register(
    BatchReadKind kind,
    String id,
    String? url, {
    bool notify = true,
    bool renewed = false,
  }) {
    final key = BatchReadKey(kind, id);
    if (url == null || url.isEmpty) {
      _urls.remove(key);
      return;
    }
    final existing = _urls[key];
    final now = _now();
    if (existing != null &&
        existing.value == url &&
        existing.expiresAt.isAfter(now)) {
      _urls.remove(key);
      _urls[key] = renewed && !existing.renewed
          ? _SuppliedImageUrl(existing.value, existing.expiresAt, true)
          : existing;
      return;
    }
    var expiresAt = now.add(urlTtl);
    final signedExpiresAt = presignedUrlExpiresAt(url);
    if (signedExpiresAt != null) {
      final effectiveExpiry = signedExpiresAt.subtract(expiryMargin);
      if (!effectiveExpiry.isAfter(now.toUtc())) {
        if (_urls[key]?.value == url) _urls.remove(key);
        return;
      }
      if (effectiveExpiry.isBefore(expiresAt.toUtc())) {
        expiresAt = effectiveExpiry;
      }
    }
    final previous = _urls.remove(key);
    final effectiveRenewed =
        renewed ||
        (previous != null && previous.value == url && previous.renewed);
    _urls[key] = _SuppliedImageUrl(url, expiresAt, effectiveRenewed);
    while (_urls.length > maxEntries) {
      _urls.remove(_urls.keys.first);
    }
    if (notify && previous?.value != url && !_changes.isClosed) {
      if (_changes.hasListener) {
        _changes.add(key);
      }
      final listeners = _idListeners[id];
      if (listeners != null && listeners.isNotEmpty) {
        for (final listener in listeners.toList(growable: false)) {
          listener(key);
        }
      }
    }
  }

  String? lookup(BatchReadKind kind, String id, {bool renewedOnly = false}) {
    final key = BatchReadKey(kind, id);
    final entry = _urls.remove(key);
    if (entry == null) return null;
    if (!entry.expiresAt.isAfter(_now())) return null;
    _urls[key] = entry;
    if (renewedOnly && !entry.renewed) return null;
    return entry.value;
  }

  void invalidate(BatchReadKind kind, String id, String url) {
    final key = BatchReadKey(kind, id);
    if (_urls[key]?.value == url) _urls.remove(key);
  }

  /// Drops every cached original/update URL associated with pins whose group
  /// access was revoked. Update keys use the `photo:<pinId>:<photoId>` form.
  void invalidatePinPhotos(Iterable<String> pinIds) {
    final ids = pinIds.toSet();
    if (ids.isEmpty) return;
    _urls.removeWhere((key, _) {
      if (key.kind != BatchReadKind.pinImage &&
          key.kind != BatchReadKind.pinImageThumbnail) {
        return false;
      }
      return ids.any(
        (pinId) => key.id == pinId || key.id.startsWith('photo:$pinId:'),
      );
    });
  }
}

final batchReadCoalescerProvider = Provider<BatchReadCoalescer>((ref) {
  final session = watchSession(ref);
  final transport = BatchReadApiTransport(
    BatchApi(ref.watch(openApiConfigProvider)),
  );
  final suppliedUrls = ref.watch(suppliedImageUrlRegistryProvider);
  final coalescer = BatchReadCoalescer(
    read: (items) {
      // Widgets can rebuild while logout is still clearing local data. Those
      // reads belong to no account and must not reach the protected endpoint.
      if (session.userId?.isNotEmpty != true) {
        return Future.error(const BatchReadDisposedException());
      }
      return transport.call(items);
    },
    onResult: (key, result) =>
        suppliedUrls.register(key.kind, key.id, result.imageUrl, notify: false),
  );
  ref.onDispose(coalescer.dispose);
  return coalescer;
});

final suppliedImageUrlRegistryProvider = Provider<SuppliedImageUrlRegistry>((
  ref,
) {
  // A URL is an authenticated, short-lived credential. Rebuild the registry
  // whenever the account session changes so it cannot cross account bounds.
  watchSession(ref);
  final registry = SuppliedImageUrlRegistry();
  ref.onDispose(registry.dispose);
  return registry;
});

/// Watches the authenticated session and safely falls back to the user ID in
/// lightweight provider tests that omit application bootstrap. The watched
/// global provider makes production providers rebuild when a token rotates for
/// the same account.
SessionIdentity watchSession(Ref ref) {
  try {
    final data = ref.watch(
      globalDataServiceProvider.select(
        (data) => (
          userId: data.userId,
          refreshToken: data.refreshToken,
          epoch: data.sessionEpoch,
        ),
      ),
    );
    return SessionIdentity(
      userId: data.userId,
      refreshToken: data.refreshToken,
      epoch: data.epoch,
    );
  } catch (_) {
    try {
      return SessionIdentity(
        userId: ref.watch(userIdProvider),
        refreshToken: null,
      );
    } catch (_) {
      return const SessionIdentity(userId: null, refreshToken: null);
    }
  }
}

/// Captures the session that started a background cache operation. A few
/// lightweight provider tests intentionally omit the application bootstrap
/// override for [globalDataOnceProvider], so this helper tolerates an
/// unavailable global provider while remaining strict in a running app.
SessionIdentity captureSession(Ref ref) {
  try {
    final data = ref.read(globalDataServiceProvider);
    return SessionIdentity(
      userId: data.userId,
      refreshToken: data.refreshToken,
      epoch: data.sessionEpoch,
    );
  } catch (_) {
    try {
      return SessionIdentity(
        userId: ref.read(userIdProvider),
        refreshToken: null,
      );
    } catch (_) {
      return const SessionIdentity(userId: null, refreshToken: null);
    }
  }
}

bool isCurrentSession(Ref ref, SessionIdentity? capturedSession) {
  if (!ref.mounted) return false;
  if (capturedSession == null) return true;
  try {
    final data = ref.read(globalDataServiceProvider);
    return data.userId == capturedSession.userId &&
        data.refreshToken == capturedSession.refreshToken &&
        data.sessionEpoch == capturedSession.epoch;
  } catch (_) {
    try {
      // An isolated test can provide only userIdProvider. There is no token
      // generation to compare in that mode, so retain the account guard.
      return capturedSession.refreshToken == null &&
          ref.read(userIdProvider) == capturedSession.userId;
    } catch (_) {
      return true;
    }
  }
}

/// Compatibility helpers for consumers that only need an account ID. New
/// background work must use [captureSession] and [isCurrentSession].
String? captureSessionUserId(Ref ref) => captureSession(ref).userId;

bool isCurrentSessionUser(Ref ref, String? capturedUserId) {
  if (!ref.mounted) return false;
  if (capturedUserId == null) return true;
  try {
    return ref.read(userIdProvider) == capturedUserId;
  } catch (_) {
    return true;
  }
}

void registerPinImageUrl(Object reader, PinWithOptionalImageDto pin) {
  if (pin.image == null || pin.image!.isEmpty) return;
  final registry = _readSuppliedImageUrlRegistry(reader);
  if (registry == null) {
    // The application supplies globalDataOnce during bootstrap. Keep model
    // hydration usable in isolated service tests that intentionally omit it.
    return;
  }
  registry.register(BatchReadKind.pinImage, pin.id, pin.image);
}

/// Original photographs use pin cache keys, while later photos use their own
/// photo keys. Profile photo histories can supply URLs without a feed read.
void registerOriginalPinPhotoImageUrls(
  Object reader,
  String pinId,
  Iterable<PinPhotoDto> photos, {
  bool notify = true,
  bool renewed = false,
}) {
  final registry = _readSuppliedImageUrlRegistry(reader);
  if (registry == null) return;
  for (final photo in photos) {
    final ids = ['photo:$pinId:${photo.id}', if (photo.isOriginal) pinId];
    for (final id in ids) {
      registry.register(
        BatchReadKind.pinImage,
        id,
        photo.image,
        notify: notify,
        renewed: renewed,
      );
      registry.register(
        BatchReadKind.pinImageThumbnail,
        id,
        photo.imageThumbnail,
        notify: notify,
        renewed: renewed,
      );
    }
  }
}

void registerGroupImageUrls(Object reader, GroupDto group) {
  if (group.profileImage == null &&
      group.profileImageSmall == null &&
      group.pinImage == null) {
    return;
  }
  final registry = _readSuppliedImageUrlRegistry(reader);
  if (registry == null) return;
  registry.register(BatchReadKind.groupImage, group.id, group.profileImage);
  registry.register(
    BatchReadKind.groupImageSmall,
    group.id,
    group.profileImageSmall,
  );
  registry.register(BatchReadKind.groupPinImage, group.id, group.pinImage);
}

void registerUserImageSmallUrl(Object reader, String userId, String? url) {
  if (url == null || url.isEmpty) return;
  _readSuppliedImageUrlRegistry(reader)
      ?.register(BatchReadKind.userImageSmall, userId, url);
}

SuppliedImageUrlRegistry? _readSuppliedImageUrlRegistry(Object reader) {
  try {
    return switch (reader) {
      Ref ref => ref.read(suppliedImageUrlRegistryProvider),
      WidgetRef ref => ref.read(suppliedImageUrlRegistryProvider),
      _ => null,
    };
  } catch (_) {
    return null;
  }
}
