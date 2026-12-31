import 'dart:async';
import 'dart:collection';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:flutter_cache_manager/file.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:web/web.dart' as web;

const _webImageCacheName = 'stickit-remote-images-v1';
const _validUntilHeader = 'x-stickit-valid-until';
const _maxCachedEntries = 500;
const _maxMemoryFiles = 64;
const _pruneIntervalWrites = 25;
const _maxPersistedTtl = Duration(days: 30);

BaseCacheManager createPlatformRemoteImageCacheManager() =>
    WebRemoteImageCacheManager();

class _WebMemoryCacheEntry {
  _WebMemoryCacheEntry(this.file, this.validTill);

  final File file;
  final DateTime validTill;
}

class WebRemoteImageCacheManager extends CacheManager with ImageCacheManager {
  WebRemoteImageCacheManager() : super(Config(DefaultCacheManager.key));

  Future<web.Cache?>? _cacheFuture;
  final LinkedHashMap<String, _WebMemoryCacheEntry> _memoryFiles =
      LinkedHashMap();
  int _epoch = 0;
  int _writesSincePrune = 0;
  bool _pruning = false;

  Future<web.Cache?> _openCache() => _cacheFuture ??= _initCache();

  Future<web.Cache?> _initCache() async {
    if (!web.window.has('caches')) return null;
    try {
      return await web.window.caches.open(_webImageCacheName).toDart;
    } catch (error, stack) {
      reportFailure(FailureSite.imageCache, error, stack);
      return null;
    }
  }

  String _cacheUrl(String key) =>
      '${Uri.base.origin}/__stickit_image_cache__/${Uri.encodeComponent(key)}';

  void _trackMemoryEntry(String key, File file, DateTime validTill) {
    final previous = _memoryFiles.remove(key);
    if (previous != null && previous.file.path != file.path) {
      unawaited(_deleteMemoryFile(previous.file));
    }
    _memoryFiles[key] = _WebMemoryCacheEntry(file, validTill);
    while (_memoryFiles.length > _maxMemoryFiles) {
      final oldestKey = _memoryFiles.keys.first;
      final evicted = _memoryFiles.remove(oldestKey);
      if (evicted != null) {
        unawaited(_deleteMemoryFile(evicted.file));
      }
    }
  }

  Future<File> _storeMemoryFile(
    String url,
    String key,
    Uint8List bytes,
    DateTime validTill,
  ) async {
    final existing = _memoryFiles.remove(key);
    if (existing != null && await existing.file.exists()) {
      _memoryFiles[key] = _WebMemoryCacheEntry(existing.file, validTill);
      return existing.file;
    }
    final file = await putFile(url, bytes, key: key);
    _trackMemoryEntry(key, file, validTill);
    return file;
  }

  Future<void> _deleteMemoryFile(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (error, stack) {
      reportFailure(FailureSite.imageCache, error, stack);
    }
  }

