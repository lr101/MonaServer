import 'dart:typed_data';

import 'package:buff_lisa/util/theme/data/app_color_scheme.dart';
import 'package:buff_lisa/widgets/custom_marker/data/group_pin_design.dart';
import 'package:buff_lisa/widgets/custom_marker/presentation/custom_marker_content.dart';
import 'package:material_ui/material_ui.dart';

/// Combines the group's earned palette and geometric outlines.
///
/// Every option is rendered as a real map pin carrying the group's current
/// profile picture, so admins see exactly what the map will show before they
/// save.
class GroupPinBuilder extends StatefulWidget {
  const GroupPinBuilder({
    super.key,
    required this.initial,
    required this.unlocked,
    required this.onSave,
    this.groupImage,
  });
  final MapPinDesign initial;
  final List<MapPinDesign> unlocked;
  final Future<void> Function(MapPinDesign) onSave;

  /// The group's current profile picture; a neutral placeholder is used while
  /// it loads or when the group has none.
  final Uint8List? groupImage;
  @override
  State<GroupPinBuilder> createState() => _GroupPinBuilderState();
}

class _GroupPinBuilderState extends State<GroupPinBuilder> {
  late MapPinDesign draft = widget.initial.copyWith(badge: 'none');
  bool saving = false;
  String? error;

  Widget _pin(MapPinDesign design, double width) => SizedBox(
    width: width,
    height: width * 56 / 48,
    child: PinMarkerImage(
      isGone: false,
      style: design.style,
      design: design,
      image: _GroupImage(bytes: widget.groupImage, design: design),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = {for (final d in widget.unlocked) d.bodyColor: d};
    final shapes = {for (final d in widget.unlocked) d.shape: d};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Pin appearance', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        const Text(
          'Combine colors and shapes collected from group achievements.',
        ),
        const SizedBox(height: 16),
        Center(
          child: Semantics(
            label: 'Preview of the selected pin',
            child: _pin(draft, 72),
          ),
        ),
        const SizedBox(height: 12),
        Text('Color', style: theme.textTheme.labelLarge),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final d in colors.values)
              _PinOption(
                label: d.name,
                selected: draft.bodyColor == d.bodyColor,
                onSelected: saving
                    ? null
                    : () => setState(
                        () => draft = draft.copyWith(bodyColor: d.bodyColor),
                      ),
                preview: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    _pin(draft.copyWith(bodyColor: d.bodyColor), 30),
                    Positioned(
                      right: -3,
                      bottom: 2,
                      child: Container(
                        width: 13,
                        height: 13,
                        decoration: BoxDecoration(
                          color: d.bodyColor,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: theme.colorScheme.surface,
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text('Shape', style: theme.textTheme.labelLarge),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final shape in shapes.keys)
              _PinOption(
                label: shape[0].toUpperCase() + shape.substring(1),
                selected: draft.shape == shape,
                onSelected: saving
                    ? null
                    : () =>
                          setState(() => draft = draft.copyWith(shape: shape)),
                preview: _pin(draft.copyWith(shape: shape), 30),
              ),
          ],
        ),
        if (error != null)
          Text(error!, style: TextStyle(color: theme.colorScheme.error)),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: saving
              ? null
              : () async {
                  setState(() {
                    saving = true;
                    error = null;
                  });
                  try {
                    await widget.onSave(draft);
                  } catch (_) {
                    if (mounted) {
                      setState(
                        () =>
                            error = 'Could not save pin appearance. Try again.',
                      );
                    }
                  } finally {
                    if (mounted) setState(() => saving = false);
                  }
                },
          child: Text(saving ? 'Saving…' : 'Save pin appearance'),
        ),
      ],
    );
  }
}

class _GroupImage extends StatelessWidget {
  const _GroupImage({required this.bytes, required this.design});

  final Uint8List? bytes;
  final MapPinDesign design;

  @override
  Widget build(BuildContext context) {
    final image = bytes;
    if (image == null || image.isEmpty) {
      return ColoredBox(
        color: design.bodyColor,
        child: const FittedBox(
          child: Padding(
            padding: EdgeInsets.all(6),
            child: Icon(Icons.groups_rounded, color: Colors.white),
          ),
        ),
      );
    }
    return Image.memory(image, fit: BoxFit.cover, gaplessPlayback: true);
  }
}

/// A selectable option that shows the resulting pin next to its name.
class _PinOption extends StatelessWidget {
  const _PinOption({
    required this.label,
    required this.selected,
    required this.onSelected,
    required this.preview,
  });

  final String label;
  final bool selected;
  final VoidCallback? onSelected;
  final Widget preview;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      enabled: onSelected != null,
      child: Material(
        color: selected
            ? colors.secondaryContainer
            : colors.surfaceContainerLow,
        shape: StadiumBorder(
          side: BorderSide(
            color: selected ? colors.primary : colors.outlineVariant,
            width: selected ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onSelected,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 14, 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ExcludeSemantics(child: preview),
                const SizedBox(width: 8),
                Text(
                  label,
                  style: TextStyle(
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected
                        ? colors.onSecondaryContainer
                        : colors.onSurface,
                  ),
                ),
                if (selected) ...[
                  const SizedBox(width: 4),
                  Icon(
                    Icons.check_rounded,
                    size: 16,
                    color: colors.primaryOnSurface,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
