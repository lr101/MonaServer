import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/data/config/openapi_config.dart';
import 'package:buff_lisa/data/repository/global_data_repository.dart';
import 'package:buff_lisa/data/service/global_data_service.dart';
import 'package:buff_lisa/data/service/shared_preferences_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:openapi/api.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

class SessionIdentity {
  const SessionIdentity({
    required this.userId,
    required this.refreshToken,
    this.epoch = 0,
  });

  final String? userId;
  final String? refreshToken;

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

typedef BatchResultHandler = void Function(BatchReadResult result);

class _BatchRequest {
  _BatchRequest(this.onResult);
  final BatchResultHandler? onResult;
  final completer = Completer<BatchReadResult>();
}

class BatchReadCoalescer {
  BatchReadCoalescer({
    required this._read,
    this.window = const Duration(milliseconds: 12),
    this.maxConcurrentBatches = 2,
    this.onRequest,
  });

  static const maxItemsPerRequest = 100;

  final BatchReadTransport _read;
  final Duration window;
  final int maxConcurrentBatches;
  final BatchResultHandler Function(BatchReadKey key)? onRequest;
  final Map<BatchReadKey, _BatchRequest> _requests = {};
  final Map<BatchReadKey, _BatchRequest> _pending = {};
  final Set<_BatchRequest> _inFlight = {};
  final Queue<List<MapEntry<BatchReadKey, _BatchRequest>>> _queuedChunks =
      Queue();
  Timer? _timer;
  int _activeBatches = 0;
  bool _disposed = false;

  Future<BatchReadResult> readKey(BatchReadKey key) {
    if (_disposed) {
      return Future<BatchReadResult>.error(const BatchReadDisposedException());
    }
    final existing = _requests[key];
    if (existing != null) return existing.completer.future;

    final request = _BatchRequest(onRequest?.call(key));
    _requests[key] = request;
    _pending[key] = request;
    if (_pending.length >= maxItemsPerRequest) {
      _timer?.cancel();
      _flush();
    } else {
      _timer ??= Timer(window, _flush);
    }
    return request.completer.future;
  }

