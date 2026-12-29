import 'package:buff_lisa/widgets/custom_map_setup/presentation/web_tile_provider_stub.dart'
    if (dart.library.js_interop) 'package:buff_lisa/widgets/custom_map_setup/presentation/web_tile_provider_web.dart'
    as impl;
import 'package:flutter_map/flutter_map.dart';

TileProvider createWebTileProvider() => impl.createWebTileProvider();
