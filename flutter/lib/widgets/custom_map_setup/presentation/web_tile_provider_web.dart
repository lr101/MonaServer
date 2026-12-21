import 'dart:async';
import 'dart:collection';
import 'dart:js_interop';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:web/web.dart' as web;

TileProvider createWebTileProvider() => WebFastTileProvider();

/// Lightweight browser [TileProvider] that avoids `package:http`'s
/// `BrowserClient` stream-copying overhead and dispatches XHR tile loads
/// asynchronously through a bounded LIFO concurrency queue so mouse-wheel and
/// pan event handlers never block on synchronous `fetch()` bursts.
class WebFastTileProvider extends TileProvider {
  WebFastTileProvider({int maxConcurrentRequests = 6})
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
  bool _drainScheduled = false;
  bool _disposed = false;

  Future<Uint8List?> fetch(String url, Future<void>? cancelLoading) {
    if (_disposed) return Future<Uint8List?>.value(null);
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
            } catch (_) {}
          }
          if (!request.completer.isCompleted) {
            request.completer.complete(null);
          }
        }),
      );
    }

    // LIFO: newest viewport tiles are served first after rapid pans/zooms.
    _pending.addLast(request);
    _scheduleDrain();
    return completer.future;
  }

  void _scheduleDrain() {
    if (_drainScheduled || _disposed) return;
    _drainScheduled = true;
    // Defer to a macrotask so wheel/pointer events never pay synchronous XHR setup.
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
      } catch (_) {}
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
