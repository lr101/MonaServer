import 'dart:async';
import 'dart:collection';

import 'package:buff_lisa/core/async/settled.dart';
import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/data/database/database.dart';
import 'package:buff_lisa/data/entity/image_entity.dart';
import 'package:buff_lisa/data/repository/drift_repo.dart';
import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/util/core/cache_api.dart';
import 'package:buff_lisa/util/core/cache_impl.dart';
import 'package:buff_lisa/util/core/fast_hash.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'image_repository.g.dart';

Future<http.Response> _sendAbortableGet(
  http.Client client,
  Uri uri,
  ImageRequestCancellation? cancellation,
) async {
  final request = http.AbortableRequest(
    'GET',
    uri,
    abortTrigger: cancellation?.whenCancelled,
  );
  return await http.Response.fromStream(await client.send(request));
}

class ImageRequestCancellation {
  final Completer<void> _completion = Completer<void>();
  final Set<void Function()> _listeners = {};

  bool get isCancelled => _completion.isCompleted;
  Future<void> get whenCancelled => _completion.future;

  void addListener(void Function() listener) {
    if (isCancelled) {
      listener();
    } else {
      _listeners.add(listener);
    }
  }

  void removeListener(void Function() listener) => _listeners.remove(listener);

  void cancel() {
    if (isCancelled) return;
    _completion.complete();
    for (final listener in _listeners.toList(growable: false)) {
      listener();
    }
    _listeners.clear();
  }
}

class ImageDownloadException implements Exception {
  const ImageDownloadException(this.statusCode);

  final int statusCode;
}

class _ImageRequestCancelled implements Exception {
  const _ImageRequestCancelled();
}

class _MemoryImageEntry {
  _MemoryImageEntry({
    required this.bytes,
    required this.ttl,
    required this.keepAlive,
  });

  final Uint8List bytes;
  final DateTime ttl;
  bool keepAlive;
}

class _ImageWriteQueue {
  Future<void> tail = Future<void>.value();
  int pending = 0;
}

class ImageDownloadScheduler {
  ImageDownloadScheduler({int maxConcurrent = 6})
    : _maxConcurrent = maxConcurrent < 1 ? 1 : maxConcurrent;

  final int _maxConcurrent;
  http.Client? _httpClient;
  bool _closed = false;
  final Queue<Completer<void>> _waiting = Queue();
  int _active = 0;

  http.Client get httpClient {
    if (_closed) return http.Client();
    return _httpClient ??= http.Client();
  }

  void dispose() {
    if (_closed) return;
    _closed = true;
    _httpClient?.close();
    _httpClient = null;
  }

  Future<T> run<T>(
    Future<T> Function() operation, {
    ImageRequestCancellation? cancellation,
  }) async {
    await _acquire(cancellation);
    try {
      if (cancellation?.isCancelled == true) {
        throw const _ImageRequestCancelled();
      }
      return await operation();
    } finally {
      _release();
    }
  }

  Future<void> _acquire(ImageRequestCancellation? cancellation) {
    if (cancellation?.isCancelled == true) {
      return Future<void>.error(const _ImageRequestCancelled());
    }
    if (_active < _maxConcurrent && _waiting.isEmpty) {
      _active++;
      return Future<void>.value();
    }
    final waiter = Completer<void>();
    _waiting.addLast(waiter);
    void cancelWaiter() {
      if (_waiting.remove(waiter)) {
        waiter.completeError(const _ImageRequestCancelled());
      }
    }

    cancellation?.addListener(cancelWaiter);
    return waiter.future.whenComplete(
      () => cancellation?.removeListener(cancelWaiter),
    );
  }

  void _release() {
    if (_waiting.isEmpty) {
      _active--;
    } else {
      _waiting.removeFirst().complete();
    }
  }
}

class _ActiveImageRequest {
  _ActiveImageRequest(
    this.initialKeepAlive, {
    required this.contentVersion,
    this.retainedImage,
  }) : keepAlive = initialKeepAlive;

  final bool initialKeepAlive;
  final int contentVersion;
  final ImageEntity? retainedImage;
  bool keepAlive;
  final ImageRequestCancellation abort = ImageRequestCancellation();
  final Map<ImageRequestCancellation, void Function()> _consumers = {};
  bool _hasUncancelledConsumer = false;
  late final Future<Uint8List?> future;

  bool get isCancelled => abort.isCancelled;

  void addConsumer(
    ImageRequestCancellation? cancellation,
    void Function() onUnobserved,
  ) {
    if (cancellation == null) {
      _hasUncancelledConsumer = true;
      return;
    }
    if (_consumers.containsKey(cancellation)) return;
    void detach() {
      _consumers.remove(cancellation);
      cancellation.removeListener(detach);
      if (!_hasUncancelledConsumer && _consumers.isEmpty) {
        abort.cancel();
        onUnobserved();
      }
    }

    _consumers[cancellation] = detach;
    cancellation.addListener(detach);
  }

  void clearConsumers() {
    for (final entry in _consumers.entries) {
      entry.key.removeListener(entry.value);
    }
    _consumers.clear();
  }
}

abstract class IImageRepository implements CacheApi<ImageEntity> {
  ImageType get type;
  Future<Uint8List?> fetchImage(
    String id,
    bool keepAlive, {
    ImageRequestCancellation? cancellation,
  });
  Stream<Uint8List?> watchImageBytes(String id);
  Future<Uint8List> overrideUrl(String id, String url, bool keepAlive);
  Future<void> addImage(String id, Uint8List image, bool keepAlive);
}

