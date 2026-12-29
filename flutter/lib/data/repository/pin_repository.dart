import 'dart:async';

import 'package:buff_lisa/data/database/database.dart';
import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/data/entity/pin_like_entity.dart';
import 'package:buff_lisa/data/repository/drift_repo.dart';
import 'package:buff_lisa/util/core/cache_api.dart';
import 'package:buff_lisa/util/core/cache_impl.dart';
import 'package:buff_lisa/util/core/fast_hash.dart';
import 'package:drift/drift.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'pin_repository.g.dart';

abstract class IPinRepository implements CacheApi<PinEntity> {
  Stream<List<PinEntity>> getPinsByGroup(String groupId);
  Stream<List<PinEntity>> getPinsByUser(String userId);
  Future<void> deleteByGroupId(String groupId);
  Future<void> replacePin(String oldPinId, PinEntity newPin);
  Future<void> updateKeepAlive(
    String groupId,
    bool keepAlive,
    bool onlySession,
  );
}

abstract class IPinLikeRepository implements CacheApi<PinLikeEntity> {
  Future<void> putBatched(PinLikeEntity item);
}

class PinRepository extends CacheImpl<PinEntity> implements IPinRepository {
  final AppDatabase db;

  PinRepository(this.db, {super.maxItems, super.ttlDuration});

  PinEntitiesCompanion _toCompanion(PinEntity entity) {
    return PinEntitiesCompanion(
      pinId: Value(entity.pinId),
      latitude: Value(entity.latitude),
      longitude: Value(entity.longitude),
      creationDate: Value(entity.creationDate),
      title: Value(entity.title),
      description: Value(entity.description),
      imageBlurhash: Value(entity.imageBlurhash),
      creator: Value(entity.creator),
      groupId: Value(entity.groupId),
      isHidden: Value(entity.isHidden),
      isGone: Value(entity.isGone),
      lastSynced: Value(entity.lastSynced),
      isarId: Value(entity.isarId),
      ttl: Value(entity.ttl),
      hits: Value(entity.hits),
      keepAlive: Value(entity.keepAlive),
      onlySession: Value(entity.onlySession),
    );
  }

  PinEntity _fromDb(PinDb data) {
    return PinEntity(
      pinId: data.pinId,
      latitude: data.latitude,
      longitude: data.longitude,
      creationDate: data.creationDate,
      title: data.title,
      description: data.description,
      imageBlurhash: data.imageBlurhash,
      creator: data.creator,
      groupId: data.groupId,
      isHidden: data.isHidden,
      isGone: data.isGone,
      lastSynced: data.lastSynced,
      keepAlive: data.keepAlive,
      hits: data.hits,
      ttl: data.ttl,
      onlySession: data.onlySession,
    );
  }

  @override
  Future<void> doDelete(int isarId) async {
    await (db.delete(
      db.pinEntities,
    )..where((tbl) => tbl.isarId.equals(isarId))).go();
  }

  @override
  Future<void> doDeleteAll() async {
    await db.delete(db.pinEntities).go();
  }

  @override
  Future<void> doDeleteMultiple(List<int> isarIds) async {
    await (db.delete(
      db.pinEntities,
    )..where((tbl) => tbl.isarId.isIn(isarIds))).go();
  }

  @override
  Future<PinEntity?> doGet(int isarId) async {
    final res = await (db.select(
      db.pinEntities,
    )..where((tbl) => tbl.isarId.equals(isarId))).getSingleOrNull();
    return res == null ? null : _fromDb(res);
  }

  @override
  Future<List<PinEntity>> doGetAll() async {
    final res = await db.select(db.pinEntities).get();
    return res.map(_fromDb).toList();
  }

  @override
  Future<List<PinEntity>> doGetList(List<int> isarIds) async {
    final res = await (db.select(
      db.pinEntities,
    )..where((tbl) => tbl.isarId.isIn(isarIds))).get();
    return res.map(_fromDb).toList();
  }

  @override
  Future<int> doGetSize() async {
    final countExp = db.pinEntities.isarId.count();
    final query = db.selectOnly(db.pinEntities)..addColumns([countExp]);
    final result = await query.getSingleOrNull();
    return await result?.read(countExp) ?? 0;
  }

