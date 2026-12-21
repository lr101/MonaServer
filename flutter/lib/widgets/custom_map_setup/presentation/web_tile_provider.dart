import 'package:buff_lisa/widgets/custom_map_setup/presentation/web_tile_provider_stub.dart'
    if (dart.library.js_interop) 'package:buff_lisa/widgets/custom_map_setup/presentation/web_tile_provider_web.dart'
    as impl;
import 'package:flutter_map/flutter_map.dart';

/// Creates the lightweight web-optimized [TileProvider] on web platforms, or
/// falls back to [NetworkTileProvider] on non-web platforms.
TileProvider createWebTileProvider() => impl.createWebTileProvider();
