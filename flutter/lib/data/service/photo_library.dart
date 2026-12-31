import 'dart:async';
import 'dart:convert';

import 'package:buff_lisa/core/async/settled.dart';
import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:buff_lisa/data/config/openapi_config.dart';
import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/data/repository/global_data_repository.dart';
import 'package:buff_lisa/data/repository/pin_photo_history_repository.dart';
import 'package:buff_lisa/data/repository/pin_repository.dart';
import 'package:buff_lisa/data/service/batch_read_coalescer.dart';
import 'package:buff_lisa/data/service/shared_preferences_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:openapi/api.dart';
import 'package:shared_preferences/shared_preferences.dart';

class PhotoScope {
  const PhotoScope({this.userId, this.groupId});
  final String? userId;
  final String? groupId;
  bool contains(PinEntity pin, PinPhotoDto photo) =>
      (groupId == null || pin.groupId == groupId) &&
      (userId == null || photo.contributorId == userId);
  @override
  bool operator ==(Object other) =>
      other is PhotoScope && userId == other.userId && groupId == other.groupId;
  @override
  int get hashCode => Object.hash(userId, groupId);
}

class GalleryPhotoRecord {
  const GalleryPhotoRecord(this.pin, this.photo);
  final PinEntity pin;
  final PinPhotoDto photo;
}

class GalleryPhotoPage {
  const GalleryPhotoPage({required this.items, this.nextCursor, this.pinCount});
  final List<GalleryPhotoRecord> items;
  final String? nextCursor;

  final int? pinCount;
}

class PhotoGallerySnapshot {
  const PhotoGallerySnapshot(
    this.photos, {
    this.error,
    this.refreshing = false,
    this.loaded = false,
    this.hasMore = false,
    this.pinCount,
  });
  final List<PinPhotoDto> photos;
  final Object? error;
  final bool refreshing;

  final bool loaded;
  final bool hasMore;

  final int? pinCount;
}

class _GalleryWalk {
  final Set<String> ids = {};
  final Set<String> cursors = {};

  String? cursor;

  DateTime? boundary;
  DateTime? newest;
  int? pinCount;

  bool stale = false;
  bool get complete => cursor == null;
}

class PhotoLibrary {
  PhotoLibrary({
    required this.histories,
    required this.pins,
    required this.fetchPage,
    required this.fetchHistory,
    required this.resolvePhotos,
    required this.publish,
    required this.publishRenewed,
    this.publishObjectUrls,
    this.revokePinUrls,
    this._sharedPreferences,
    this._userId,
    DateTime Function()? clock,
    this.galleryRetryDelays = defaultGalleryRetryDelays,
  }) : _now = clock ?? DateTime.now {
    _hydrateVerifiedHistories();
  }

