import 'package:buff_lisa/data/entity/pin_entity.dart';
import 'package:buff_lisa/widgets/custom_feed/presentation/feed_map.dart';
import 'package:buff_lisa/widgets/custom_map_setup/presentation/custom_tile_layer.dart';
import 'package:buff_lisa/widgets/custom_marker/presentation/custom_marker.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// Interactive map for the expanded pin location view. Overridable so widget
/// tests do not trigger tile network or cache IO; any test override of
/// [feedMapBuilderProvider] is reused for the same reason.
final pinLocationMapBuilderProvider =
    Provider<Widget Function(PinEntity, MapController)>((ref) {
      final feedBuilder = ref.watch(feedMapBuilderProvider);
      if (!isDefaultFeedMapBuilder(feedBuilder)) {
        return (pin, _) => feedBuilder(pin);
      }
      return (pin, controller) =>
          InteractivePinMap(item: pin, controller: controller);
    });

/// External directions to the pin, opened in the platform's maps app.
Uri pinDirectionsUri(PinEntity pin) => Uri.https(
  'www.google.com',
  '/maps/dir/',
  {'api': '1', 'destination': '${pin.latitude},${pin.longitude}'},
);

/// Opens the full-screen, freely navigable map for [pin].
Future<void> showPinLocationMap(
  BuildContext context, {
  required PinEntity pin,
  required String title,
  VoidCallback? onShowOnMap,
}) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) =>
          PinLocationMapPage(pin: pin, title: title, onShowOnMap: onShowOnMap),
    ),
  );
}

/// Pin detail preview that expands into [PinLocationMapPage] when tapped.
class ExpandablePinMapPreview extends StatelessWidget {
  const ExpandablePinMapPreview({
    super.key,
    required this.preview,
    required this.onExpand,
  });

  final Widget preview;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        preview,
        Material(
          color: Colors.transparent,
          child: Semantics(
            button: true,
            label: 'Expand map',
            excludeSemantics: true,
            child: InkWell(onTap: onExpand),
          ),
        ),
        Positioned(
          top: 8,
          right: 8,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: theme.colorScheme.surface.withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(10),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.14),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Icon(
                  Icons.open_in_full_rounded,
                  size: 18,
                  color: theme.colorScheme.onSurface,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Freely pannable and zoomable map centred on one pin.
class InteractivePinMap extends StatelessWidget {
  const InteractivePinMap({
    super.key,
    required this.item,
    required this.controller,
  });

  final PinEntity item;
  final MapController controller;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return FlutterMap(
      mapController: controller,
      options: MapOptions(
        backgroundColor: isDark
            ? const Color(0xFF1A2029)
            : const Color(0xFFEAECE8),
        initialZoom: 16,
        minZoom: 2,
        maxZoom: 18,
        initialCenter: LatLng(item.latitude, item.longitude),
        interactionOptions: const InteractionOptions(
          flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
        ),
      ),
      children: [
        const CustomTileLayer(),
        MarkerLayer(markers: [CustomMarkerWidget(pinDto: item)]),
      ],
    );
  }
}

class PinLocationMapPage extends ConsumerStatefulWidget {
  const PinLocationMapPage({
    super.key,
    required this.pin,
    required this.title,
    this.onShowOnMap,
  });

  final PinEntity pin;
  final String title;
  final VoidCallback? onShowOnMap;

  @override
  ConsumerState<PinLocationMapPage> createState() => _PinLocationMapPageState();
}

class _PinLocationMapPageState extends ConsumerState<PinLocationMapPage> {
  final MapController _controller = MapController();

  LatLng get _pinLocation => LatLng(widget.pin.latitude, widget.pin.longitude);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _zoomBy(double delta) {
    try {
      final camera = _controller.camera;
      _controller.move(camera.center, (camera.zoom + delta).clamp(2, 18));
    } catch (_) {
      // The map is not attached (for example a test override); ignore.
    }
  }

  void _recenter() {
    try {
      _controller.move(_pinLocation, 16);
    } catch (_) {}
  }

  Future<void> _openDirections() async {
    final opened = await launchUrl(
      pinDirectionsUri(widget.pin),
      mode: LaunchMode.externalApplication,
    ).catchError((Object _) => false);
    if (!opened && mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Unable to open directions.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final padding = MediaQuery.paddingOf(context);
    final onShowOnMap = widget.onShowOnMap;
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: ref.watch(pinLocationMapBuilderProvider)(
              widget.pin,
              _controller,
            ),
          ),
          Positioned(
            top: padding.top + 12,
            left: 12,
            right: 12,
            child: Row(
              children: [
                _MapButton(
                  icon: Icons.close_rounded,
                  tooltip: 'Close map',
                  onTap: () => Navigator.of(context).maybePop(),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    decoration: _floatingDecoration(theme),
                    child: Row(
                      children: [
                        Icon(
                          Icons.place_outlined,
                          size: 18,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            right: 12,
            bottom: padding.bottom + 88,
            child: Column(
              children: [
                _MapButton(
                  icon: Icons.add_rounded,
                  tooltip: 'Zoom in',
                  onTap: () => _zoomBy(1),
                ),
                const SizedBox(height: 8),
                _MapButton(
                  icon: Icons.remove_rounded,
                  tooltip: 'Zoom out',
                  onTap: () => _zoomBy(-1),
                ),
                const SizedBox(height: 8),
                _MapButton(
                  icon: Icons.my_location_rounded,
                  tooltip: 'Center on pin',
                  onTap: _recenter,
                ),
              ],
            ),
          ),
          Positioned(
            left: 12,
            right: 12,
            bottom: padding.bottom + 16,
            child: Row(
              children: [
                if (onShowOnMap != null) ...[
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: () {
                        Navigator.of(context).pop();
                        onShowOnMap();
                      },
                      icon: const Icon(Icons.map_outlined),
                      label: const Text('Show on map'),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _openDirections,
                    icon: const Icon(Icons.directions_rounded),
                    label: const Text('Directions'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

BoxDecoration _floatingDecoration(ThemeData theme) => BoxDecoration(
  color: theme.colorScheme.surface.withValues(alpha: 0.94),
  borderRadius: BorderRadius.circular(12),
  border: Border.all(
    color: theme.colorScheme.outlineVariant.withValues(alpha: 0.3),
  ),
  boxShadow: [
    BoxShadow(
      color: Colors.black.withValues(alpha: 0.12),
      blurRadius: 8,
      offset: const Offset(0, 2),
    ),
  ],
);

class _MapButton extends StatelessWidget {
  const _MapButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Ink(
            width: 46,
            height: 46,
            decoration: _floatingDecoration(theme),
            child: Icon(icon, size: 22, color: theme.colorScheme.onSurface),
          ),
        ),
      ),
    );
  }
}
