// The node menu (Spec #349 R30; board D4; pack 360 "Node menu"; WI #360),
// Key `mind-map-node-menu` on the 232 x 270 popover: right-clicking a node
// selects it and opens it at the pointer, in three groups with printed
// shortcuts. It flips left when opening to the right would cross the
// window's right edge, and up near the bottom. Link… and Turn into note
// call hooks #362 wires; until then they are disabled.

import 'dart:math' as math;

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/colors.dart';
import '../../theme/typography.dart';
import 'mind_map_glyph.dart';

/// The popover's size (pack 360).
const kMindMapNodeMenuSize = Size(232, 270);

/// Where the popover's top-left goes for a right-click at [pointer] in a
/// window of [window] size: the pointer + (0, 5), flipped left (its right
/// edge at the pointer) when it would cross the right edge, and up (its
/// bottom at the pointer) when it would cross the bottom.
Offset mindMapNodeMenuOrigin(Offset pointer, Size window) {
  const size = kMindMapNodeMenuSize;
  final left = pointer.dx + size.width > window.width
      ? pointer.dx - size.width
      : pointer.dx;
  final top = pointer.dy + 5 + size.height > window.height
      ? pointer.dy - size.height
      : pointer.dy + 5;
  return Offset(math.max(0, left), math.max(0, top));
}

/// One row of the menu.
class MindMapNodeMenuItem {
  const MindMapNodeMenuItem({
    required this.icon,
    required this.label,
    this.shortcut,
    this.onTap,
    this.destructive = false,
  });

  final IconData icon;
  final String label;
  final String? shortcut;

  /// Null disables the row (fg3).
  final VoidCallback? onTap;
  final bool destructive;
}

/// The menu's rows for a node (R30, D4). Null callbacks disable rows: the
/// caller disables Add sibling, Task, Link…, Turn into note and Delete on
/// the central node. [folded]: the row reads `Unfold`; [task]: `Remove
/// task`.
List<List<MindMapNodeMenuItem>> mindMapNodeMenuGroups({
  required VoidCallback? onAddChild,
  required VoidCallback? onAddSibling,
  required VoidCallback? onEdit,
  required VoidCallback? onFold,
  required VoidCallback? onTask,
  required VoidCallback? onLink,
  required VoidCallback? onTurnIntoNote,
  required VoidCallback? onDelete,
  bool folded = false,
  bool task = false,
}) => [
  [
    MindMapNodeMenuItem(
      icon: LucideIcons.cornerDownRight,
      label: 'Add child',
      shortcut: '⇥',
      onTap: onAddChild,
    ),
    MindMapNodeMenuItem(
      icon: LucideIcons.arrowDown,
      label: 'Add sibling',
      shortcut: '⏎',
      onTap: onAddSibling,
    ),
    MindMapNodeMenuItem(
      icon: LucideIcons.pencil,
      label: 'Edit',
      shortcut: '⌘⏎',
      onTap: onEdit,
    ),
  ],
  [
    MindMapNodeMenuItem(
      icon: LucideIcons.chevronsDownUp,
      label: folded ? 'Unfold' : 'Fold',
      shortcut: '⌥.',
      onTap: onFold,
    ),
    MindMapNodeMenuItem(
      icon: LucideIcons.square,
      label: task ? 'Remove task' : 'Task',
      shortcut: '⇧⌘T',
      onTap: onTask,
    ),
    MindMapNodeMenuItem(
      icon: LucideIcons.link,
      label: 'Link…',
      shortcut: '⌘L',
      onTap: onLink,
    ),
    MindMapNodeMenuItem(
      icon: LucideIcons.filePlus,
      label: 'Turn into note',
      onTap: onTurnIntoNote,
    ),
  ],
  [
    MindMapNodeMenuItem(
      icon: LucideIcons.trash2,
      label: 'Delete',
      shortcut: '⌫',
      onTap: onDelete,
      destructive: true,
    ),
  ],
];

/// The popover: surface3, 1 line3, r9, shadow `0 16 36 #00000099`, pad 6;
/// rows 30 high, groups split by a 1 px line2 rule (208 wide) with 4 above
/// and below. The hovered row (the first while none is) fills surface4.
class MindMapNodeMenu extends StatefulWidget {
  const MindMapNodeMenu({super.key, required this.groups});

  final List<List<MindMapNodeMenuItem>> groups;

  @override
  State<MindMapNodeMenu> createState() => _MindMapNodeMenuState();
}

class _MindMapNodeMenuState extends State<MindMapNodeMenu> {
  int? _hovered;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    var index = 0;
    for (var g = 0; g < widget.groups.length; g++) {
      if (g > 0) {
        rows.add(
          Container(
            height: 1,
            margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 5),
            color: OmColors.line2,
          ),
        );
      }
      for (final item in widget.groups[g]) {
        final i = index++;
        rows.add(
          _Row(
            item: item,
            highlighted: (_hovered ?? 0) == i,
            onHover: (on) => setState(
              () => _hovered = on ? i : (_hovered == i ? null : _hovered),
            ),
          ),
        );
      }
    }
    return Container(
      key: const Key('mind-map-node-menu'),
      width: kMindMapNodeMenuSize.width,
      height: kMindMapNodeMenuSize.height,
      // Pad 6 from the outer edge, its 1 px border included.
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: OmColors.surface3,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: OmColors.line3),
        boxShadow: const [
          BoxShadow(
            color: OmColors.dialogShadow,
            offset: Offset(0, 16),
            blurRadius: 36,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: rows,
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.item,
    required this.highlighted,
    required this.onHover,
  });

  final MindMapNodeMenuItem item;
  final bool highlighted;
  final ValueChanged<bool> onHover;

  @override
  Widget build(BuildContext context) {
    final enabled = item.onTap != null;
    final labelColor = !enabled
        ? OmColors.fg3
        : item.destructive
        ? OmColors.danger
        : OmColors.fg0;
    final glyphColor = !enabled
        ? OmColors.fg3
        : item.destructive
        ? OmColors.danger
        : OmColors.fg1;
    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      label: item.label,
      excludeSemantics: true,
      onTap: item.onTap,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        onEnter: (_) => onHover(true),
        onExit: (_) => onHover(false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: item.onTap,
          child: Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: highlighted && enabled ? OmColors.surface4 : null,
              borderRadius: BorderRadius.circular(5),
            ),
            child: Row(
              children: [
                MindMapGlyph(item.icon, color: glyphColor),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: OmType.sans(
                      size: 13,
                      height: 1.2,
                      color: labelColor,
                    ),
                  ),
                ),
                if (item.shortcut != null)
                  Text(
                    item.shortcut!,
                    style: OmType.sans(
                      size: 12.5,
                      height: 1.2,
                      color: enabled ? OmColors.fg2 : OmColors.fg3,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