  @override
  Future<List<PinEntity>> doGetSortedByHits() async {
    final res = await (db.select(
      db.pinEntities,
    )..orderBy([(t) => OrderingTerm(expression: t.hits)])).get();
    return res.map(_fromDb).toList();
  }

  @override
  Future<void> doPut(PinEntity item) async {
    await db.into(db.pinEntities).insertOnConflictUpdate(_toCompanion(item));
  }

  @override
  Future<void> doPutMultiple(List<PinEntity> items) async {
    await db.batch((batch) {
      batch.insertAllOnConflictUpdate(
        db.pinEntities,
        items.map(_toCompanion).toList(),
      );
    });
  }

  @override
  Stream<PinEntity?> doWatchById(int isarId) {
    return (db.select(db.pinEntities)
          ..where((tbl) => tbl.isarId.equals(isarId)))
        .watchSingleOrNull()
        .map((res) => res == null ? null : _fromDb(res));
  }

  @override
  Stream<List<PinEntity>> getPinsByGroup(String groupId) {
    return (db.select(db.pinEntities)
          ..where((tbl) => tbl.groupId.equals(groupId)))
        .watch()
        .map((res) => res.map(_fromDb).toList());
  }

  Stream<List<PinEntity>> getPinsByGroups(List<String> groupIds) {
    if (groupIds.isEmpty) return Stream.value(const <PinEntity>[]);
    return (db.select(db.pinEntities)
          ..where((tbl) => tbl.groupId.isIn(groupIds)))
        .watch()
        .map((res) => res.map(_fromDb).toList());
  }

  @override
  Stream<List<PinEntity>> getPinsByUser(String userId) {
    return (db.select(db.pinEntities)
          ..where((tbl) => tbl.creator.equals(userId)))
        .watch()
        .map((res) => res.map(_fromDb).toList());
  }

  Future<List<PinEntity>> getUnsyncedByCreator(String creator) async {
    await ready;
    final res = await (db.select(db.pinEntities)
          ..where((tbl) => tbl.lastSynced.isNull() & tbl.creator.equals(creator)))
        .get();
    return res.map(_fromDb).toList();
  }

  Future<List<String>> getPinIdsByGroup(String groupId) async {
    await ready;
    final query = db.selectOnly(db.pinEntities)
      ..addColumns([db.pinEntities.pinId])
      ..where(db.pinEntities.groupId.equals(groupId));
    final rows = await query.get();
    return [for (final row in rows) row.read(db.pinEntities.pinId)!];
  }

  @override
  Future<void> deleteByGroupId(String groupId) async {
    await (db.delete(
      db.pinEntities,
    )..where((tbl) => tbl.groupId.equals(groupId))).go();
  }

  @override
  Future<void> replacePin(String oldPinId, PinEntity newPin) async {
    await db.transaction(() async {
      await (db.delete(
        db.pinEntities,
      )..where((tbl) => tbl.isarId.equals(fastHash(oldPinId)))).go();
      await db
          .into(db.pinEntities)
          .insertOnConflictUpdate(_toCompanion(newPin));
    });
  }

  @override
  Future<void> doDeleteExpired(DateTime? ttlTime) async {
    await (db.delete(db.pinEntities)..where((tbl) {
          final sessionExpired =
              tbl.onlySession.equals(true) & tbl.keepAlive.equals(false);
          if (ttlTime == null) return sessionExpired;
          return sessionExpired |
              (tbl.keepAlive.equals(false) &
                  tbl.ttl.isSmallerThanValue(ttlTime));
        }))
        .go();
  }

  @override
  Future<void> updateKeepAlive(
    String groupId,
    bool keepAlive,
    bool onlySession,
  ) async {
    await ready;
    await (db.update(
      db.pinEntities,
    )..where((tbl) => tbl.groupId.equals(groupId))).write(
      PinEntitiesCompanion(
        keepAlive: Value(keepAlive),
        onlySession: Value(onlySession),
      ),
    );
  }
}

