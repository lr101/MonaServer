import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_tile_caching/flutter_map_tile_caching.dart';

// Hue-preserving luminance-inverted dark slate matrix for OSM raster tiles:
// retains warm gold-olive arterial roads, deep emerald parks, midnight-blue
// water, crisp dark-navy side streets with distinct casings, and luminous
// silver-white street/city labels (derived from k=1.06, s=0.92).
const ColorFilter _darkMapTileFilter = ColorFilter.matrix(<double>[
  0.6462, -1.2690, -0.4372, 0, 292,
  -0.2738, -0.3490, -0.4372, 0, 300,
  -0.2738, -1.2690, 0.4828, 0, 314,
  0, 0, 0, 1, 0,
]);

// Subtle 14% desaturation on light tiles so warm orange pins and the blue
// location dot stand out calmly like Google Maps.
const ColorFilter _lightMapTileFilter = ColorFilter.matrix(<double>[
  0.902, 0.082, 0.016, 0, 3,
  0.042, 0.942, 0.016, 0, 3,
  0.042, 0.082, 0.876, 0, 4,
  0, 0, 0, 1, 0,
]);

class CustomTileLayer extends StatefulWidget {
  const CustomTileLayer({super.key});

  @override
  State<CustomTileLayer> createState() => _CustomTileLayerState();
}

class _CustomTileLayerState extends State<CustomTileLayer> {
  late final TileProvider _tileProvider = kIsWeb
      ? NetworkTileProvider()
      : FMTCTileProvider(
          stores: const {
            'tileStore': BrowseStoreStrategy.readUpdateCreate,
          },
        );

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return TileLayer(
      tileProvider: _tileProvider,
      urlTemplate: "https://map.lr-projects.de/tile/{z}/{x}/{y}.png",
      tileBuilder: (context, tileWidget, tile) => Transform.scale(
        scale: 1.003,
        child: ColorFiltered(
          colorFilter: isDark ? _darkMapTileFilter : _lightMapTileFilter,
          child: tileWidget,
        ),
      ),
    );
  }
}
