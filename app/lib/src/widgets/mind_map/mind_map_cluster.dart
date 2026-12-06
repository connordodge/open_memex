// The Map view's bottom-right cluster (Spec #349 R33, R48; board D1; pack
// 359; WI #359): `Undo ⌘Z`, `− <zoom>% +` and fit. Keys `mind-map-undo`,
// `mind-map-zoom-out`, `mind-map-zoom-label`, `mind-map-zoom-in`,
// `mind-map-fit`.

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/colors.dart';
import '../../theme/typography.dart';
import 'mind_map_glyph.dart';
import 'mind_map_pressable.dart';

/// The three pills (pack 359: surface2, 1 line2, r8, 34 high, gap 8).
class MindMapCluster extends StatelessWidget {
  const MindMapCluster({
    super.key,
    required this.zoom,
    required this.onUndo,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onFit,
  });

  final double zoom;

  /// Null disables Undo (no history, or a vault that can't be written).
  final VoidCallback? onUndo;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onFit;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      _Pill(
        key: const Key('mind-map-undo'),
        width: 93.94,
        label: 'Undo',
        onTap: onUndo,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            MindMapGlyph(
              LucideIcons.undo2,
              color: onUndo == null ? OmColors.fg3 : OmColors.fg0,
            ),
            const SizedBox(width: 7),
            Text(
              'Undo',
              style: OmType.sans(
                size: 12.5,
                height: 1.2,
                color: onUndo == null ? OmColors.fg3 : OmColors.fg0,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              '⌘Z',
              style: OmType.mono(
                size: 10.5,
                height: 1.2,
                color: onUndo == null ? OmColors.fg3 : OmColors.fg2,
              ),
            ),
          ],
        ),
      ),
      const SizedBox(width: 8),
      Container(
        // The board's 106 × 34 at least (R91).
        constraints: const BoxConstraints(minWidth: 106, minHeight: 34),
        decoration: _pillDecoration,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _Pill(
              key: const Key('mind-map-zoom-out'),
              width: 36,
              label: 'Zoom out',
              bare: true,
              onTap: onZoomOut,
              child: const MindMapGlyph(LucideIcons.minus, color: OmColors.fg1),
            ),
            ConstrainedBox(
              // The rest of the pill's 104 inner width.
              constraints: const BoxConstraints(minWidth: 32),
              child: Text(
                '${(zoom * 100).round()}%',
                key: const Key('mind-map-zoom-label'),
                textAlign: TextAlign.center,
                style: OmType.mono(
                  size: 11.5,
                  height: 1.2,
                  color: OmColors.fg1,
                ),
              ),
            ),
            _Pill(
              key: const Key('mind-map-zoom-in'),
              width: 36,
              label: 'Zoom in',
              bare: true,
              onTap: onZoomIn,
              child: const MindMapGlyph(LucideIcons.plus, color: OmColors.fg1),
            ),
          ],
        ),
      ),
      const SizedBox(width: 8),
      _Pill(
        key: const Key('mind-map-fit'),
        width: 36,
        label: 'Zoom to fit',
        onTap: onFit,
        child: const MindMapGlyph(LucideIcons.scan, color: OmColors.fg1),
      ),
    ],
  );
}

final _pillDecoration = BoxDecoration(
  color: OmColors.surface2,
  borderRadius: BorderRadius.circular(8),
  border: Border.all(color: OmColors.line2),
);

/// One pressable pill: a button with an enabled state, labelled [label].
/// [bare]: no fill or border (a part of the zoom pill).
class _Pill extends StatelessWidget {
  const _Pill({
    super.key,
    required this.width,
    required this.label,
    required this.onTap,
    required this.child,
    this.bare = false,
  });

  final double width;
  final String label;
  final VoidCallback? onTap;
  final Widget child;
  final bool bare;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    enabled: onTap != null,
    label: label,
    excludeSemantics: true,
    onTap: onTap,
    child: MindMapPressable(
      radius: 8,
      onTap: onTap,
      child: Container(
        // The board's size at least; larger with a larger text scale
        // (R91). A bare part sits inside the zoom pill's 1 px border.
        constraints: BoxConstraints(minWidth: width, minHeight: bare ? 32 : 34),
        decoration: bare ? null : _pillDecoration,
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: bare ? 0 : 8),
            child: child,
          ),
        ),
      ),
    ),
  );
}