class PinLikeRepository extends CacheImpl<PinLikeEntity>
    implements IPinLikeRepository {
  final AppDatabase db;
  final Duration batchWindow;
  final Map<String, PinLikeEntity> _memoryCache = {};
  final Map<String, PinLikeEntity> _pendingBatch = {};
  List<Completer<void>> _batchWaiters = [];
  Timer? _batchTimer;
  bool _disposed = false;

  PinLikeRepository(
    this.db, {
    super.maxItems,
    super.ttlDuration,
    this.batchWindow = const Duration(milliseconds: 16),
  });

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _batchTimer?.cancel();
    _batchTimer = null;
    _pendingBatch.clear();
    _memoryCache.clear();
    final waiters = _batchWaiters;
    _batchWaiters = [];
    for (final waiter in waiters) {
      if (!waiter.isCompleted) waiter.complete();
    }
  }

  void _remember(PinLikeEntity item) {
    _memoryCache.remove(item.id);
    _memoryCache[item.id] = item;
    final limit = maxItems;
    if (limit != null) {
      while (_memoryCache.length > limit) {
        _memoryCache.remove(_memoryCache.keys.first);
      }
    }
  }

  bool _isExpired(PinLikeEntity item) {
    if (item.keepAlive || ttlDuration == null) return false;
    return item.ttl.isBefore(DateTime.now().subtract(ttlDuration!));
  }

  @override
  Future<PinLikeEntity?> get(String id) async {
    final pending = _pendingBatch[id];
    if (pending != null) return pending;
    final cached = _memoryCache[id];
    if (cached != null) {
      if (!_isExpired(cached)) {
        _remember(cached);
        return cached;
      }
      _memoryCache.remove(id);
    }
    final stored = await super.get(id);
    if (stored != null && !_disposed) {
      _remember(stored);
    }
    return stored;
  }

  @override
  Future<void> put(PinLikeEntity item) async {
    _pendingBatch.remove(item.id);
    _remember(item);
    await super.put(item);
  }

  @override
  Future<void> putMultiple(Iterable<PinLikeEntity> items) async {
    final list = items.toList();
    for (final item in list) {
      _pendingBatch.remove(item.id);
      _remember(item);
    }
    await super.putMultiple(list);
  }

  @override
  Future<void> putBatched(PinLikeEntity item) {
    if (_disposed) return Future.value();
    _pendingBatch[item.id] = item;
    _remember(item);
    final completer = Completer<void>();
    _batchWaiters.add(completer);
    _batchTimer ??= Timer(batchWindow, () => unawaited(_flushBatch()));
    return completer.future;
  }

  Future<void> _flushBatch() async {
    _batchTimer = null;
    final items = _pendingBatch.values.toList(growable: false);
    final waiters = _batchWaiters;
    _pendingBatch.clear();
    _batchWaiters = [];
    if (_disposed || items.isEmpty) {
      for (final waiter in waiters) {
        if (!waiter.isCompleted) waiter.complete();
      }
      return;
    }
    try {
      await super.putMultiple(items);
      for (final waiter in waiters) {
        if (!waiter.isCompleted) waiter.complete();
      }
    } catch (error, stackTrace) {
      for (final waiter in waiters) {
        if (!waiter.isCompleted) waiter.completeError(error, stackTrace);
      }
    }
  }

  @override
  Future<void> delete(String id) async {
    _pendingBatch.remove(id);
    _memoryCache.remove(id);
    await super.delete(id);
  }

  @override
  Future<void> deleteMultiple(List<String> ids) async {
    for (final id in ids) {
      _pendingBatch.remove(id);
      _memoryCache.remove(id);
    }
    await super.deleteMultiple(ids);
  }

  @override
  Future<void> deleteAll() async {
    _batchTimer?.cancel();
    _batchTimer = null;
    _pendingBatch.clear();
    _memoryCache.clear();
    final waiters = _batchWaiters;
    _batchWaiters = [];
    for (final waiter in waiters) {
      if (!waiter.isCompleted) waiter.complete();
    }
    await super.deleteAll();
  }

  PinLikeEntitiesCompanion _toCompanion(PinLikeEntity entity) {
    return PinLikeEntitiesCompanion(
      id: Value(entity.id),
      likeCount: Value(entity.likeCount),
      hasLike: Value(entity.hasLike),
      isarId: Value(entity.isarId),
      ttl: Value(entity.ttl),
      hits: Value(entity.hits),
      keepAlive: Value(entity.keepAlive),
      onlySession: Value(entity.onlySession),
    );
  }

  PinLikeEntity _fromDb(PinLikeDb data) {
    return PinLikeEntity(
      id: data.id,
      likeCount: data.likeCount,
      hasLike: data.hasLike,
      hits: data.hits,
      ttl: data.ttl,
      onlySession: data.onlySession,
    );
  }

  @override
  Future<void> doDelete(int isarId) async {
    await (db.delete(
      db.pinLikeEntities,
    )..where((tbl) => tbl.isarId.equals(isarId))).go();
  }

  @override
  Future<void> doDeleteAll() async {
    await db.delete(db.pinLikeEntities).go();
  }

  @override
  Future<void> doDeleteMultiple(List<int> isarIds) async {
    await (db.delete(
      db.pinLikeEntities,
    )..where((tbl) => tbl.isarId.isIn(isarIds))).go();
  }

  @override
  Future<void> doDeleteExpired(DateTime? ttlTime) async {
    await (db.delete(db.pinLikeEntities)..where((tbl) {
          final sessionExpired =
              tbl.onlySession.equals(true) & tbl.keepAlive.equals(false);
          if (ttlTime == null) return sessionExpired;
          return sessionExpired |
              (tbl.keepAlive.equals(false) &
                  tbl.ttl.isSmallerThanValue(ttlTime));
        }))
        .go();
  }

  @override
  Future<PinLikeEntity?> doGet(int isarId) async {
    final res = await (db.select(
      db.pinLikeEntities,
    )..where((tbl) => tbl.isarId.equals(isarId))).getSingleOrNull();
    return res == null ? null : _fromDb(res);
  }

  @override
  Future<List<PinLikeEntity>> doGetAll() async {
    final res = await db.select(db.pinLikeEntities).get();
    return res.map(_fromDb).toList();
  }

  @override
  Future<List<PinLikeEntity>> doGetList(List<int> isarIds) async {
    final res = await (db.select(
      db.pinLikeEntities,
    )..where((tbl) => tbl.isarId.isIn(isarIds))).get();
    return res.map(_fromDb).toList();
  }

  @override
  Future<int> doGetSize() async {
    final countExp = db.pinLikeEntities.isarId.count();
    final query = db.selectOnly(db.pinLikeEntities)..addColumns([countExp]);
    final result = await query.getSingleOrNull();
    return await result?.read(countExp) ?? 0;
  }

  @override
  Future<List<PinLikeEntity>> doGetSortedByHits() async {
    final res = await (db.select(
      db.pinLikeEntities,
    )..orderBy([(t) => OrderingTerm(expression: t.hits)])).get();
    return res.map(_fromDb).toList();
  }

  @override
  Future<void> doPut(PinLikeEntity item) async {
    await db
        .into(db.pinLikeEntities)
        .insertOnConflictUpdate(_toCompanion(item));
  }

  @override
  Future<void> doPutMultiple(List<PinLikeEntity> items) async {
    if (_disposed || items.isEmpty) return;
    await db.batch((batch) {
      batch.insertAllOnConflictUpdate(
        db.pinLikeEntities,
        items.map(_toCompanion).toList(),
      );
    });
  }

  @override
  Stream<PinLikeEntity?> doWatchById(int isarId) {
    return (db.select(db.pinLikeEntities)
          ..where((tbl) => tbl.isarId.equals(isarId)))
        .watchSingleOrNull()
        .map((res) => res == null ? null : _fromDb(res));
  }
}

@Riverpod(keepAlive: true)
IPinRepository pinRepository(Ref ref) {
  final db = ref.watch(accountDatabaseProvider);
  return PinRepository(db);
}

@Riverpod(keepAlive: true)
IPinLikeRepository pinLikeRepository(Ref ref) {
  final db = ref.watch(accountDatabaseProvider);
  final repository = PinLikeRepository(
    db,
    maxItems: 50,
    ttlDuration: const Duration(hours: 1),
  );
  ref.onDispose(repository.dispose);
  return repository;
}