class ImageRepository extends CacheImpl<ImageEntity>
    implements IImageRepository {
  final AppDatabase db;
  final Future<String?> Function(String) getImageUrl;
  final String? Function(String)? getSuppliedImageUrl;
  final void Function(String, String)? invalidateSuppliedImageUrl;
  final bool Function()? isSessionCurrent;
  final Future<http.Response> Function(Uri)? _customHttpGet;
  final Duration httpTimeout;
  final Duration negativeTtlDuration;
  final int _maxMemoryCacheItems;
  final ImageDownloadScheduler _downloadScheduler;
  final bool _ownsDownloadScheduler;
  @override
  final ImageType type;

  bool _disposed = false;

  bool get _canFetchRemote =>
      !_disposed && (isSessionCurrent == null || isSessionCurrent!());

  bool _canContinue(_ActiveImageRequest request) =>
      _canFetchRemote && !request.isCancelled;

  void dispose() {
    _disposed = true;
    db.session?.removeListener(dispose);
    if (_ownsDownloadScheduler) {
      _downloadScheduler.dispose();
    }
    for (final request in _activeRequests.values) {
      request.abort.cancel();
      request.clearConsumers();
    }
    _bytesCache.clear();
    _activeRequests.clear();
    _imageContentVersions.clear();
    _nextReplacementVersions.clear();
    _committedReplacementVersions.clear();
    _pendingImageRequests.clear();
    _pendingReplacementOperations.clear();
  }

  final Map<String, _ActiveImageRequest> _activeRequests = {};
  final Map<String, _ImageWriteQueue> _writeQueues = {};
  final Map<String, int> _imageContentVersions = {};
  final Map<String, int> _nextReplacementVersions = {};
  final Map<String, int> _committedReplacementVersions = {};
  final Map<String, int> _pendingImageRequests = {};
  final Map<String, int> _pendingReplacementOperations = {};
  final Map<String, int> _activeWatchers = {};
  final LinkedHashMap<String, _MemoryImageEntry> _bytesCache =
      LinkedHashMap<String, _MemoryImageEntry>();
  Future<void> _pruneQueue = Future<void>.value();

  ImageRepository({
    required this.db,
    required this.getImageUrl,
    this.getSuppliedImageUrl,
    this.invalidateSuppliedImageUrl,
    this.isSessionCurrent,
    required this.type,
    Future<http.Response> Function(Uri)? httpGet,
    this.httpTimeout = const Duration(seconds: 15),
    this.negativeTtlDuration = const Duration(minutes: 2),
    int maxMemoryCacheItems = 50,
    int maxConcurrentDownloads = 6,
    ImageDownloadScheduler? downloadScheduler,
    super.maxItems,
    super.ttlDuration,
  }) : _maxMemoryCacheItems = maxMemoryCacheItems < 1 ? 1 : maxMemoryCacheItems,
       _ownsDownloadScheduler = downloadScheduler == null,
       _downloadScheduler =
           downloadScheduler ??
           ImageDownloadScheduler(maxConcurrent: maxConcurrentDownloads),
       _customHttpGet = httpGet {
    db.session?.onRevoke(dispose);
  }

  Future<http.Response> _getHttpResponse(
    Uri uri,
    ImageRequestCancellation? cancellation,
  ) async {
    final attempt = ImageRequestCancellation();
    void cancelAttempt() => attempt.cancel();
    cancellation?.addListener(cancelAttempt);
    var timedOut = false;
    final timer = Timer(httpTimeout, () {
      timedOut = true;
      attempt.cancel();
    });
    try {
      if (attempt.isCancelled) throw const _ImageRequestCancelled();
      final response = _customHttpGet != null
          ? await _customHttpGet(uri)
          : await _sendAbortableGet(_downloadScheduler.httpClient, uri, attempt);
      if (attempt.isCancelled) throw const _ImageRequestCancelled();
      return response;
    } catch (_) {
      if (timedOut) throw TimeoutException('Image download timed out.');
      rethrow;
    } finally {
      timer.cancel();
      cancellation?.removeListener(cancelAttempt);
    }
  }

  String _cacheKey(String id) => '${type.name}:$id';

  int _contentVersion(String cacheKey) => _imageContentVersions[cacheKey] ?? 0;

  int _issueReplacementVersion(String cacheKey) {
    _pendingReplacementOperations.update(
      cacheKey,
      (count) => count + 1,
      ifAbsent: () => 1,
    );
    return _nextReplacementVersions.update(
      cacheKey,
      (version) => version + 1,
      ifAbsent: () => 1,
    );
  }

  void _finishReplacementOperation(String cacheKey) {
    final pending = _pendingReplacementOperations[cacheKey];
    if (pending == null || pending <= 1) {
      _pendingReplacementOperations.remove(cacheKey);
    } else {
      _pendingReplacementOperations[cacheKey] = pending - 1;
    }
    _cleanupGenerationState(cacheKey);
  }

  void _finishImageRequest(String cacheKey) {
    final pending = _pendingImageRequests[cacheKey];
    if (pending == null || pending <= 1) {
      _pendingImageRequests.remove(cacheKey);
    } else {
      _pendingImageRequests[cacheKey] = pending - 1;
    }
    _cleanupGenerationState(cacheKey);
  }

  void _cleanupGenerationState(String cacheKey) {
    if (_pendingImageRequests.containsKey(cacheKey) ||
        _pendingReplacementOperations.containsKey(cacheKey) ||
        _writeQueues.containsKey(cacheKey)) {
      return;
    }
    _imageContentVersions.remove(cacheKey);
    _nextReplacementVersions.remove(cacheKey);
    _committedReplacementVersions.remove(cacheKey);
  }

  @override
  int cacheIdFor(String id) => fastHash(_cacheKey(id));

  void _rememberBytes(
    String id,
    Uint8List bytes, {
    required DateTime ttl,
    required bool keepAlive,
  }) {
    if (_disposed || bytes.isEmpty) return;

    final existing = _bytesCache[id];
    if (existing != null && listEquals(existing.bytes, bytes)) {
      _bytesCache.remove(id);
      _bytesCache[id] = _MemoryImageEntry(
        bytes: existing.bytes,
        ttl: ttl,
        keepAlive: existing.keepAlive || keepAlive,
      );
      return;
    }

    if (_bytesCache.length >= _maxMemoryCacheItems &&
        !_bytesCache.containsKey(id)) {
      final oldestUnprotected = _bytesCache.keys.firstWhere(
        (key) => !_isProtected(_cacheKey(key)),
        orElse: () => _bytesCache.keys.first,
      );
      _bytesCache.remove(oldestUnprotected);
    }

    _bytesCache.remove(id);
    _bytesCache[id] = _MemoryImageEntry(
      bytes: bytes,
      ttl: ttl,
      keepAlive: keepAlive,
    );
  }

  _MemoryImageEntry? _readMemoryEntry(String id) {
    final entry = _bytesCache.remove(id);
    if (entry == null) return null;
    _bytesCache[id] = entry;
    return entry;
  }

  Uint8List? _readMemoryBytes(String id) => _readMemoryEntry(id)?.bytes;

  void _removeMemoryBytes(String id) {
    _bytesCache.remove(id);
  }

  bool _isProtected(String cacheKey) {
    return _activeWatchers.containsKey(cacheKey) ||
        _activeRequests.containsKey(cacheKey);
  }

  Future<Uint8List?> _joinActiveRequest(
    String id,
    String cacheKey,
    _ActiveImageRequest request,
    bool keepAlive,
    ImageRequestCancellation? cancellation,
  ) async {
    if (cancellation?.isCancelled == true) return null;
    request.addConsumer(cancellation, () {
      if (identical(_activeRequests[cacheKey], request)) {
        _activeRequests.remove(cacheKey);
      }
    });
    request.keepAlive = request.keepAlive || keepAlive;
    final image = await request.future;
    if (cancellation?.isCancelled == true || _disposed) return null;
    if (request.keepAlive) await _promoteKeepAlive(id);
    return image;
  }

  Future<T> _enqueueWrite<T>(String cacheKey, Future<T> Function() write) {
    final queue = _writeQueues.putIfAbsent(cacheKey, _ImageWriteQueue.new);
    queue.pending++;
    final operation = queue.tail.then<T>((_) => write());
    queue.tail = settled(operation);
    return operation.whenComplete(() {
      queue.pending--;
      if (queue.pending == 0 && identical(_writeQueues[cacheKey], queue)) {
        _writeQueues.remove(cacheKey);
      }
    });
  }

  ImageEntitiesCompanion _toCompanion(ImageEntity entity) {
    return ImageEntitiesCompanion(
      cacheKey: Value(entity.cacheKey),
      id: Value(entity.id),
      type: Value(entity.type),
      image: Value(entity.image),
      isarId: Value(entity.isarId),
      ttl: Value(entity.ttl),
      hits: Value(entity.hits),
      keepAlive: Value(entity.keepAlive),
      onlySession: Value(entity.onlySession),
      lastAccessedAt: Value(entity.lastAccessedAt),
    );
  }

  ImageEntity _fromDb(ImageDb data) {
    return ImageEntity(
      id: data.id,
      type: data.type,
      image: data.image,
      keepAlive: data.keepAlive,
      hits: data.hits,
      ttl: data.ttl,
      onlySession: data.onlySession,
      lastAccessedAt: data.lastAccessedAt,
    );
  }

  @override
  Future<void> put(ImageEntity item) async {
    await ready;
    await doPut(item);
    await _enqueuePrune();
  }

  @override
  Future<void> putMultiple(Iterable<ImageEntity> items) async {
    await ready;
    final values = items.toList();
    await doPutMultiple(values);
    await _enqueuePrune();
  }

  @override
  Stream<ImageEntity?> watchById(String id) {
    return Stream.fromFuture(ready)
        .asyncExpand((_) => _watchByCacheKey(_cacheKey(id)));
  }

  @override
  Future<ImageEntity?> get(String id) async {
    await ready;
    final entity = await _getByCacheKey(_cacheKey(id));
    if (entity != null) await _touch(entity);
    return entity;
  }

  @override
  Future<void> delete(String id) async {
    await ready;
    await _deleteByCacheKey(_cacheKey(id));
    _removeMemoryBytes(id);
  }

  @override
  Future<void> deleteMultiple(List<String> ids) async {
    await ready;
    final keys = ids.map(_cacheKey).toList();
    if (keys.isEmpty) return;
    await (db.delete(
      db.imageEntities,
    )..where((table) => table.cacheKey.isIn(keys))).go();
    for (final id in ids) {
      _removeMemoryBytes(id);
    }
  }

  @override
  Future<void> deleteAll() async {
    await ready;
    await doDeleteAll();
    _bytesCache.clear();
  }

  @override
  Future<List<ImageEntity?>> getList(List<String> ids) async {
    await ready;
    if (ids.isEmpty) return [];

    final keys = ids.map(_cacheKey).toList();
    final rows = await (db.select(
      db.imageEntities,
    )..where((table) => table.cacheKey.isIn(keys))).get();
    final entities = {for (final row in rows) row.cacheKey: _fromDb(row)};
    return ids.map((id) => entities[_cacheKey(id)]).toList();
  }

  @override
  Future<void> deleteOldestItems() async {
    await ready;
    await _enqueuePrune();
  }

  @override
  Future<void> doDelete(int isarId) async {
    await (db.delete(db.imageEntities)..where(
          (table) => table.type.equalsValue(type) & table.isarId.equals(isarId),
        ))
        .go();
    _bytesCache.clear();
  }

  @override
  Future<void> doDeleteAll() async {
    await (db.delete(
      db.imageEntities,
    )..where((table) => table.type.equalsValue(type))).go();
    _bytesCache.clear();
  }

  @override
  Future<void> doDeleteMultiple(List<int> isarIds) async {
    if (isarIds.isEmpty) return;
    await (db.delete(db.imageEntities)..where(
          (table) => table.type.equalsValue(type) & table.isarId.isIn(isarIds),
        ))
        .go();
    _bytesCache.clear();
  }

  @override
  Future<ImageEntity?> doGet(int isarId) async {
    final result =
        await (db.select(db.imageEntities)..where(
              (table) =>
                  table.type.equalsValue(type) & table.isarId.equals(isarId),
            ))
            .getSingleOrNull();
    return result == null ? null : _fromDb(result);
  }

  @override
  Future<List<ImageEntity>> doGetAll() async {
    final result = await (db.select(
      db.imageEntities,
    )..where((table) => table.type.equalsValue(type))).get();
    return result.map(_fromDb).toList();
  }

  @override
  Future<List<ImageEntity>> doGetList(List<int> isarIds) async {
    if (isarIds.isEmpty) return [];
    final result =
        await (db.select(db.imageEntities)..where(
              (table) =>
                  table.type.equalsValue(type) & table.isarId.isIn(isarIds),
            ))
            .get();
    return result.map(_fromDb).toList();
  }

  @override
  Future<int> doGetSize() async {
    final count = db.imageEntities.cacheKey.count();
    final query = db.selectOnly(db.imageEntities)
      ..where(db.imageEntities.type.equalsValue(type))
      ..addColumns([count]);
    final result = await query.getSingleOrNull();
    return await result?.read(count) ?? 0;
  }

  @override
  Future<List<ImageEntity>> doGetSortedByHits() async {
    final result =
        await (db.select(db.imageEntities)
              ..where((table) => table.type.equalsValue(type))
              ..orderBy([
                (table) => OrderingTerm(expression: table.hits),
                (table) => OrderingTerm(expression: table.cacheKey),
              ]))
            .get();
    return result.map(_fromDb).toList();
  }

  @override
  Future<void> doPut(ImageEntity item) async {
    await db.into(db.imageEntities).insertOnConflictUpdate(_toCompanion(item));
    if (item.image case final image? when image.isNotEmpty) {
      _rememberBytes(
        item.id,
        image,
        ttl: item.ttl,
        keepAlive: item.keepAlive,
      );
    } else {
      _removeMemoryBytes(item.id);
    }
  }

  @override
  Future<void> doPutMultiple(List<ImageEntity> items) async {
    if (items.isEmpty) return;
    await db.batch((batch) {
      batch.insertAllOnConflictUpdate(
        db.imageEntities,
        items.map(_toCompanion).toList(),
      );
    });
    for (final item in items) {
      if (item.image case final image? when image.isNotEmpty) {
        _rememberBytes(
          item.id,
          image,
          ttl: item.ttl,
          keepAlive: item.keepAlive,
        );
      } else {
        _removeMemoryBytes(item.id);
      }
    }
  }

  @override
  Future<void> startup() async {
    final now = DateTime.now();
    await (db.delete(db.imageEntities)..where(
          (table) =>
              table.type.equalsValue(type) &
              table.keepAlive.equals(false) &
              (table.onlySession.equals(true) |
                  table.ttl.isSmallerThanValue(now)),
        ))
        .go();
  }

  @override
  Stream<ImageEntity?> doWatchById(int isarId) {
    return (db.select(db.imageEntities)..where(
          (table) => table.type.equalsValue(type) & table.isarId.equals(isarId),
        ))
        .watchSingleOrNull()
        .map((result) => result == null ? null : _fromDb(result));
  }

  Future<ImageEntity?> _getByCacheKey(String cacheKey) async {
    final result = await (db.select(
      db.imageEntities,
    )..where((table) => table.cacheKey.equals(cacheKey))).getSingleOrNull();
    return result == null ? null : _fromDb(result);
  }

  Future<void> _deleteByCacheKey(String cacheKey) async {
    await (db.delete(
      db.imageEntities,
    )..where((table) => table.cacheKey.equals(cacheKey))).go();
  }

  Stream<ImageEntity?> _watchByCacheKey(String cacheKey) {
    final controller = StreamController<ImageEntity?>.broadcast();
    StreamSubscription<ImageDb?>? sourceSubscription;

    controller.onListen = () {
      _activeWatchers.update(cacheKey, (count) => count + 1, ifAbsent: () => 1);
      sourceSubscription =
          (db.select(db.imageEntities)
                ..where((table) => table.cacheKey.equals(cacheKey)))
              .watchSingleOrNull()
              .listen(
                (row) => controller.add(row == null ? null : _fromDb(row)),
                onError: controller.addError,
                onDone: controller.close,
              );
    };

    controller.onCancel = () async {
      final count = _activeWatchers[cacheKey];
      if (count == null || count <= 1) {
        _activeWatchers.remove(cacheKey);
      } else {
        _activeWatchers[cacheKey] = count - 1;
      }
      await sourceSubscription?.cancel();
      sourceSubscription = null;
      await _enqueuePrune();
    };

    return controller.stream;
  }

  Stream<Uint8List?> _watchBytesByCacheKey(String cacheKey) {
    return _watchByCacheKey(cacheKey).map((entity) {
      final image = entity?.image;
      if (image == null || image.isEmpty) return null;
      _rememberBytes(
        entity!.id,
        image,
        ttl: entity.ttl,
        keepAlive: entity.keepAlive,
      );
      return _readMemoryBytes(entity.id);
    });
  }

  @override
  Stream<Uint8List?> watchImageBytes(String id) {
    return Stream.fromFuture(ready)
        .asyncExpand((_) => _watchBytesByCacheKey(_cacheKey(id)))
        .distinct();
  }

  @override
  Future<Uint8List?> fetchImage(
    String id,
    bool keepAlive, {
    ImageRequestCancellation? cancellation,
  }) async {
    await ready;
    if (_disposed || cancellation?.isCancelled == true) return null;
    final cacheKey = _cacheKey(id);
    final contentVersion = _contentVersion(cacheKey);
    final activeRequest = _activeRequests[cacheKey];
    if (activeRequest != null &&
        !activeRequest.isCancelled &&
        activeRequest.contentVersion == contentVersion) {
      return await _joinActiveRequest(
        id,
        cacheKey,
        activeRequest,
        keepAlive,
        cancellation,
      );
    }

    final now = DateTime.now();
    final memoryEntry = _readMemoryEntry(id);
    if (memoryEntry != null &&
        memoryEntry.ttl.isAfter(now) &&
        (!keepAlive || memoryEntry.keepAlive)) {
      return memoryEntry.bytes;
    }

    final cachedImage = await _getByCacheKey(cacheKey);
    if (_disposed || cancellation?.isCancelled == true) return null;
    final retainedImage = cachedImage?.keepAlive == true ? cachedImage : null;
    if (cachedImage != null) {
      final image = cachedImage.image;
      if (image != null && image.isNotEmpty) {
        final promotesKeepAlive = keepAlive && !cachedImage.keepAlive;
        final needsTouch =
            promotesKeepAlive ||
            cachedImage.lastAccessedAt == null ||
            now.difference(cachedImage.lastAccessedAt!).abs() >=
                const Duration(minutes: 5);
        _rememberBytes(
          id,
          image,
          ttl: cachedImage.ttl,
          keepAlive: cachedImage.keepAlive || keepAlive,
        );
        if (needsTouch) {
          await _touch(cachedImage, keepAlive: keepAlive);
        }
        if (_disposed) return null;
        final bytes = _readMemoryBytes(id)!;
        if (cachedImage.ttl.isAfter(now)) return bytes;
        return await _fetchWithDedup(
          id,
          keepAlive,
          fallback: bytes,
          imageUrl: getSuppliedImageUrl?.call(id),
          retainedImage: retainedImage,
          contentVersion: contentVersion,
          cancellation: cancellation,
        );
      }

      if (image != null && image.isEmpty && cachedImage.ttl.isAfter(now)) {
        final promotesKeepAlive = keepAlive && !cachedImage.keepAlive;
        if (promotesKeepAlive ||
            cachedImage.lastAccessedAt == null ||
            now.difference(cachedImage.lastAccessedAt!).abs() >=
                const Duration(minutes: 5)) {
          await _touch(cachedImage, keepAlive: keepAlive);
        }
        final suppliedUrl = getSuppliedImageUrl?.call(id);
        if (suppliedUrl == null || suppliedUrl.isEmpty) return null;
        return await _fetchWithDedup(
          id,
          keepAlive,
          imageUrl: suppliedUrl,
          retainedImage: retainedImage,
          contentVersion: contentVersion,
          cancellation: cancellation,
        );
      }
    }

    return await _fetchWithDedup(
      id,
      keepAlive,
      imageUrl: getSuppliedImageUrl?.call(id),
      retainedImage: retainedImage,
      contentVersion: contentVersion,
      cancellation: cancellation,
    );
  }

  Future<Uint8List?> _fetchWithDedup(
    String id,
    bool keepAlive, {
    Uint8List? fallback,
    String? imageUrl,
    ImageEntity? retainedImage,
    required int contentVersion,
    ImageRequestCancellation? cancellation,
  }) async {
    if (cancellation?.isCancelled == true) return null;
    final cacheKey = _cacheKey(id);
    final activeRequest = _activeRequests[cacheKey];
    if (activeRequest != null &&
        !activeRequest.isCancelled &&
        activeRequest.contentVersion == contentVersion) {
      return await _joinActiveRequest(
        id,
        cacheKey,
        activeRequest,
        keepAlive,
        cancellation,
      );
    }

    final requestState = _ActiveImageRequest(
      keepAlive,
      contentVersion: contentVersion,
      retainedImage: retainedImage,
    );
    requestState.addConsumer(cancellation, () {
      if (identical(_activeRequests[cacheKey], requestState)) {
        _activeRequests.remove(cacheKey);
      }
    });
    final request = _fetchAndCacheImage(
      id,
      requestState,
      fallback: fallback,
      imageUrl: imageUrl,
    );
    _pendingImageRequests.update(
      cacheKey,
      (count) => count + 1,
      ifAbsent: () => 1,
    );
    requestState.future = request;
    _activeRequests[cacheKey] = requestState;
    try {
      final bytes = await request;
      return _disposed || cancellation?.isCancelled == true ? null : bytes;
    } finally {
      if (identical(_activeRequests[cacheKey], requestState)) {
        _activeRequests.remove(cacheKey);
      }
      _finishImageRequest(cacheKey);
      requestState.clearConsumers();
    }
  }

  Future<Uint8List?> _fetchAndCacheImage(
    String id,
    _ActiveImageRequest requestState, {
    Uint8List? fallback,
    String? imageUrl,
  }) async {
    if (!_canContinue(requestState)) return null;
    if (imageUrl != null && imageUrl.isNotEmpty) {
      final image = await _fetchAndCacheFromUrl(id, imageUrl, requestState);
      if (!_canContinue(requestState)) return null;
      if (image != null) return image;
    }

    return await _fetchAndCacheFromEndpoint(
      id,
      requestState,
      fallback: fallback,
    );
  }

  Future<http.Response?> _download(
    String id,
    String url,
    _ActiveImageRequest requestState,
  ) async {
    final http.Response? response;
    try {
      response = await _downloadScheduler.run<http.Response?>(
        () => _canContinue(requestState)
            ? _getHttpResponse(Uri.parse(url), requestState.abort)
            : Future<http.Response?>.value(),
        cancellation: requestState.abort,
      );
    } catch (_) {
      if (_canContinue(requestState)) _invalidateSuppliedImageUrl(id, url);
      rethrow;
    }
    if (response == null || !_canContinue(requestState)) return null;
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        response.bodyBytes.isEmpty) {
      _invalidateSuppliedImageUrl(id, url);
    }
    return response;
  }

  Future<Uint8List?> _fetchAndCacheFromUrl(
    String id,
    String imageUrl,
    _ActiveImageRequest requestState,
  ) async {
    try {
      final response = await _download(id, imageUrl, requestState);
      if (response == null) return null;
      if (response.statusCode >= 200 && response.statusCode < 300) {
        if (response.bodyBytes.isEmpty) return null;
        return await _saveAndPrecacheImage(
          id,
          response.bodyBytes,
          requestState.initialKeepAlive,
          contentVersion: requestState.contentVersion,
          cancellation: requestState.abort,
        );
      }
    } catch (error, stack) {
      if (!_canContinue(requestState)) return null;
      reportFailure(FailureSite.imageDownload, error, stack);
    }
    return null;
  }

  void _invalidateSuppliedImageUrl(String id, String url) {
    try {
      invalidateSuppliedImageUrl?.call(id, url);
    } catch (error, stack) {
      reportFailure(FailureSite.imageUrls, error, stack);
    }
  }

  Future<Uint8List?> _fetchAndCacheFromEndpoint(
    String id,
    _ActiveImageRequest requestState, {
    Uint8List? fallback,
  }) async {
    try {
      if (!_canContinue(requestState)) return null;
      final imageUrl = await getImageUrl(id);
      if (!_canContinue(requestState)) return null;
      if (imageUrl == null) {
        if (fallback == null) {
          await _saveAndPrecacheImage(
            id,
            Uint8List(0),
            requestState.initialKeepAlive,
            contentVersion: requestState.contentVersion,
            retainedImage: requestState.retainedImage,
            cancellation: requestState.abort,
          );
        }
        return _disposed ? null : fallback;
      }

      final response = await _download(id, imageUrl, requestState);
      if (response == null) return null;
      if (response.statusCode >= 200 && response.statusCode < 300) {
        if (response.bodyBytes.isEmpty) {
          if (fallback == null) {
            await _saveAndPrecacheImage(
              id,
              Uint8List(0),
              requestState.initialKeepAlive,
              contentVersion: requestState.contentVersion,
              retainedImage: requestState.retainedImage,
              cancellation: requestState.abort,
            );
          }
          return _disposed ? null : fallback;
        }
        return await _saveAndPrecacheImage(
          id,
          response.bodyBytes,
          requestState.initialKeepAlive,
          contentVersion: requestState.contentVersion,
          retainedImage: requestState.retainedImage,
          cancellation: requestState.abort,
        );
      }

      if (response.statusCode == 404 && fallback == null) {
        await _saveAndPrecacheImage(
          id,
          Uint8List(0),
          requestState.initialKeepAlive,
          contentVersion: requestState.contentVersion,
          retainedImage: requestState.retainedImage,
          cancellation: requestState.abort,
        );
      }
      reportFailure(
        FailureSite.imageDownload,
        ImageDownloadException(response.statusCode),
        StackTrace.current,
      );
      return _disposed ? null : fallback;
    } catch (error, stack) {
      if (!_canContinue(requestState)) return null;
      if (error is BatchReadFailure &&
          error.status == 404 &&
          fallback == null) {
        await _saveAndPrecacheImage(
          id,
          Uint8List(0),
          requestState.initialKeepAlive,
          contentVersion: requestState.contentVersion,
          retainedImage: requestState.retainedImage,
          cancellation: requestState.abort,
        );
        return null;
      }
      reportFailure(FailureSite.imageDownload, error, stack);
      return _disposed ? null : fallback;
    }
  }

  Future<void> _promoteKeepAlive(String id) async {
    final cachedImage = await _getByCacheKey(_cacheKey(id));
    if (cachedImage != null && !cachedImage.keepAlive) {
      await _touch(cachedImage, keepAlive: true);
    }
    _bytesCache[id]?.keepAlive = true;
  }

  @override
  Future<Uint8List> overrideUrl(String id, String url, bool keepAlive) async {
    await ready;
    if (_disposed) return Uint8List(0);
    final cacheKey = _cacheKey(id);
    final replacementVersion = _issueReplacementVersion(cacheKey);
    try {
      final response = await _downloadScheduler.run<http.Response?>(
        () => _canFetchRemote
            ? _getHttpResponse(Uri.parse(url), null)
            : Future<http.Response?>.value(),
      );
      if (response == null) return Uint8List(0);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ImageDownloadException(response.statusCode);
      }
      return await _saveAndPrecacheImage(
        id,
        response.bodyBytes,
        keepAlive,
        replacementVersion: replacementVersion,
      );
    } finally {
      _finishReplacementOperation(cacheKey);
    }
  }

  @override
  Future<void> addImage(String id, Uint8List image, bool keepAlive) async {
    await ready;
    if (_disposed) return;
    final cacheKey = _cacheKey(id);
    final replacementVersion = _issueReplacementVersion(cacheKey);
    try {
      await _saveAndPrecacheImage(
        id,
        image,
        keepAlive,
        replacementVersion: replacementVersion,
      );
    } finally {
      _finishReplacementOperation(cacheKey);
    }
  }

  Future<void> _touch(ImageEntity entity, {bool? keepAlive}) async {
    final nextKeepAlive = keepAlive == true
        ? const Value<bool>(true)
        : const Value<bool>.absent();
    final nextHits = entity.hits == 0 ? 1 : entity.hits + 1;
    await (db.update(
      db.imageEntities,
    )..where((table) => table.cacheKey.equals(entity.cacheKey))).write(
      ImageEntitiesCompanion(
        hits: Value(nextHits),
        keepAlive: nextKeepAlive,
        lastAccessedAt: Value(DateTime.now()),
      ),
    );
  }

  Future<Uint8List> _saveAndPrecacheImage(
    String id,
    Uint8List bytes,
    bool keepAlive, {
    int? contentVersion,
    int? replacementVersion,
    ImageEntity? retainedImage,
    ImageRequestCancellation? cancellation,
  }) {
    final cacheKey = _cacheKey(id);
    assert((contentVersion == null) != (replacementVersion == null));
    return _enqueueWrite(cacheKey, () async {
      if (_disposed ||
          cancellation?.isCancelled == true ||
          (isSessionCurrent != null && !isSessionCurrent!())) {
        return;
      }
      if (contentVersion != null &&
          contentVersion != _contentVersion(cacheKey)) {
        return;
      }
      if (replacementVersion != null &&
          replacementVersion < (_committedReplacementVersions[cacheKey] ?? 0)) {
        return;
      }
      var effectiveKeepAlive = keepAlive;
      if (!keepAlive) {
        final cachedImage = await _getByCacheKey(cacheKey);
        if (cachedImage?.keepAlive == true) {
          if (retainedImage == null ||
              retainedImage.ttl != cachedImage!.ttl ||
              !listEquals(retainedImage.image, cachedImage.image)) {
            return;
          }
          effectiveKeepAlive = true;
        }
      }
      if (_disposed ||
          cancellation?.isCancelled == true ||
          (isSessionCurrent != null && !isSessionCurrent!())) {
        return;
      }
      await put(
        ImageEntity(
          id: id,
          type: type,
          image: bytes,
          keepAlive: effectiveKeepAlive,
          ttl: _calculateTtl(isNegative: bytes.isEmpty),
          onlySession: false,
          lastAccessedAt: DateTime.now(),
        ),
      );
      if (replacementVersion != null) {
        _committedReplacementVersions[cacheKey] = replacementVersion;
        _imageContentVersions[cacheKey] = _contentVersion(cacheKey) + 1;
      }
    }).then(
      (_) =>
          _disposed || cancellation?.isCancelled == true ? Uint8List(0) : bytes,
    );
  }

  DateTime _calculateTtl({required bool isNegative}) {
    final ttl = isNegative
        ? negativeTtlDuration
        : ttlDuration ?? const Duration(days: 7);
    return DateTime.now().add(ttl);
  }

  Future<void> _enqueuePrune() {
    final next = _pruneQueue.then<void>((_) => _pruneCacheLimits());
    _pruneQueue = next.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {
        reportFailure(FailureSite.imageCache, error, stack);
      },
    );
    return next;
  }

  Future<void> _pruneCacheLimits() async {
    final tbl = db.imageEntities;
    final query = db.selectOnly(tbl)
      ..addColumns([
        tbl.cacheKey,
        tbl.id,
        tbl.keepAlive,
        tbl.ttl,
        tbl.lastAccessedAt,
        tbl.hits,
      ])
      ..where(tbl.type.equalsValue(type));
    final rawRows = await query.get();
    if (rawRows.isEmpty) return;

    final rows = [
      for (final r in rawRows)
        (
          cacheKey: r.read(tbl.cacheKey)!,
          id: r.read(tbl.id)!,
          keepAlive: r.read(tbl.keepAlive)!,
          ttl: r.read(tbl.ttl)!,
          lastAccessedAt: r.read(tbl.lastAccessedAt),
          hits: r.read(tbl.hits)!,
        ),
    ];

    final now = DateTime.now();
    final protectedKeys = <String>{
      ..._activeWatchers.keys,
      ..._activeRequests.keys,
    };
    final removable = rows
        .where((row) => !row.keepAlive && !protectedKeys.contains(row.cacheKey))
        .toList();
    final keysToDelete = <String>{
      for (final row in removable)
        if (row.ttl.isBefore(now)) row.cacheKey,
    };

    if (maxItems != null) {
      final remaining = removable
          .where((row) => !keysToDelete.contains(row.cacheKey))
          .toList();
      final excess = remaining.length - maxItems!;
      if (excess > 0) {
        remaining.sort(_compareEvictionOrder);
        keysToDelete.addAll(remaining.take(excess).map((row) => row.cacheKey));
      }
    }

    if (keysToDelete.isEmpty) return;
    await (db.delete(
      db.imageEntities,
    )..where((table) => table.cacheKey.isIn(keysToDelete.toList()))).go();
    for (final row in rows) {
      if (keysToDelete.contains(row.cacheKey)) {
        _removeMemoryBytes(row.id);
      }
    }
  }

  int _compareEvictionOrder(
    ({
      String cacheKey,
      String id,
      bool keepAlive,
      DateTime ttl,
      DateTime? lastAccessedAt,
      int hits,
    })
    left,
    ({
      String cacheKey,
      String id,
      bool keepAlive,
      DateTime ttl,
      DateTime? lastAccessedAt,
      int hits,
    })
    right,
  ) {
    final leftAccess =
        left.lastAccessedAt ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final rightAccess =
        right.lastAccessedAt ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final accessComparison = leftAccess.compareTo(rightAccess);
    if (accessComparison != 0) return accessComparison;

    final hitComparison = left.hits.compareTo(right.hits);
    if (hitComparison != 0) return hitComparison;
    return left.cacheKey.compareTo(right.cacheKey);
  }
}

