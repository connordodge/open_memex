// The "+" add-child handle (Spec #349 R31; boards D1, D4; pack 360 "+
// add-child handle"; ruling D14; WI #360), Key `mind-map-add-handle`: a
// 22 x 22 circle 4 px beyond the selected card's outer edge, centred on it
// vertically. A click is Tab (AddChild in edit mode); the handle takes the
// press, so no pan or node drag starts under it.

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../mind_map/mind_map_view_state.dart';
import '../../theme/colors.dart';
import 'mind_map_glyph.dart';

/// The handle's diameter (pack 360).
const kMindMapAddHandleSize = 22.0;

/// The gap between the card's outer edge and the handle (pack 360).
const kMindMapAddHandleGap = 4.0;

/// The handle's rect in the map area for a card shown at [card] on [side]
/// (the central node reports right): beyond its outer edge, centred on it.
Rect mindMapAddHandleRect(Rect card, MindMapSide side) {
  const size = kMindMapAddHandleSize;
  final left = side == MindMapSide.left
      ? card.left - kMindMapAddHandleGap - size
      : card.right + kMindMapAddHandleGap;
  return Rect.fromLTWH(left, card.center.dy - size / 2, size, size);
}

/// The handle: surface1 fill, 1 accent border, 13 px accent plus; hovered,
/// an accent fill with the plus in accentFg.
class MindMapAddHandle extends StatefulWidget {
  const MindMapAddHandle({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  State<MindMapAddHandle> createState() => _MindMapAddHandleState();
}

class _MindMapAddHandleState extends State<MindMapAddHandle> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    label: 'Add child (Tab)',
    excludeSemantics: true,
    onTap: widget.onTap,
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: widget.onTap,
        // The handle takes a drag too, so nothing under it pans or moves.
        onPanStart: (_) {},
        child: Container(
          key: const Key('mind-map-add-handle'),
          width: kMindMapAddHandleSize,
          height: kMindMapAddHandleSize,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: _hover ? OmColors.accent : OmColors.surface1,
            border: Border.all(color: OmColors.accent),
          ),
          alignment: Alignment.center,
          child: MindMapGlyph(
            LucideIcons.plus,
            size: 13,
            color: _hover ? OmColors.accentFg : OmColors.accent,
          ),
        ),
      ),
    ),
  );
}
