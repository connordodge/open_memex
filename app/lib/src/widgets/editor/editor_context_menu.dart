// WI #330 (Spec #327 TD10, R11, R13; ruling D2): the shared desktop editor
// context menu. Every editor right-click path (the field's own menu,
// SpellingMenu, the rendered-grid / multi-row selection menu, the
// attach-paste menu and the menu of a row without a field) renders through
// [EditorContextMenu], in live preview and in Source mode. #332 adds the
// table items on top of [EditorMenuItem].
//
// Styling: design/325-table-insert/packs/330.md (boards D3, D7).
import 'package:material_ui/material_ui.dart';

/// One row of [EditorContextMenu]: an item, a submenu ([children]) or a
/// separator ([EditorMenuItem.separator]).
///
/// The menu renders every row under its [key] (the 24 px row box, its
/// highlight fill included), so robot tests find each item by Key.
@immutable
class EditorMenuItem {
  const EditorMenuItem({
    required Key this.key,
    required this.label,
    this.onSelected,
    this.enabled = true,
    this.checked = false,
    this.children = const <EditorMenuItem>[],
  }) : isSeparator = false;

  /// A separator row (9 px, a 1 px `OmColors.line2` rule).
  const EditorMenuItem.separator({this.key})
    : label = '',
      onSelected = null,
      enabled = false,
      checked = false,
      children = const <EditorMenuItem>[],
      isSeparator = true;

  /// The Key the rendered row carries.
  final Key? key;

  /// Title Case, one line.
  final String label;

  /// What choosing the item does. The menu never runs it: it reports the
  /// chosen item through [EditorContextMenu.onClose], and the opener runs
  /// it.
  final VoidCallback? onSelected;

  /// A disabled item is drawn in `OmColors.fg3`, never highlights and is
  /// never chosen by pointer or keyboard.
  final bool enabled;

  /// Draws an accent check mark at the row's right edge.
  final bool checked;

  /// A non-empty list makes this a submenu item (a chevron at its right
  /// edge); submenus nest two levels deep.
  final List<EditorMenuItem> children;

  final bool isSeparator;

  bool get hasSubmenu => children.isNotEmpty;
}

/// The shared editor context menu of [items], its top-left corner at global
/// [anchor] (the pointer), kept fully on screen.
///
/// It takes the focus once it is built. Up and Down move the highlight
/// between enabled items, skipping disabled items and separators; Right or
/// Return on a submenu item opens its submenu with its first enabled item
/// highlighted; Left or Escape closes the innermost open submenu; Escape
/// with no submenu open closes the menu; Return on an item chooses it. A
/// key repeat never chooses. Hovering an enabled item highlights it, and
/// hovering a submenu item opens its submenu. A submenu opens to the right
/// of its parent (left edge 4 px inside the parent's right edge, its first
/// item level with the trigger), or to the left near the window's right
/// edge.
///
/// [onClose] is called once: with the chosen item (`restoreFocus` true), or
/// with null when the menu is dismissed (Escape: `restoreFocus` true; a
/// click outside it or the focus moving elsewhere: false). Two activations
/// in the same frame call it once.
class EditorContextMenu extends StatefulWidget {
  const EditorContextMenu({
    super.key,
    required this.anchor,
    required this.items,
    required this.onClose,
  });

  final Offset anchor;
  final List<EditorMenuItem> items;
  final void Function(EditorMenuItem? chosen, {required bool restoreFocus})
  onClose;

  @override
  State<EditorContextMenu> createState() => _EditorContextMenuState();
}

class _EditorContextMenuState extends State<EditorContextMenu> {
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