  void _flush() {
    _timer = null;
    if (_disposed || _pending.isEmpty) return;

    final batch = Map<BatchReadKey, _BatchRequest>.from(_pending);
    _pending.clear();
    _inFlight.addAll(batch.values);
    final entries = batch.entries.toList(growable: false);
    final chunks = <List<MapEntry<BatchReadKey, _BatchRequest>>>[];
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
    List<MapEntry<BatchReadKey, _BatchRequest>> chunk,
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
          reportFailure(
            FailureSite.batchRead,
            const FormatException('The batch response lacks an item'),
            StackTrace.current,
          );
          entry.value.completer.completeError(BatchReadFailure(entry.key, 502));
        } else if (result.status >= 200 && result.status < 300) {
          entry.value.onResult?.call(result);
          entry.value.completer.complete(result);
        } else {
          entry.value.completer.completeError(
            BatchReadFailure(entry.key, result.status),
          );
        }
        if (identical(_requests[entry.key], entry.value)) {
          _requests.remove(entry.key);
        }
      }
    } catch (error, stackTrace) {
      if (!_disposed) {
        for (final entry in chunk) {
          entry.value.completer.completeError(error, stackTrace);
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
    for (final request in [..._pending.values, ..._inFlight]) {
      if (!request.completer.isCompleted) {
        request.completer.completeError(error);
      }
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

// External: S3 presigned URLs carry X-Amz-Date and X-Amz-Expires (SigV4) or Expires (SigV2).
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

String _stripUrlQueryAndFragment(String url) {
  final queryIndex = url.indexOf('?');
  final hashIndex = url.indexOf('#');
  final cut = switch ((queryIndex, hashIndex)) {
    (-1, -1) => url.length,
    (-1, final h) => h,
    (final q, -1) => q,
    (final q, final h) => q < h ? q : h,
  };
  return url.substring(0, cut);
}

class SuppliedImageUrlRegistry {
  SuppliedImageUrlRegistry({
    this.maxEntries = 4000,
    this.maxPersistedEntries = 1500,
    this.urlTtl = const Duration(minutes: 5),
    this.expiryMargin = const Duration(seconds: 30),
    this.persistDebounce = const Duration(milliseconds: 250),
    this._sharedPreferences,
    this._userId,
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now {
    _hydratePersisted();
  }

  final int maxEntries;
  final int maxPersistedEntries;
  final Duration urlTtl;
  final Duration expiryMargin;
  final Duration persistDebounce;
  final SharedPreferences? _sharedPreferences;
  final String? _userId;
  final DateTime Function() _now;
  final LinkedHashMap<BatchReadKey, _SuppliedImageUrl> _urls = LinkedHashMap();
  final LinkedHashMap<BatchReadKey, String> _objectUrls = LinkedHashMap();
  final Map<String, Object> _removals = {};
  Timer? _persistTimer;
  bool _persistDirty = false;
  bool _disposed = false;

  final _changes = StreamController<BatchReadKey>.broadcast();
  final Map<String, Set<void Function(BatchReadKey)>> _idListeners = {};

  Stream<BatchReadKey> get changes => _changes.stream;

  String? get _storageKey {
    final userId = _userId;
    if (_sharedPreferences == null || userId == null || userId.isEmpty) {
      return null;
    }
    return '${GlobalDataRepository.suppliedImageUrlsPrefix}$userId';
  }

  void _hydratePersisted() {
    final key = _storageKey;
    final prefs = _sharedPreferences;
    if (key == null || prefs == null) return;
    try {
      final raw = prefs.getString(key);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final now = _now().toUtc();
      for (final entry in decoded.entries) {
        final rawKey = entry.key;
        final rawUrl = entry.value;
        if (rawKey is! String || rawUrl is! String || rawUrl.isEmpty) continue;
        final sep = rawKey.indexOf(':');
        if (sep <= 0 || sep + 1 >= rawKey.length) continue;
        final kindIndex = int.tryParse(rawKey.substring(0, sep));
        if (kindIndex == null ||
            kindIndex < 0 ||
            kindIndex >= BatchReadKind.values.length) {
          continue;
        }
        final kind = BatchReadKind.values[kindIndex];
        final id = rawKey.substring(sep + 1);
        final readKey = BatchReadKey(kind, id);
        final objectUrl = _stripUrlQueryAndFragment(rawUrl);
        if (objectUrl.isNotEmpty) {
          _objectUrls[readKey] = objectUrl;
        }
        final signedExpiresAt = presignedUrlExpiresAt(rawUrl);
        if (signedExpiresAt != null) {
          final effectiveExpiry = signedExpiresAt.subtract(expiryMargin);
          if (effectiveExpiry.isAfter(now)) {
            _urls[readKey] = _SuppliedImageUrl(rawUrl, effectiveExpiry, false);
          }
        }
      }
      while (_objectUrls.length > maxPersistedEntries) {
        _objectUrls.remove(_objectUrls.keys.first);
      }
    } catch (error, stack) {
      reportFailure(FailureSite.imageUrls, error, stack);
    }
  }

  void _recordObjectUrl(BatchReadKey key, String url) {
    final objectUrl = _stripUrlQueryAndFragment(url);
    if (objectUrl.isEmpty) return;
    final previous = _objectUrls.remove(key);
    _objectUrls[key] = objectUrl;
    while (_objectUrls.length > maxPersistedEntries) {
      _objectUrls.remove(_objectUrls.keys.first);
    }
    if (previous != objectUrl || presignedUrlExpiresAt(url) != null) {
      _schedulePersist();
    }
  }

  void _schedulePersist() {
    if (_disposed || _storageKey == null) return;
    _persistDirty = true;
    _persistTimer ??= Timer(persistDebounce, _flushPersist);
  }

  void _flushPersist() {
    _persistTimer = null;
    if (!_persistDirty) return;
    _persistDirty = false;
    final key = _storageKey;
    final prefs = _sharedPreferences;
    if (key == null || prefs == null) return;
    final now = _now();
    final payload = <String, String>{};
    for (final entry in _objectUrls.entries) {
      final live = _urls[entry.key];
      final value =
          live != null && live.expiresAt.isAfter(now) ? live.value : entry.value;
      payload['${entry.key.kind.index}:${entry.key.id}'] = value;
    }
    unawaited(
      prefs.setString(key, jsonEncode(payload)).then<void>(
        (_) {},
        onError: (Object error, StackTrace stack) {
          reportFailure(FailureSite.imageUrls, error, stack);
        },
      ),
    );
  }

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
    if (_disposed) return;
    _disposed = true;
    _persistTimer?.cancel();
    _flushPersist();
    _idListeners.clear();
    unawaited(_changes.close());
  }

  void registerObjectUrl(BatchReadKind kind, String id, String? url) {
    if (url == null || url.isEmpty) return;
    final key = BatchReadKey(kind, id);
    _recordObjectUrl(key, url);
  }

  void register(
    BatchReadKind kind,
    String id,
    String? url, {
    bool notify = true,
    bool renewed = false,
  }) {
    final key = BatchReadKey(kind, id);
    _removals.remove(_pinIdOf(key));
    if (url == null || url.isEmpty) {
      _urls.remove(key);
      return;
    }
    _recordObjectUrl(key, url);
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
      expiresAt = effectiveExpiry;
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

  BatchResultHandler expectBatchResult(BatchReadKey key) {
    final pinId = _pinIdOf(key);
    final removed = pinId == null ? null : pinRemoval(pinId);
    return (result) {
      if (removed?.call() ?? false) return;
      register(key.kind, key.id, result.imageUrl, notify: false, renewed: true);
    };
  }

  bool Function() pinRemoval(String pinId) {
    final before = _removals[pinId];
    return () {
      final latest = _removals[pinId];
      return latest != null && !identical(latest, before);
    };
  }

  String? _pinIdOf(BatchReadKey key) => switch (key.kind) {
    BatchReadKind.pinImage || BatchReadKind.pinImageThumbnail =>
      key.id.startsWith('photo:') ? key.id.split(':')[1] : key.id,
    _ => null,
  };

  String? lookup(BatchReadKind kind, String id, {bool renewedOnly = false}) {
    final key = BatchReadKey(kind, id);
    final entry = _urls.remove(key);
    if (entry == null) return null;
    if (!entry.expiresAt.isAfter(_now())) return null;
    _urls[key] = entry;
    if (renewedOnly && !entry.renewed) return null;
    return entry.value;
  }

  String? lookupObjectUrl(BatchReadKind kind, String id) {
    final key = BatchReadKey(kind, id);
    final value = _objectUrls.remove(key);
    if (value == null) return null;
    _objectUrls[key] = value;
    return value;
  }

  void invalidate(BatchReadKind kind, String id, String url) {
    final failed = BatchReadKey(kind, id);
    final pinId = _pinIdOf(failed);
    _urls.removeWhere(
      (key, supplied) =>
          supplied.value == url &&
          (key == failed || pinId != null && _pinIdOf(key) == pinId),
    );
  }

  void invalidatePinPhotos(Iterable<String> pinIds) {
    final ids = pinIds.toSet();
    if (ids.isEmpty) return;
    for (final id in ids) {
      _removals[id] = Object();
    }
    _urls.removeWhere((key, _) => ids.contains(_pinIdOf(key)));
    final before = _objectUrls.length;
    _objectUrls.removeWhere((key, _) => ids.contains(_pinIdOf(key)));
    if (_objectUrls.length != before) {
      _schedulePersist();
    }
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
      if (session.userId?.isNotEmpty != true) {
        return Future.error(const BatchReadDisposedException());
      }
      return transport.call(items);
    },
    onRequest: suppliedUrls.expectBatchResult,
  );
  ref.onDispose(coalescer.dispose);
  return coalescer;
});

final suppliedImageUrlRegistryProvider = Provider<SuppliedImageUrlRegistry>((
  ref,
) {
  final session = watchSession(ref);
  SharedPreferences? prefs;
  try {
    prefs = ref.read(sharedPreferencesProvider);
  } catch (error, stack) {
    reportFailure(FailureSite.preferences, error, stack);
  }
  final registry = SuppliedImageUrlRegistry(
    sharedPreferences: prefs,
    userId: session.userId,
  );
  ref.onDispose(registry.dispose);
  return registry;
});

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
      return capturedSession.refreshToken == null &&
          ref.read(userIdProvider) == capturedSession.userId;
    } catch (_) {
      return true;
    }
  }
}

String? captureSessionUserId(Ref ref) => captureSession(ref).userId;

void registerPinImageUrl(Object reader, PinWithOptionalImageDto pin) {
  final hasImage = pin.image != null && pin.image!.isNotEmpty;
  final hasThumbnail =
      pin.imageThumbnail != null && pin.imageThumbnail!.isNotEmpty;
  if (!hasImage && !hasThumbnail) return;
  final registry = _readSuppliedImageUrlRegistry(reader);
  if (registry == null) {
    return;
  }
  if (hasImage) {
    registry.register(BatchReadKind.pinImage, pin.id, pin.image);
  }
  if (hasThumbnail) {
    registry.register(
      BatchReadKind.pinImageThumbnail,
      pin.id,
      pin.imageThumbnail,
    );
  }
}

void registerHydratedPinPhotoObjectUrls(
  Object reader,
  String pinId,
  Iterable<PinPhotoDto> photos,
) {
  final registry = _readSuppliedImageUrlRegistry(reader);
  if (registry == null) return;
  for (final photo in photos) {
    final ids = ['photo:$pinId:${photo.id}', if (photo.isOriginal) pinId];
    for (final id in ids) {
      registry.registerObjectUrl(BatchReadKind.pinImage, id, photo.image);
      registry.registerObjectUrl(
        BatchReadKind.pinImageThumbnail,
        id,
        photo.imageThumbnail,
      );
    }
  }
}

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
      Ref(mounted: true) && final ref => ref.read(
        suppliedImageUrlRegistryProvider,
      ),
      WidgetRef(:final context) && final ref when context.mounted => ref.read(
        suppliedImageUrlRegistryProvider,
      ),
      _ => null,
    };
  } catch (error, stack) {
    reportFailure(FailureSite.imageUrls, error, stack);
    return null;
  }
}
