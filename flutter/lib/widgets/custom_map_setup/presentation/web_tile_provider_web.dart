import 'dart:async';
import 'dart:collection';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui' as ui;

import 'package:buff_lisa/core/diagnostics/failure_reporter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:web/web.dart' as web;

const _webTileCacheName = 'stickit-map-tiles-v1';
const _tileValidUntilHeader = 'x-stickit-valid-until';
const _maxMemoryTiles = 160;
const _maxCachedTiles = 600;
const _tilePruneInterval = 30;
const _tileCacheTtl = Duration(days: 7);

TileProvider createWebTileProvider() => WebFastTileProvider();

class WebFastTileProvider extends TileProvider {
  WebFastTileProvider({int maxConcurrentRequests = 12})
    : _queue = _WebTileRequestQueue(maxConcurrent: maxConcurrentRequests);

  final _WebTileRequestQueue _queue;

  @override
  bool get supportsCancelLoading => true;

  @override
  ImageProvider getImageWithCancelLoadingSupport(
    TileCoordinates coordinates,
    TileLayer options,
    Future<void> cancelLoading,
  ) {
    return _WebFastTileImageProvider(
      url: getTileUrl(coordinates, options),
      cancelLoading: cancelLoading,
      queue: _queue,
    );
  }

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    return _WebFastTileImageProvider(
      url: getTileUrl(coordinates, options),
      cancelLoading: null,
      queue: _queue,
    );
  }

  @override
  void dispose() {
    _queue.dispose();
    super.dispose();
  }
}

class _QueuedTileRequest {
  _QueuedTileRequest({
    required this.url,
    required this.cancelLoading,
    required this.completer,
  });

  final String url;
  final Future<void>? cancelLoading;
  final Completer<Uint8List?> completer;
  bool cancelled = false;
  web.XMLHttpRequest? xhr;
}

class _WebTileRequestQueue {
  _WebTileRequestQueue({required this.maxConcurrent});

  final int maxConcurrent;
  final ListQueue<_QueuedTileRequest> _pending = ListQueue();
  final Set<_QueuedTileRequest> _inFlight = <_QueuedTileRequest>{};
  final LinkedHashMap<String, Uint8List> _memoryTiles = LinkedHashMap();
  Future<web.Cache?>? _cacheFuture;
  int _writesSincePrune = 0;
  bool _pruning = false;
  bool _drainScheduled = false;
  bool _disposed = false;

  Future<web.Cache?> _openCache() => _cacheFuture ??= _initCache();

  Future<web.Cache?> _initCache() async {
    if (!web.window.has('caches')) return null;
    try {
      return await web.window.caches.open(_webTileCacheName).toDart;
    } catch (error, stack) {
      reportFailure(FailureSite.tileStore, error, stack);
      return null;
    }
  }

  String _cacheKeyUrl(String url) =>
      '${Uri.base.origin}/__stickit_map_tile_cache__/${Uri.encodeComponent(url)}';

  Uint8List? _readMemoryTile(String url) {
    final bytes = _memoryTiles.remove(url);
    if (bytes == null) return null;
    _memoryTiles[url] = bytes;
    return bytes;
  }

  void _rememberTile(String url, Uint8List bytes) {
    if (_disposed || bytes.isEmpty) return;
    _memoryTiles.remove(url);
    _memoryTiles[url] = bytes;
    while (_memoryTiles.length > _maxMemoryTiles) {
      _memoryTiles.remove(_memoryTiles.keys.first);
    }
  }