final imageDownloadSchedulerProvider = Provider<ImageDownloadScheduler>((ref) {
  watchSession(ref);
  final scheduler = ImageDownloadScheduler();
  ref.onDispose(scheduler.dispose);
  return scheduler;
});

@Riverpod(keepAlive: true)
IImageRepository groupProfileRepo(Ref ref) => _sessionImages(
  ref,
  type: ImageType.group,
  kind: BatchReadKind.groupImage,
  maxItems: 400,
  ttlDuration: const Duration(days: 7),
);

@Riverpod(keepAlive: true)
IImageRepository groupProfileSmallRepo(Ref ref) => _sessionImages(
  ref,
  type: ImageType.groupSmall,
  kind: BatchReadKind.groupImageSmall,
  maxItems: 400,
  ttlDuration: const Duration(days: 7),
);

@Riverpod(keepAlive: true)
IImageRepository userImageRepo(Ref ref) => _sessionImages(
  ref,
  type: ImageType.user,
  kind: BatchReadKind.userImage,
  maxItems: 200,
  ttlDuration: const Duration(days: 7),
);

@Riverpod(keepAlive: true)
IImageRepository pinImageRepository(Ref ref) => _sessionImages(
  ref,
  type: ImageType.pin,
  kind: BatchReadKind.pinImage,
  maxItems: 800,
  ttlDuration: const Duration(days: 14),
);

ImageRepository _sessionImages(
  Ref ref, {
  required ImageType type,
  required BatchReadKind kind,
  required int maxItems,
  required Duration ttlDuration,
}) {
  final session = watchSession(ref);
  final repository = ImageRepository(
    downloadScheduler: ref.watch(imageDownloadSchedulerProvider),
    db: ref.watch(accountDatabaseProvider),
    type: type,
    isSessionCurrent: () => isCurrentSession(ref, session),
    getImageUrl: (id) async {
      final result = await ref
          .read(batchReadCoalescerProvider)
          .readKey(BatchReadKey(kind, id));
      return result.imageUrl;
    },
    getSuppliedImageUrl: (id) =>
        ref.read(suppliedImageUrlRegistryProvider).lookup(kind, id),
    invalidateSuppliedImageUrl: (id, url) =>
        ref.read(suppliedImageUrlRegistryProvider).invalidate(kind, id, url),
    maxItems: maxItems,
    ttlDuration: ttlDuration,
  );
  ref.onDispose(repository.dispose);
  return repository;
}
