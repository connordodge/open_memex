import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../theme/colors.dart';
import '../../theme/typography.dart';

/// The node menu's panel size (design pack 369, X1-01): two 28 px rows in a
/// 5 px pad.
const Size kCanvasNodeMenuSize = Size(196, 66);

/// The gap between a card and its node menu.
const double kCanvasNodeMenuGap = 8;

/// Where the node menu of a card at [card] goes in a window of [window]
/// (both in the same coordinates): centred under the card, [kCanvasNodeMenuGap]
/// below it. Near the right edge it flips left (its right edge on the card's,
/// kept inside the window); near the left edge it flips right likewise. Near
/// the bottom it opens above the card.
Rect canvasNodeMenuRect(Rect card, Size window) {
  final size = kCanvasNodeMenuSize;
  var left = card.center.dx - size.width / 2;
  if (left + size.width > window.width) {
    left = math.min(card.right, window.width) - size.width;
  } else if (left < 0) {
    left = math.max(card.left, 0);
  }
  var top = card.bottom + kCanvasNodeMenuGap;
  if (top + size.height > window.height) {
    top = card.top - kCanvasNodeMenuGap - size.height;
  }
  return Offset(left, top) & size;
}

/// The node menu (X1-01): `Open note` and `Remove from canvas` with `⌫`.
/// Remove covers the whole node selection.
class CanvasNodeMenu extends StatelessWidget {
  const CanvasNodeMenu({
    super.key,
    required this.onOpen,
    required this.onRemove,
  });

  final VoidCallback onOpen;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('canvas-node-menu'),
      width: kCanvasNodeMenuSize.width,
      height: kCanvasNodeMenuSize.height,
      // The board's 5 px pad, measured from the outer edge of the 1 px border.
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: OmColors.surface3,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: OmColors.line3),
        boxShadow: const [
          BoxShadow(
            color: OmColors.menuShadow,
            offset: Offset(0, 12),
            blurRadius: 28,
          ),
        ],
      ),
      child: Column(
        children: [
          _CanvasMenuRow(
            key: const Key('canvas-node-menu-open'),
            label: 'Open note',
            color: OmColors.fg1,
            onTap: onOpen,
          ),
          _CanvasMenuRow(
            key: const Key('canvas-node-menu-remove'),
            label: 'Remove from canvas',
            color: OmColors.fg0,
            shortcut: '⌫',
            onTap: onRemove,
          ),
        ],
      ),
    );
  }
}

class _CanvasMenuRow extends StatefulWidget {
  const _CanvasMenuRow({
    super.key,
    required this.label,
    required this.color,
    required this.onTap,
    this.shortcut,
  });

  final String label;
  final Color color;
  final String? shortcut;
  final VoidCallback onTap;

  @override
  State<_CanvasMenuRow> createState() => _CanvasMenuRowState();
}

class _CanvasMenuRowState extends State<_CanvasMenuRow> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final shortcut = widget.shortcut;
    // A button to assistive tech, reachable and pressable from the keyboard
    // (Tab, then Enter or Space).
    return Semantics(
      button: true,
      label: widget.label,
      onTap: widget.onTap,
      excludeSemantics: true,
      child: FocusableActionDetector(
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap();
              return null;
            },
          ),
        },
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        child: _buildRow(shortcut),
      ),
    );
  }

  Widget _buildRow(String? shortcut) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: _hovered || _focused ? OmColors.surface4 : null,
            borderRadius: BorderRadius.circular(5),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: OmType.sans(size: 13, color: widget.color),
                ),
              ),
              if (shortcut != null)
                Text(
                  shortcut,
                  style: OmType.sans(size: 12.5, color: OmColors.fg2),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