  Future<Uint8List?> _readPersistentTile(String url) async {
    final cache = await _openCache();
    if (cache == null || _disposed) return null;
    try {
      final response = await cache.match(_cacheKeyUrl(url).toJS).toDart;
      if (response == null || !response.ok || _disposed) return null;
      final validUntilRaw = response.headers.get(_tileValidUntilHeader);
      final validUntilMs = validUntilRaw == null
          ? null
          : int.tryParse(validUntilRaw);
      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      if (validUntilMs != null && validUntilMs <= nowMs) {
        unawaited(cache.delete(_cacheKeyUrl(url).toJS).toDart);
        return null;
      }
      final buffer = await response.arrayBuffer().toDart;
      if (_disposed) return null;
      final bytes = buffer.toDart.asUint8List();
      if (bytes.isEmpty) return null;
      _rememberTile(url, bytes);
      return bytes;
    } catch (error, stack) {
      reportFailure(FailureSite.tileStore, error, stack);
      return null;
    }
  }

  Future<void> _writePersistentTile(String url, Uint8List bytes) async {
    final cache = await _openCache();
    if (cache == null || _disposed || bytes.isEmpty) return;
    try {
      final validUntilMs = DateTime.now()
          .toUtc()
          .add(_tileCacheTtl)
          .millisecondsSinceEpoch;
      final headers = web.Headers();
      headers.set('content-type', 'image/png');
      headers.set(_tileValidUntilHeader, validUntilMs.toString());
      final response = web.Response(
        bytes.toJS,
        web.ResponseInit(status: 200, headers: headers),
      );
      await cache.put(_cacheKeyUrl(url).toJS, response).toDart;
      _writesSincePrune++;
      if (_writesSincePrune >= _tilePruneInterval && !_pruning) {
        _writesSincePrune = 0;
        await _prunePersistentCache(cache);
      }
    } catch (error, stack) {
      reportFailure(FailureSite.tileStore, error, stack);
    }
  }

  Future<void> _prunePersistentCache(web.Cache cache) async {
    _pruning = true;
    try {
      final requests = (await cache.keys().toDart).toDart;
      if (_disposed) return;
      final excess = requests.length - _maxCachedTiles;
      if (excess <= 0) return;
      await Future.wait([
        for (var i = 0; i < excess; i++) cache.delete(requests[i]).toDart,
      ]);
    } finally {
      _pruning = false;
    }
  }

  Future<Uint8List?> fetch(String url, Future<void>? cancelLoading) {
    if (_disposed) return Future<Uint8List?>.value();
    final memoryHit = _readMemoryTile(url);
    if (memoryHit != null) {
      return SynchronousFuture<Uint8List?>(memoryHit);
    }
    return _fetchCachedOrNetwork(url, cancelLoading);
  }

  Future<Uint8List?> _fetchCachedOrNetwork(
    String url,
    Future<void>? cancelLoading,
  ) async {
    var cancelled = false;
    if (cancelLoading != null) {
      unawaited(
        cancelLoading.then((_) {
          cancelled = true;
        }),
      );
    }

    final persisted = await _readPersistentTile(url);
    if (_disposed || cancelled) return null;
    if (persisted != null) return persisted;

    final completer = Completer<Uint8List?>();
    final request = _QueuedTileRequest(
      url: url,
      cancelLoading: cancelLoading,
      completer: completer,
    );

    if (cancelLoading != null) {
      unawaited(
        cancelLoading.then((_) {
          if (request.cancelled) return;
          request.cancelled = true;
          final xhr = request.xhr;
          if (xhr != null) {
            request.xhr = null;
            try {
              xhr.abort();
            } catch (error, stack) {
              reportFailure(FailureSite.mapTiles, error, stack);
            }
          }
          if (!request.completer.isCompleted) {
            request.completer.complete(null);
          }
        }),
      );
    }

    _pending.addLast(request);
    _scheduleDrain();
    return await completer.future;
  }

  void _scheduleDrain() {
    if (_drainScheduled || _disposed) return;
    _drainScheduled = true;
    Timer.run(_drain);
  }

  void _drain() {
    _drainScheduled = false;
    if (_disposed) return;

    while (_inFlight.length < maxConcurrent && _pending.isNotEmpty) {
      final request = _pending.removeLast();
      if (request.cancelled || request.completer.isCompleted) {
        continue;
      }
      _startRequest(request);
    }
  }