  static const int _maxVerifiedHistories = 2000;
  static const List<Duration> defaultGalleryRetryDelays = [
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 30),
    Duration(seconds: 60),
  ];
  final List<Duration> galleryRetryDelays;
  final IPinPhotoHistoryRepository histories;
  final IPinRepository pins;
  final Future<GalleryPhotoPage> Function(PhotoScope, String?) fetchPage;
  final Future<List<PinPhotoDto>> Function(String) fetchHistory;
  final Future<Map<String, PinPhotoDto?>> Function(List<String>) resolvePhotos;
  final void Function(String, List<PinPhotoDto>) publish;
  final void Function(String, List<PinPhotoDto>) publishRenewed;
  final void Function(String, List<PinPhotoDto>)? publishObjectUrls;
  final void Function(Iterable<String>)? revokePinUrls;
  final SharedPreferences? _sharedPreferences;
  final String? _userId;
  final DateTime Function() _now;
  final _changes = StreamController<void>.broadcast(sync: true);
  final Map<String, PinPhotoDto> _photos = {};
  final Map<String, PinEntity> _pins = {};
  final Map<PhotoScope, _GalleryWalk> _galleries = {};
  final Map<PhotoScope, DateTime> _galleryLoadedAt = {};
  final Map<String, DateTime> _historyLoadedAt = {};
  final Set<String> _verifiedHistories = {};
  Timer? _verifiedPersistTimer;
  bool _verifiedDirty = false;
  static const Duration _galleryHistoryFreshness = Duration(minutes: 2);
  static const Duration _hydratedUrlFreshness = Duration(minutes: 5);
  final Map<PhotoScope, Object> _errors = {};
  final Set<PhotoScope> _scopes = {};
  final Set<PhotoScope> _failedScopes = {};
  final Map<PhotoScope, int> _galleryWatchers = {};
  final Map<PhotoScope, Timer> _galleryRetryTimers = {};
  final Map<PhotoScope, int> _galleryRetryAttempts = {};
  final Set<String> _activeHistories = {};
  final Map<String, int> _historyWatchers = {};
  final Map<PhotoScope, Future<void>> _galleryRequests = {};
  final Map<PhotoScope, Future<bool>> _moreRequests = {};
  final Set<PhotoScope> _failedMore = {};
  final Map<String, Future<List<PinPhotoDto>>> _historyRequests = {};
  final Map<String, ({Completer<PinPhotoDto?> completer, int started})>
  _urlRequests = {};
  final Map<String, StreamController<void>> _pinEvents = {};
  final Map<PhotoScope, StreamController<void>> _scopeEvents = {};
  final Map<String, int> _mutations = {};
  final Map<String, int> _deletedPins = {};
  final Map<String, int> _removedGroups = {};
  final Map<String, int> _restoredGroups = {};
  final Map<String, Object> _historyErrors = {};
  final Map<String, int> _metadataUpdates = {};
  final Set<String> _urlsInFlight = {};
  int _revision = 0;
  int _historyIndexRevision = -1;
  final Map<String, List<PinPhotoDto>> _historyIndex = {};
  bool _closed = false;
  bool _hydrated = false;
  Future<void>? _hydration;
  Future<void> _writes = Future.value();
  bool _urlScheduled = false;
  bool get isHydrated => _hydrated;
  Stream<void> get changes => _changes.stream;

  String? get _verifiedStorageKey {
    final userId = _userId;
    if (_sharedPreferences == null || userId == null || userId.isEmpty) {
      return null;
    }
    return '${GlobalDataRepository.photoHistoryVerifiedPrefix}$userId';
  }

  void _hydrateVerifiedHistories() {
    final key = _verifiedStorageKey;
    final prefs = _sharedPreferences;
    if (key == null || prefs == null) return;
    try {
      final list = prefs.getStringList(key);
      if (list != null && list.isNotEmpty) {
        _verifiedHistories.addAll(list);
      }
    } catch (error, stack) {
      reportFailure(FailureSite.photoCache, error, stack);
    }
  }

  void _markHistoriesVerified(Iterable<String> pinIds) {
    var changed = false;
    for (final id in pinIds) {
      if (_verifiedHistories.remove(id)) {
        _verifiedHistories.add(id);
      } else {
        _verifiedHistories.add(id);
        changed = true;
      }
    }
    while (_verifiedHistories.length > _maxVerifiedHistories) {
      _verifiedHistories.remove(_verifiedHistories.first);
      changed = true;
    }
    if (changed) _scheduleVerifiedPersist();
  }

  void _unverifyHistories(Iterable<String> pinIds) {
    var changed = false;
    for (final id in pinIds) {
      _historyLoadedAt.remove(id);
      if (_verifiedHistories.remove(id)) {
        changed = true;
      }
    }
    if (changed) _scheduleVerifiedPersist();
  }

  void _scheduleVerifiedPersist() {
    if (_closed || _verifiedStorageKey == null) return;
    _verifiedDirty = true;
    _verifiedPersistTimer ??= Timer(
      const Duration(milliseconds: 250),
      _flushVerifiedPersist,
    );
  }

  void _flushVerifiedPersist() {
    _verifiedPersistTimer = null;
    if (!_verifiedDirty) return;
    _verifiedDirty = false;
    final key = _verifiedStorageKey;
    final prefs = _sharedPreferences;
    if (key == null || prefs == null) return;
    unawaited(
      prefs.setStringList(key, _verifiedHistories.toList(growable: false)).then<
        void
      >(
        (_) {},
        onError: (Object error, StackTrace stack) {
          reportFailure(FailureSite.photoCache, error, stack);
        },
      ),
    );
  }
  Stream<void> _changesForPin(String pinId) => _pinEvents
      .putIfAbsent(pinId, () => StreamController<void>.broadcast(sync: true))
      .stream;
  Stream<void> _changesForScope(PhotoScope scope) => _scopeEvents
      .putIfAbsent(scope, () => StreamController<void>.broadcast(sync: true))
      .stream;

  void _retainGallery(PhotoScope scope) {
    _galleryWatchers.update(scope, (count) => count + 1, ifAbsent: () => 1);
    _scopes.add(scope);
  }

  void _releaseGallery(PhotoScope scope) {
    final count = _galleryWatchers[scope] ?? 0;
    if (count > 1) {
      _galleryWatchers[scope] = count - 1;
      return;
    }
    _galleryWatchers.remove(scope);
    _scopes.remove(scope);
    _galleryRetryTimers.remove(scope)?.cancel();
    _galleryRetryAttempts.remove(scope);
    _failedMore.remove(scope);
    final events = _scopeEvents.remove(scope);
    if (events != null) unawaited(events.close());
  }

  void _retainHistory(String pinId) {
    _historyWatchers.update(pinId, (count) => count + 1, ifAbsent: () => 1);
    _activeHistories.add(pinId);
  }

  void _releaseHistory(String pinId) {
    final count = _historyWatchers[pinId] ?? 0;
    if (count > 1) {
      _historyWatchers[pinId] = count - 1;
      return;
    }
    _historyWatchers.remove(pinId);
    _activeHistories.remove(pinId);
    final events = _pinEvents.remove(pinId);
    if (events != null) unawaited(events.close());
  }

  Set<PhotoScope> _scopesMatching(Iterable<PinPhotoDto> photos) {
    final matching = <PhotoScope>{};
    for (final photo in photos) {
      final pin = _pins[photo.pinId];
      if (pin == null) continue;
      for (final scope in _scopes) {
        if (scope.contains(pin, photo)) matching.add(scope);
      }
    }
    return matching;
  }

  void _notify({
    Iterable<String> pinIds = const [],
    Iterable<PhotoScope> scopes = const [],
    bool allGalleries = false,
  }) {
    if (_closed) return;
    final changedPins = pinIds.toSet();
    if (changedPins.isNotEmpty || allGalleries) _changes.add(null);
    for (final pinId in changedPins) {
      _pinEvents[pinId]?.add(null);
    }
    final changedScopes = allGalleries ? _scopes : scopes.toSet();
    for (final scope in changedScopes) {
      _scopeEvents[scope]?.add(null);
    }
  }

  Future<void> _persist(Map<String, List<PinPhotoDto>> data) {
    final write = _writes.then((_) async {
      if (!_closed) {
        await histories.putMultiple({
          for (final id in data.keys) id: history(id),
        });
      }
    });
    _writes = settled(write);
    return write;
  }

  Future<void> hydrate() => _hydration ??= _hydrate();
  Future<void> _hydrate() async {
    final started = _revision;
    final savedPins = await pins.getAll();
    if (_closed) return;
    final saved = await histories.getMultiple(savedPins.map((p) => p.pinId));
    if (_closed) return;
    for (final pin in savedPins) {
      if ((_deletedPins[pin.pinId] ?? 0) <= started &&
          !_removedGroups.containsKey(pin.groupId)) {
        _pins.putIfAbsent(pin.pinId, () => pin);
      }
    }
    final changedPins = <String>{};
    for (final item in saved.entries) {
      for (final photo in item.value.photos) {
        if ((_deletedPins[photo.pinId] ?? 0) <= started &&
            _pins.containsKey(photo.pinId) &&
            (_mutations[photo.id] ?? 0) <= started) {
          _photos.putIfAbsent(photo.id, () => photo);
          changedPins.add(photo.pinId);
        }
      }
    }
    _historyIndexRevision = -1;
    final now = _now().toUtc();
    for (final item in saved.entries) {
      final photos = history(item.key);
      if (now.difference(item.value.fetchedAt.toUtc()) <
              _hydratedUrlFreshness ||
          _hasUnexpiredPresignedUrl(photos, now)) {
        publish(item.key, photos);
      } else {
        publishObjectUrls?.call(item.key, photos);
      }
    }
    _hydrated = true;
    _notify(
      pinIds: changedPins,
      scopes: _scopesMatching([for (final id in changedPins) ...history(id)]),
    );
  }

  static bool _hasUnexpiredPresignedUrl(
    List<PinPhotoDto> photos,
    DateTime now,
  ) {
    for (final photo in photos) {
      for (final url in [photo.image, photo.imageThumbnail]) {
        if (url != null &&
            presignedUrlExpiresAt(url) != null &&
            !isPresignedUrlExpired(url, now: now)) {
          return true;
        }
      }
    }
    return false;
  }

  PinEntity? parent(String pinId) => _pins[pinId];
  List<PinPhotoDto> history(String pinId) {
    if (_historyIndexRevision != _revision) {
      _historyIndex.clear();
      for (final photo in _photos.values) {
        (_historyIndex[photo.pinId] ??= []).add(photo);
      }
      _historyIndexRevision = _revision;
    }
    return List<PinPhotoDto>.of(_historyIndex[pinId] ?? const [])
      ..sort((a, b) => a.observedAt.compareTo(b.observedAt));
  }

  PhotoGallerySnapshot gallery(PhotoScope scope) {
    final walk = _galleries[scope];
    final boundary = walk?.boundary;
    final photos =
        _photos.values.where((p) {
          final pin = _pins[p.pinId];
          return pin != null &&
              scope.contains(pin, p) &&
              (boundary == null ||
                  pin.lastSynced == null ||
                  !p.observedAt.isBefore(boundary));
        }).toList()..sort((a, b) {
          final date = b.observedAt.compareTo(a.observedAt);
          return date == 0 ? b.id.compareTo(a.id) : date;
        });
    final int? pinCount;
    if (walk != null && !walk.complete) {
      pinCount = walk.pinCount;
    } else if (walk == null && photos.isEmpty) {
      pinCount = null;
    } else {
      pinCount = {for (final photo in photos) photo.pinId}.length;
    }
    return PhotoGallerySnapshot(
      List.unmodifiable(photos),
      error: _errors[scope],
      refreshing: _galleryRequests.containsKey(scope),
      loaded: walk != null,
      hasMore: walk != null && !walk.complete,
      pinCount: pinCount,
    );
  }

  List<PinEntity> entriesForPhotos(Iterable<PinPhotoDto> photos) => [
    for (final photo in photos)
      if (_pins[photo.pinId] case final pin?)
        photo.isOriginal ? pin : pin.withPhotoUpdate(photo),
  ];

  List<PinEntity> entries(PhotoScope scope) =>
      entriesForPhotos(gallery(scope).photos);

  static const Duration _galleryWatchFreshness = Duration(seconds: 60);

  bool _isGalleryFresh(PhotoScope scope) {
    if (!_galleries.containsKey(scope) || _errors.containsKey(scope)) {
      return false;
    }
    final loadedAt = _galleryLoadedAt[scope];
    if (loadedAt == null) return false;
    return DateTime.now().difference(loadedAt) < _galleryWatchFreshness;
  }

  Stream<PhotoGallerySnapshot> watchGallery(PhotoScope scope) {
    late StreamController<PhotoGallerySnapshot> stream;
    StreamSubscription<void>? sub;
    stream = StreamController(
      onListen: () {
        _retainGallery(scope);
        sub = _changesForScope(scope).listen((_) {
          if (!stream.isClosed) stream.add(gallery(scope));
        });
        stream.add(gallery(scope));
        if (!_isGalleryFresh(scope)) {
          unawaited(refreshGallery(scope));
        }
      },
      onCancel: () async {
        await sub?.cancel();
        _releaseGallery(scope);
      },
    );
    return stream.stream;
  }

  Future<void> refreshGallery(PhotoScope scope) => _startGalleryRefresh(scope);

  Future<bool> loadMoreGallery(PhotoScope scope) =>
      _moreRequests[scope] ??= _loadMoreGallery(scope).whenComplete(() {
        _moreRequests.remove(scope);
      });

  Future<void> loadEntireGallery(PhotoScope scope) async {
    if (!_galleries.containsKey(scope)) await refreshGallery(scope);
    while (await loadMoreGallery(scope)) {}
  }

  Future<void> refreshStaleGallery(PhotoScope scope) async {
    if (_closed || _isGalleryFresh(scope)) return;
    await refreshGallery(scope);
  }

  Future<void> _startGalleryRefresh(
    PhotoScope scope, {
    bool clearError = true,
  }) => _galleryRequests[scope] ??=
      _refreshGallery(scope, clearError: clearError).whenComplete(() {
        _galleryRequests.remove(scope);
        _notify(scopes: [scope]);
      });

  static bool _isTransientGalleryFailure(Object error) =>
      error is http.ClientException ||
      error is TimeoutException ||
      (error is ApiException &&
          (error.innerException != null ||
              error.code == 408 ||
              error.code == 429 ||
              (error.code >= 500 && error.code <= 599)));

  void _scheduleGalleryRetry(PhotoScope scope) {
    if (_closed || !_scopes.contains(scope) || galleryRetryDelays.isEmpty) {
      return;
    }
    final attempt = _galleryRetryAttempts[scope] ?? 0;
    _galleryRetryAttempts[scope] = attempt + 1;
    final delay =
        galleryRetryDelays[attempt.clamp(0, galleryRetryDelays.length - 1)];
    _galleryRetryTimers.remove(scope)?.cancel();
    _galleryRetryTimers[scope] = Timer(delay, () {
      _galleryRetryTimers.remove(scope);
      if (_closed || !_scopes.contains(scope)) return;
      unawaited(_startGalleryRefresh(scope, clearError: false));
    });
  }

  void _clearGalleryRetry(PhotoScope scope) {
    _galleryRetryTimers.remove(scope)?.cancel();
    _galleryRetryAttempts.remove(scope);
  }

  Future<GalleryPhotoPage> _fetchGalleryPage(
    PhotoScope scope,
    String? cursor,
  ) async {
    try {
      return await fetchPage(scope, cursor);
    } catch (error) {
      if (!_isTransientGalleryFailure(error) || _closed) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (_closed) rethrow;
      return await fetchPage(scope, cursor);
    }
  }

  Future<void> _refreshGallery(
    PhotoScope scope, {
    bool clearError = true,
  }) async {
    final started = _revision;
    if (clearError && _errors.remove(scope) != null) {
      _galleries.remove(scope);
      _notify(scopes: [scope]);
    }
    try {
      await hydrate();
    } catch (error, stack) {
      reportFailure(FailureSite.photoCache, error, stack);
    }
    await _moreRequests[scope];
    if (_closed) return;
    try {
      await _loadGalleryPage(scope, null, started);
      if (_closed) return;
      _galleryLoadedAt[scope] = DateTime.now();
      _failedScopes.remove(scope);
      _galleryRetryTimers.remove(scope)?.cancel();
      if (_failedMore.remove(scope)) {
        unawaited(loadMoreGallery(scope));
      } else {
        _clearGalleryRetry(scope);
      }
    } catch (error) {
      await _handleGalleryFailure(scope, error);
    }
  }

  Future<bool> _loadMoreGallery(PhotoScope scope) async {
    await _galleryRequests[scope];
    final walk = _galleries[scope];
    if (_closed ||
        walk == null ||
        walk.complete ||
        _errors.containsKey(scope) ||
        _failedMore.contains(scope)) {
      return false;
    }
    try {
      await _loadGalleryPage(scope, walk, _revision);
      if (_closed) return false;
      _clearGalleryRetry(scope);
      return true;
    } catch (error) {
      if (_isTransientGalleryFailure(error) && _scopes.contains(scope)) {
        _failedMore.add(scope);
      }
      await _handleGalleryFailure(scope, error);
      return false;
    }
  }

  Future<void> _loadGalleryPage(
    PhotoScope scope,
    _GalleryWalk? previous,
    int started,
  ) async {
    final page = await _fetchGalleryPage(scope, previous?.cursor);
    if (_closed) return;
    final affected = <String>{};
    final changedPhotos = <PinPhotoDto>[];
    final pageIds = <String>{};
    for (final record in page.items) {
      pageIds.add(record.photo.id);
      if ((_deletedPins[record.pin.pinId] ?? 0) > started ||
          (_removedGroups[record.pin.groupId] ?? 0) > started ||
          (_mutations[record.photo.id] ?? 0) > started) {
        continue;
      }
      final known = _photos[record.photo.id];
      if (known != null) changedPhotos.add(known);
      final version = ++_revision;
      _pins[record.pin.pinId] = record.pin;
      _photos[record.photo.id] = record.photo;
      _mutations[record.photo.id] = version;
      _metadataUpdates[record.pin.pinId] = version;
      _historyErrors.remove(record.pin.pinId);
      affected.add(record.pin.pinId);
    }

    final next = page.nextCursor?.isNotEmpty == true ? page.nextCursor : null;
    final dates = page.items.map((record) => record.photo.observedAt);
    final pageEnd = next == null || dates.isEmpty
        ? null
        : dates.reduce((a, b) => a.isBefore(b) ? a : b);
    final pageStart = previous?.boundary;
    final removed = _photos.values.where((photo) {
      final pin = _pins[photo.pinId];
      if (pin == null ||
          pin.lastSynced == null ||
          !scope.contains(pin, photo) ||
          pageIds.contains(photo.id) ||
          (_mutations[photo.id] ?? 0) > started) {
        return false;
      }
      if (previous != null &&
          (previous.ids.contains(photo.id) ||
              (pageStart != null && photo.observedAt.isAfter(pageStart)))) {
        return false;
      }
      return next == null ||
          (pageEnd != null && photo.observedAt.isAfter(pageEnd));
    }).toList();
    changedPhotos.addAll(removed);

    final current = _galleries[scope];
    final _GalleryWalk walk;
    if (previous != null) {
      walk = previous;
    } else if (next != null &&
        current != null &&
        !current.stale &&
        pageIds.any(current.ids.contains)) {
      walk = current;
    } else {
      walk = _GalleryWalk();
    }
    if (previous != null || !identical(walk, current)) {
      if (next != null && !walk.cursors.add(next)) {
        throw StateError('Repeated gallery cursor');
      }
      walk
        ..cursor = next
        ..boundary = next == null ? null : pageEnd ?? walk.boundary;
    }
    if (previous == null) {
      walk
        ..pinCount = page.pinCount
        ..newest = dates.isEmpty
            ? null
            : dates.reduce((a, b) => a.isAfter(b) ? a : b);
    }
    walk.ids.addAll(pageIds);
    _galleries[scope] = walk;
    _errors.remove(scope);

    if (removed.isNotEmpty) {
      final version = ++_revision;
      for (final photo in removed) {
        _photos.remove(photo.id);
        walk.ids.remove(photo.id);
        _mutations[photo.id] = version;
        _metadataUpdates[photo.pinId] = version;
        affected.add(photo.pinId);
      }
    }
    for (final id in affected) {
      publish(id, history(id));
    }
    if (scope.groupId != null && walk.complete) {
      final coveredPinIds = <String>{
        for (final photoId in walk.ids)
          if (_photos[photoId] case final photo?) photo.pinId,
      };
      if (coveredPinIds.isNotEmpty) {
        _markHistoriesVerified(coveredPinIds);
      }
    }
    _notify(
      pinIds: affected,
      scopes: _scopesMatching([
        ...changedPhotos,
        for (final id in affected) ...history(id),
      ])..add(scope),
    );
    await _saveGalleryPins(affected);
  }

  Future<void> _handleGalleryFailure(PhotoScope scope, Object error) async {
    if (_closed) return;
    final transient = _isTransientGalleryFailure(error);
    if (!transient || !_galleries.containsKey(scope)) {
      _errors[scope] = error;
    }
    final changedPins = <String>{};
    if (error is ApiException && (error.code == 403 || error.code == 404)) {
      _clearGalleryRetry(scope);
      _failedScopes.remove(scope);
      _galleryLoadedAt.remove(scope);
      final affected = _photos.values
          .where((photo) {
            final pin = _pins[photo.pinId];
            return pin != null && scope.contains(pin, photo);
          })
          .map((photo) => photo.pinId)
          .toSet();
      changedPins.addAll(affected);
      if (scope.groupId case final String groupId) {
        await removeGroup(groupId);
      } else {
        await removePins(affected);
      }
      _galleries[scope] = _GalleryWalk();
    } else {
      _failedScopes.add(scope);
      if (transient) _scheduleGalleryRetry(scope);
    }
    _notify(
      pinIds: changedPins,
      scopes: [
        scope,
        ..._scopesMatching([for (final id in changedPins) ...history(id)]),
      ],
      allGalleries: changedPins.isNotEmpty,
    );
  }

  Future<void> _saveGalleryPins(Set<String> ids) async {
    if (_closed || ids.isEmpty) return;
    try {
      await pins.putMultiple([
        for (final id in ids)
          if (_pins[id] case final PinEntity pin) pin,
      ]);
      if (_closed) return;
      await _persist({for (final id in ids) id: history(id)});
    } catch (error, stack) {
      reportFailure(FailureSite.photoCache, error, stack);
    }
  }

  Future<List<PinPhotoDto>> refreshHistory(String pinId) =>
      _historyRequests[pinId] ??= _refreshHistory(pinId).whenComplete(() {
        _historyRequests.remove(pinId);
      });
  Future<List<PinPhotoDto>> _refreshHistory(String pinId) async {
    final localPin = _pins[pinId];
    if (localPin != null && localPin.lastSynced == null) {
      return history(pinId);
    }
    final started = _revision;
    try {
      final photos = await fetchHistory(pinId);
      if (_closed || (_deletedPins[pinId] ?? 0) > started) return [];
      _historyErrors.remove(pinId);
      final previous = history(pinId);
      final accepted = {
        for (final p in previous)
          if ((_mutations[p.id] ?? 0) > started) p.id: p,
      };
      _photos.removeWhere((_, p) => p.pinId == pinId);
      final version = ++_revision;
      for (final p in photos) {
        if ((_mutations[p.id] ?? 0) <= started) {
          _photos[p.id] = p;
          _mutations[p.id] = version;
        }
      }
      _photos.addAll(accepted);
      final result = history(pinId);
      _metadataUpdates[pinId] = version;
      _historyLoadedAt[pinId] = _now();
      _markHistoriesVerified([pinId]);
      publish(pinId, result);
      _notify(
        pinIds: [pinId],
        scopes: _scopesMatching([...previous, ...photos]),
      );
      await _persist({pinId: result});
      return result;
    } catch (error) {
      if (_closed || (_deletedPins[pinId] ?? 0) > started) return [];
      if ((_metadataUpdates[pinId] ?? 0) > started) return history(pinId);
      if (!_closed) {
        _historyErrors[pinId] = error;
        final knownPin = _pins[pinId];
        if (error is ApiException &&
            (error.code == 403 || error.code == 404) &&
            (knownPin == null || knownPin.lastSynced != null)) {
          await removePins([pinId]);
        }
        _notify(pinIds: [pinId]);
      }
      rethrow;
    }
  }

  Stream<List<PinPhotoDto>> watchHistory(String pinId) {
    late StreamController<List<PinPhotoDto>> stream;
    StreamSubscription<void>? sub;
    stream = StreamController(
      onListen: () {
        _retainHistory(pinId);
        sub = _changesForPin(pinId).listen((_) {
          final error = _historyErrors[pinId];
          if (error != null) {
            stream.addError(error);
          } else {
            stream.add(history(pinId));
          }
        });
        unawaited(() async {
          await hydrate();
          if (_closed) return;
          final cached = history(pinId);
          if (cached.isNotEmpty) stream.add(cached);
          final pin = _pins[pinId];
          if (pin != null && pin.lastSynced == null) return;
          final loadedAt = pin == null
              ? null
              : _galleryLoadedAt[PhotoScope(groupId: pin.groupId)];
          final freshFromGallery =
              loadedAt != null &&
              cached.isNotEmpty &&
              (_galleries[PhotoScope(groupId: pin!.groupId)]?.complete ??
                  false) &&
              _historyErrors[pinId] == null &&
              _now().difference(loadedAt) < _galleryHistoryFreshness;
          final historyLoadedAt = _historyLoadedAt[pinId];
          final freshFromHistory =
              historyLoadedAt != null &&
              _historyErrors[pinId] == null &&
              _now().difference(historyLoadedAt) < _galleryHistoryFreshness;
          final verifiedFromCache =
              cached.isNotEmpty &&
              _verifiedHistories.contains(pinId) &&
              _historyErrors[pinId] == null;
          if (freshFromGallery || freshFromHistory || verifiedFromCache) return;
          try {
            await refreshHistory(pinId);
          } catch (e, s) {
            if (!_closed) stream.addError(e, s);
          }
        }());
      },
      onCancel: () async {
        await sub?.cancel();
        _releaseHistory(pinId);
      },
    );
    return stream.stream;
  }

  Future<void> ingestOriginals(
    Iterable<PinWithOptionalImageDto> originals,
  ) async {
    await hydrate();
    if (_closed) return;
    final affected = <String>{};
    final previousPhotos = <PinPhotoDto>[];
    for (final dto in originals) {
      final pin = PinEntity.fromDto(dto, false);
      final previousPhoto = _photos[dto.id];
      if (previousPhoto != null) previousPhotos.add(previousPhoto);
      final photo = PinPhotoDto(
        id: dto.id,
        pinId: dto.id,
        contributorId: dto.creationUser,
        contributorUsername: previousPhoto?.contributorUsername ?? '',
        observedAt: dto.creationDate,
        isOriginal: true,
        image: dto.image ?? previousPhoto?.image,
        imageThumbnail: dto.imageThumbnail ?? previousPhoto?.imageThumbnail,
        imageBlurhash: dto.imageBlurhash ?? previousPhoto?.imageBlurhash,
        caption: dto.description,
      );
      if (previousPhoto == null) {
        _countNewPhoto(pin, photo, onlyNewest: true);
      }
      _pins[dto.id] = pin;
      _photos[dto.id] = photo;
      _mutations[dto.id] = ++_revision;
      affected.add(dto.id);
    }
    _unverifyHistories(affected);
    for (final id in affected) {
      publish(id, history(id));
    }
    _notify(
      pinIds: affected,
      scopes: _scopesMatching([
        ...previousPhotos,
        for (final id in affected) ...history(id),
      ]),
    );
    await _persist({for (final id in affected) id: history(id)});
    for (final id in affected) {
      if (_activeHistories.contains(id) && !_closed) {
        unawaited(
          refreshHistory(id).then<void>(
            (_) {},
            onError: (Object error, StackTrace stack) {
              reportFailure(FailureSite.photoHistory, error, stack);
            },
          ),
        );
      }
    }
  }

  void _markWalksStale(String groupId) {
    for (final MapEntry(key: scope, value: walk) in _galleries.entries) {
      if (scope.groupId == null || scope.groupId == groupId) walk.stale = true;
    }
  }

  void _countNewPhoto(
    PinEntity pin,
    PinPhotoDto photo, {
    bool onlyNewest = false,
  }) {
    for (final MapEntry(key: scope, value: walk) in _galleries.entries) {
      final count = walk.pinCount;
      if (count == null || !scope.contains(pin, photo)) continue;
      final newest = walk.newest;
      if (onlyNewest && newest != null && !photo.observedAt.isAfter(newest)) {
        continue;
      }
      if (history(pin.pinId).any((known) => scope.contains(pin, known))) {
        continue;
      }
      walk.pinCount = count + 1;
    }
  }

  int beginWrite() => _revision;

  void restoreGroupAccess(String groupId, {required int startedAt}) {
    if (!_closed && (_removedGroups[groupId] ?? 0) <= startedAt) {
      _restoredGroups[groupId] = ++_revision;
      _markWalksStale(groupId);
      _galleryLoadedAt.removeWhere(
        (scope, _) => scope.groupId == null || scope.groupId == groupId,
      );
    }
  }

  bool groupAccessRestoredSince(String groupId, int startedAt) =>
      (_restoredGroups[groupId] ?? 0) > startedAt &&
      (_restoredGroups[groupId] ?? 0) > (_removedGroups[groupId] ?? 0);

  bool canWrite(PinEntity pin, int startedAt) =>
      !_closed &&
      (_removedGroups[pin.groupId] ?? 0) <= startedAt &&
      (_deletedPins[pin.pinId] ?? 0) <= startedAt;

  Future<bool> accept(
    PinEntity pin,
    PinPhotoDto photo, {
    int startedAt = 0,
  }) async {
    if (!canWrite(pin, startedAt)) return false;
    await hydrate();
    if (!canWrite(pin, startedAt)) return false;
    final previous = history(pin.pinId);
    if (!_photos.containsKey(photo.id)) _countNewPhoto(pin, photo);
    _mutations[photo.id] = ++_revision;
    _pins[pin.pinId] = pin;
    _photos[photo.id] = photo;
    _metadataUpdates[pin.pinId] = _revision;
    _historyErrors.remove(pin.pinId);
    publish(pin.pinId, history(pin.pinId));
    _notify(pinIds: [pin.pinId], scopes: _scopesMatching([...previous, photo]));
    await pins.put(pin);
    await _persist({pin.pinId: history(pin.pinId)});
    return canWrite(pin, startedAt);
  }

  Future<void> removeGroup(String groupId) async {
    if (_closed) return;
    _removedGroups[groupId] = ++_revision;
    _markWalksStale(groupId);
    var savedPinIds = <String>[];
    try {
      savedPinIds = pins is PinRepository
          ? await (pins as PinRepository).getPinIdsByGroup(groupId)
          : [
              for (final pin in await pins.getAll())
                if (pin.groupId == groupId) pin.pinId,
            ];
    } catch (error, stack) {
      reportFailure(FailureSite.photoCache, error, stack);
    }
    if (_closed) return;
    _removedGroups[groupId] = ++_revision;
    _failedScopes.removeWhere((scope) => scope.groupId == groupId);
    _galleryLoadedAt.removeWhere(
      (scope, _) => scope.groupId == null || scope.groupId == groupId,
    );
    try {
      await removePins({
        for (final pin in _pins.values)
          if (pin.groupId == groupId) pin.pinId,
        ...savedPinIds,
      });
    } finally {
      if (!_closed) await pins.deleteByGroupId(groupId);
    }
  }

  Future<void> reloadAfterLeaving(String groupId) async {
    final affected = {
      ..._scopes,
      ..._galleryRequests.keys,
    }.where((scope) => scope.groupId == null || scope.groupId == groupId);
    await Future.wait([
      for (final scope in affected.toList())
        () async {
          await _galleryRequests[scope];
          if (!_closed) await refreshGallery(scope);
        }(),
    ]);
  }

  Future<void> removePins(Iterable<String> ids) async {
    if (_closed) return;
    final set = ids.toSet();
    final removed = _photos.values
        .where((photo) => set.contains(photo.pinId))
        .toList();
    final affectedScopes = _scopesMatching(removed);
    for (final MapEntry(key: scope, value: walk) in _galleries.entries) {
      final count = walk.pinCount;
      if (count == null) continue;
      final gone = {
        for (final photo in removed)
          if (_pins[photo.pinId] case final pin?
              when scope.contains(pin, photo))
            photo.pinId,
      };
      walk.pinCount = (count - gone.length).clamp(0, count);
    }
    _revision++;
    _photos.removeWhere((_, p) => set.contains(p.pinId));
    _unverifyHistories(set);
    for (final id in set) {
      _pins.remove(id);
      _deletedPins[id] = _revision;
      _historyErrors.remove(id);
    }
    final removedPhotoIds = removed.map((photo) => photo.id).toSet();
    for (final walk in _galleries.values) {
      walk.ids.removeAll(removedPhotoIds);
    }
    revokePinUrls?.call(set);
    _notify(pinIds: set, scopes: affectedScopes);
    await _persist({for (final id in set) id: []});
  }

  Future<PinPhotoDto?> renew(String photoId) {
    if (_closed) return Future.value();
    final pinId = _photos[photoId]?.pinId;
    final historyRequest = _historyRequests[pinId];
    if (pinId != null && historyRequest != null) {
      return _renewFromHistory(photoId, historyRequest);
    }
    final existing = _urlRequests[photoId];
    if (existing != null) return existing.completer.future;
    final completer = Completer<PinPhotoDto?>();
    _urlRequests[photoId] = (completer: completer, started: _revision);
    if (!_urlScheduled) {
      _urlScheduled = true;
      scheduleMicrotask(_flushUrls);
    }
    return completer.future;
  }

  Future<PinPhotoDto?> _renewFromHistory(
    String photoId,
    Future<List<PinPhotoDto>> request,
  ) async {
    await request;
    final current = _photos[photoId];
    if (current != null) publishRenewed(current.pinId, [current]);
    return current;
  }

  Future<void> _flushUrls() async {
    _urlScheduled = false;
    final requests = Map.fromEntries(
      _urlRequests.entries.where((e) => !_urlsInFlight.contains(e.key)),
    );
    _urlsInFlight.addAll(requests.keys);
    final ids = requests.keys.toList();
    for (var start = 0; start < ids.length; start += 100) {
      final batch = ids.skip(start).take(100).toList();
      try {
        final results = await resolvePhotos(batch);
        if (_closed) {
          for (final id in batch) {
            final completer = requests[id]!.completer;
            if (!completer.isCompleted) completer.complete();
          }
          return;
        }
        final affected = <String>{};
        final resolvedByPin = <String, List<PinPhotoDto>>{};
        final changedPhotos = <PinPhotoDto>[];
        for (final id in batch) {
          final (:completer, :started) = requests[id]!;
          if (!results.containsKey(id)) {
            completer.completeError(StateError('Photo resolution unavailable'));
            _urlRequests.remove(id);
            _urlsInFlight.remove(id);
            continue;
          }
          final photo = results[id];
          final old = _photos[id];
          if (old != null) {
            affected.add(old.pinId);
            changedPhotos.add(old);
          }
          if ((_mutations[id] ?? 0) > started ||
              (photo != null && (_deletedPins[photo.pinId] ?? 0) > started)) {
            final current = _photos[id];
            if (current != null) {
              (resolvedByPin[current.pinId] ??= []).add(current);
            }
            completer.complete(current);
            _urlRequests.remove(id);
            _urlsInFlight.remove(id);
            continue;
          }
          _mutations[id] = ++_revision;
          if (photo == null) {
            _photos.remove(id);
          } else {
            _photos[id] = photo;
            affected.add(photo.pinId);
            (resolvedByPin[photo.pinId] ??= []).add(photo);
            changedPhotos.add(photo);
          }
          completer.complete(photo);
          _urlRequests.remove(id);
          _urlsInFlight.remove(id);
        }
        for (final entry in resolvedByPin.entries) {
          publishRenewed(entry.key, entry.value);
        }
        _notify(pinIds: affected, scopes: _scopesMatching(changedPhotos));
        await _persist({for (final id in affected) id: history(id)});
      } catch (e, s) {
        for (final id in batch) {
          final completer = requests[id]!.completer;
          if (!completer.isCompleted) completer.completeError(e, s);
          _urlRequests.remove(id);
          _urlsInFlight.remove(id);
        }
      }
    }
  }

  Future<void> refreshActive() async {
    await Future.wait({..._scopes, ..._failedScopes}.map(refreshGallery));
    for (final id in _activeHistories.toList()) {
      try {
        await refreshHistory(id);
      } catch (error, stack) {
        reportFailure(FailureSite.photoHistory, error, stack);
      }
    }
  }

  void dispose() {
    if (_closed) return;
    _closed = true;
    _verifiedPersistTimer?.cancel();
    _flushVerifiedPersist();
    _photos.clear();
    _historyIndex.clear();
    _historyIndexRevision = -1;
    _pins.clear();
    _galleries.clear();
    _galleryLoadedAt.clear();
    _historyLoadedAt.clear();
    _verifiedHistories.clear();
    _scopes.clear();
    _failedScopes.clear();
    for (final timer in _galleryRetryTimers.values) {
      timer.cancel();
    }
    _galleryRetryTimers.clear();
    _galleryRetryAttempts.clear();
    _failedMore.clear();
    _galleryWatchers.clear();
    _activeHistories.clear();
    _historyWatchers.clear();
    for (final events in [..._pinEvents.values, ..._scopeEvents.values]) {
      unawaited(events.close());
    }
    for (final (:completer, started: _) in _urlRequests.values) {
      if (!completer.isCompleted) completer.complete();
    }
    unawaited(_changes.close());
  }
}