  @override
  Future<FileInfo?> getFileFromCache(
    String key, {
    bool ignoreMemCache = false,
  }) async {
    final cached = await _readCached(key, key, _epoch);
    if (cached != null) return cached;
    return await super.getFileFromCache(key, ignoreMemCache: ignoreMemCache);
  }

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) async* {
    final effectiveKey = key ?? url;
    final epoch = _epoch;
    final cached = await _readCached(url, effectiveKey, epoch);
    if (cached != null) {
      yield cached;
      return;
    }
    await for (final event in super.getFileStream(
      url,
      key: effectiveKey,
      headers: headers,
      withProgress: withProgress,
    )) {
      if (event is FileInfo && epoch == _epoch) {
        _trackMemoryEntry(effectiveKey, event.file, event.validTill.toUtc());
        unawaited(_writeCached(effectiveKey, event, epoch));
      }
      yield event;
    }
  }

  Future<FileInfo?> _readCached(String url, String key, int epoch) async {
    final now = DateTime.now().toUtc();
    final inMemory = _memoryFiles[key];
    if (inMemory != null) {
      if (inMemory.validTill.isAfter(now) && await inMemory.file.exists()) {
        if (epoch != _epoch) return null;
        _memoryFiles.remove(key);
        _memoryFiles[key] = inMemory;
        return FileInfo(inMemory.file, FileSource.Cache, inMemory.validTill, url);
      }
      _memoryFiles.remove(key);
      unawaited(_deleteMemoryFile(inMemory.file));
    }

    final cache = await _openCache();
    if (cache == null || epoch != _epoch) return null;
    try {
      final response = await cache.match(_cacheUrl(key).toJS).toDart;
      if (response == null || !response.ok || epoch != _epoch) return null;
      final validUntilRaw = response.headers.get(_validUntilHeader);
      final validUntilMs = validUntilRaw == null
          ? null
          : int.tryParse(validUntilRaw);
      if (validUntilMs != null && validUntilMs <= now.millisecondsSinceEpoch) {
        await cache.delete(_cacheUrl(key).toJS).toDart;
        return null;
      }
      final buffer = await response.arrayBuffer().toDart;
      if (epoch != _epoch) return null;
      final bytes = buffer.toDart.asUint8List();
      if (bytes.isEmpty) return null;
      final validTill = validUntilMs != null
          ? DateTime.fromMillisecondsSinceEpoch(validUntilMs, isUtc: true)
          : now.add(const Duration(days: 7));
      final file = await _storeMemoryFile(url, key, bytes, validTill);
      return FileInfo(file, FileSource.Cache, validTill, url);
    } catch (error, stack) {
      reportFailure(FailureSite.imageCache, error, stack);
      return null;
    }
  }

  Future<void> _writeCached(String key, FileInfo info, int epoch) async {
    final cache = await _openCache();
    if (cache == null || epoch != _epoch) return;
    try {
      final bytes = await info.file.readAsBytes();
      if (bytes.isEmpty || epoch != _epoch) return;
      final now = DateTime.now().toUtc();
      final maxValidTill = now.add(_maxPersistedTtl);
      final rawValidTill = info.validTill.toUtc();
      final validTill = rawValidTill.isAfter(maxValidTill)
          ? maxValidTill
          : rawValidTill;
      if (!validTill.isAfter(now)) return;
      final responseHeaders = web.Headers();
      responseHeaders.set('content-type', 'application/octet-stream');
      responseHeaders.set(
        _validUntilHeader,
        validTill.millisecondsSinceEpoch.toString(),
      );
      final response = web.Response(
        bytes.toJS,
        web.ResponseInit(status: 200, headers: responseHeaders),
      );
      if (epoch != _epoch) return;
      await cache.put(_cacheUrl(key).toJS, response).toDart;
      _writesSincePrune++;
      if (_writesSincePrune >= _pruneIntervalWrites && !_pruning) {
        _writesSincePrune = 0;
        await _pruneIfNeeded(cache, epoch);
      }
    } catch (error, stack) {
      reportFailure(FailureSite.imageCache, error, stack);
    }
  }

  Future<void> _pruneIfNeeded(web.Cache cache, int epoch) async {
    _pruning = true;
    try {
      final requests = (await cache.keys().toDart).toDart;
      if (epoch != _epoch) return;
      final excess = requests.length - _maxCachedEntries;
      if (excess <= 0) return;
      await Future.wait([
        for (var i = 0; i < excess; i++) cache.delete(requests[i]).toDart,
      ]);
    } finally {
      _pruning = false;
    }
  }

  @override
  Future<void> removeFile(String key) async {
    final removed = _memoryFiles.remove(key);
    if (removed != null) {
      await _deleteMemoryFile(removed.file);
    }
    await super.removeFile(key);
    final cache = await _openCache();
    if (cache == null) return;
    try {
      await cache.delete(_cacheUrl(key).toJS).toDart;
    } catch (error, stack) {
      reportFailure(FailureSite.imageCache, error, stack);
    }
  }

  @override
  Future<void> emptyCache() async {
    _epoch++;
    _writesSincePrune = 0;
    final entries = _memoryFiles.values.toList(growable: false);
    _memoryFiles.clear();
    await Future.wait([
      for (final entry in entries) _deleteMemoryFile(entry.file),
    ]);
    await super.emptyCache();
    _cacheFuture = null;
    if (!web.window.has('caches')) return;
    try {
      await web.window.caches.delete(_webImageCacheName).toDart;
    } catch (error, stack) {
      reportFailure(FailureSite.imageCache, error, stack);
    }
  }
}