  void _startRequest(_QueuedTileRequest request) {
    _inFlight.add(request);
    final xhr = web.XMLHttpRequest();
    request.xhr = xhr;

    void finish(Uint8List? bytes, [Object? error, StackTrace? stackTrace]) {
      if (!_inFlight.remove(request)) return;
      request.xhr = null;
      if (!request.completer.isCompleted) {
        if (error != null && !request.cancelled) {
          request.completer.completeError(error, stackTrace);
        } else {
          request.completer.complete(bytes);
        }
      }
      if (!_disposed && _pending.isNotEmpty) {
        _scheduleDrain();
      }
    }

    try {
      xhr.open('GET', request.url, true);
      xhr.responseType = 'arraybuffer';

      xhr.addEventListener(
        'load',
        (web.Event _) {
          if (request.cancelled) {
            finish(null);
            return;
          }
          final status = xhr.status;
          if ((status >= 200 && status < 300) || status == 304) {
            final response = xhr.response;
            if (response != null) {
              final bytes = (response as JSArrayBuffer).toDart.asUint8List();
              if (bytes.isNotEmpty) {
                _rememberTile(request.url, bytes);
                unawaited(_writePersistentTile(request.url, bytes));
                finish(bytes);
                return;
              }
            }
          }
          finish(
            null,
            NetworkImageLoadException(
              statusCode: status,
              uri: Uri.parse(request.url),
            ),
          );
        }.toJS,
      );

      xhr.addEventListener(
        'error',
        (web.Event _) {
          finish(
            null,
            NetworkImageLoadException(
              statusCode: xhr.status,
              uri: Uri.parse(request.url),
            ),
          );
        }.toJS,
      );

      xhr.addEventListener(
        'abort',
        (web.Event _) {
          finish(null);
        }.toJS,
      );

      xhr.send();
    } catch (error, stackTrace) {
      finish(null, error, stackTrace);
    }
  }

  void dispose() {
    _disposed = true;
    _memoryTiles.clear();
    for (final request in _pending) {
      request.cancelled = true;
      if (!request.completer.isCompleted) {
        request.completer.complete(null);
      }
    }
    _pending.clear();
    for (final request in _inFlight.toList(growable: false)) {
      request.cancelled = true;
      try {
        request.xhr?.abort();
      } catch (error, stack) {
        reportFailure(FailureSite.mapTiles, error, stack);
      }
      request.xhr = null;
      if (!request.completer.isCompleted) {
        request.completer.complete(null);
      }
    }
    _inFlight.clear();
  }
}

@immutable
class _WebFastTileImageProvider
    extends ImageProvider<_WebFastTileImageProvider> {
  const _WebFastTileImageProvider({
    required this.url,
    required this.cancelLoading,
    required this.queue,
  });

  final String url;
  final Future<void>? cancelLoading;
  final _WebTileRequestQueue queue;

  @override
  SynchronousFuture<_WebFastTileImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    _WebFastTileImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _load(key, decode),
      scale: 1.0,
      debugLabel: key.url,
    );
  }

  Future<ui.Codec> _load(
    _WebFastTileImageProvider key,
    ImageDecoderCallback decode,
  ) async {
    void evict() =>
        scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));

    Future<ui.Codec> decodeBytes(Uint8List bytes) =>
        ui.ImmutableBuffer.fromUint8List(bytes).then(decode);

    try {
      final bytes = await queue.fetch(url, cancelLoading);
      if (bytes == null) {
        evict();
        return await decodeBytes(TileProvider.transparentImage);
      }
      return await decodeBytes(bytes);
    } catch (_) {
      evict();
      return await decodeBytes(TileProvider.transparentImage);
    }
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is _WebFastTileImageProvider && other.url == url);

  @override
  int get hashCode => url.hashCode;
}