class PhotoApi {
  PhotoApi(this.client);
  final ApiClient client;

  static const int pageSize = 60;

  Future<Map<String, Object?>> _request(
    String path,
    String method, {
    List<QueryParam> query = const [],
    Object? body,
  }) async {
    final response = await client.invokeAPI(
      path,
      method,
      query,
      body,
      {},
      {},
      'application/json',
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(response.statusCode, 'Photo request failed');
    }
    final Object? decoded = jsonDecode(response.body);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Invalid photo response');
    }
    return decoded;
  }

  Future<GalleryPhotoPage> gallery(PhotoScope scope, String? cursor) async {
    final data = await _request(
      '/api/v2/gallery/photos',
      'GET',
      query: [
        if (scope.userId != null) QueryParam('userId', scope.userId!),
        if (scope.groupId != null) QueryParam('groupId', scope.groupId!),
        if (cursor != null) QueryParam('cursor', cursor),
        const QueryParam('limit', '$pageSize'),
      ],
    );
    final rawItems = data['items'];
    if (rawItems is! List) {
      throw const FormatException('Invalid gallery photo page');
    }
    final items = <GalleryPhotoRecord>[];
    for (final rawItem in rawItems) {
      if (rawItem is! Map<String, Object?>) {
        throw const FormatException('Invalid gallery photo record');
      }
      final rawPin = rawItem['pin'];
      final rawPhoto = rawItem['photo'];
      if (rawPin is! Map<String, Object?> ||
          rawPhoto is! Map<String, Object?>) {
        throw const FormatException('Invalid gallery photo record');
      }
      final pinDto = PinWithOptionalImageDto.fromJson(rawPin);
      final photoDto = PinPhotoDto.fromJson(rawPhoto);
      if (pinDto == null || photoDto == null) {
        throw const FormatException('Incomplete gallery photo record');
      }
      items.add(GalleryPhotoRecord(PinEntity.fromDto(pinDto, false), photoDto));
    }
    final rawCursor = data['nextCursor'];
    String? nextCursor;
    if (rawCursor != null && rawCursor is! String) {
      throw const FormatException('Invalid gallery photo cursor');
    }
    if (rawCursor is String) {
      nextCursor = rawCursor;
    }
    final rawPinCount = data['pinCount'];
    return GalleryPhotoPage(
      items: items,
      nextCursor: nextCursor,
      pinCount: rawPinCount is num ? rawPinCount.toInt() : null,
    );
  }

  Future<Map<String, PinPhotoDto?>> resolve(List<String> ids) async {
    final data = await _request(
      '/api/v2/photos/resolve',
      'POST',
      body: <String, Object?>{'photoIds': ids},
    );
    final rawItems = data['items'];
    if (rawItems is! List) {
      throw const FormatException('Invalid photo resolution response');
    }
    final result = <String, PinPhotoDto?>{};
    for (final rawItem in rawItems) {
      if (rawItem is! Map<String, Object?> ||
          rawItem['photoId'] is! String ||
          rawItem['status'] is! int) {
        throw const FormatException('Invalid photo resolution item');
      }
      final photoId = rawItem['photoId'];
      final status = rawItem['status'];
      if (photoId is! String || status is! int) {
        throw const FormatException('Invalid photo resolution item');
      }
      if (status == 404) {
        result[photoId] = null;
      } else if (status == 200) {
        final rawPhoto = rawItem['photo'];
        if (rawPhoto is! Map<String, Object?>) {
          throw const FormatException('Missing resolved photo');
        }
        final photo = PinPhotoDto.fromJson(rawPhoto);
        if (photo == null || photo.id != photoId) {
          throw const FormatException('Mismatched resolved photo');
        }
        result[photoId] = photo;
      }
    }
    return result;
  }
}

final photoApiProvider = Provider<PhotoApi>(
  (ref) => PhotoApi(ref.watch(openApiConfigProvider)),
);
final photoLibraryProvider = Provider<PhotoLibrary>((ref) {
  final session = watchSession(ref);
  SharedPreferences? prefs;
  try {
    prefs = ref.read(sharedPreferencesProvider);
  } catch (error, stack) {
    reportFailure(FailureSite.preferences, error, stack);
  }
  final library = PhotoLibrary(
    histories: ref.watch(pinPhotoHistoryRepositoryProvider),
    pins: ref.watch(pinRepositoryProvider),
    sharedPreferences: prefs,
    userId: session.userId,
    fetchPage: (scope, cursor) =>
        ref.read(photoApiProvider).gallery(scope, cursor),
    fetchHistory: (id) async {
      final result = await ref.read(pinApiProvider).getPinPhotos(id);
      if (result == null) throw StateError('Missing photo response');
      return result;
    },
    resolvePhotos: (ids) {
      if (session.userId?.isNotEmpty != true) {
        return Future.error(const BatchReadDisposedException());
      }
      return ref.read(photoApiProvider).resolve(ids);
    },
    publish: (id, photos) => registerOriginalPinPhotoImageUrls(ref, id, photos),
    publishRenewed: (id, photos) => registerOriginalPinPhotoImageUrls(
      ref,
      id,
      photos,
      notify: false,
      renewed: true,
    ),
    publishObjectUrls: (id, photos) =>
        registerHydratedPinPhotoObjectUrls(ref, id, photos),
    revokePinUrls: (ids) =>
        ref.read(suppliedImageUrlRegistryProvider).invalidatePinPhotos(ids),
  );
  ref.onDispose(library.dispose);
  return library;
});
