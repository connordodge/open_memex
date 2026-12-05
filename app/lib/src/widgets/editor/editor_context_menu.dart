// WI #330 (Spec #327 TD10, R11, R13; ruling D2): the shared desktop editor
// context menu. Every editor right-click path (the field's own menu,
// SpellingMenu, the rendered-grid / multi-row selection menu, the
// attach-paste menu and the menu of a row without a field) renders through
// [EditorContextMenu], in live preview and in Source mode. #332 adds the
// table items on top of [EditorMenuItem].
//
// Styling: design/325-table-insert/packs/330.md (boards D3, D7).
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/colors.dart';
import '../../theme/typography.dart';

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
/// It takes the focus once it is built ([takesFocus]); either way its keys
/// reach it before the focused widget while it shows (an early key handler
/// of the focus manager). Up and Down move the highlight
/// between enabled items, skipping disabled items and separators and
/// wrapping at the ends (a key repeat moves it too); with nothing
/// highlighted, Down reaches the first enabled item and Up the last. Right
/// or Return on a submenu item opens its submenu with its first enabled
/// item highlighted; Left or Escape closes the innermost open submenu;
/// Escape with no submenu open closes the menu; Return on an item chooses
/// it, and with nothing highlighted closes the menu as Escape does. A key
/// repeat never opens, closes or chooses. Hovering an enabled item
/// highlights it, and hovering a submenu item opens its submenu. A submenu
/// opens to the right of its parent (left edge 4 px inside the parent's
/// right edge, its first item level with the trigger), or to the left near
/// the window's right edge.
///
/// [onClose] is called once: with the chosen item (`restoreFocus` true), or
/// with null when the menu is dismissed (Escape: `restoreFocus` true; a
/// click outside it or, with [takesFocus], the focus moving elsewhere:
/// false). Two activations in the same frame call it once. A click on the
/// menu counts as inside the text fields' tap region, so a focused field
/// keeps its focus.
///
/// Each panel is at least [minWidth] wide and grows to its widest row, up
/// to [maxWidth]; an enabled label stays on one line (cut with an ellipsis
/// past [maxWidth]) and a disabled one wraps to [disabledMaxLines] lines.
/// Rows are at least 24 px tall and grow with the text scale.
class EditorContextMenu extends StatefulWidget {
  const EditorContextMenu({
    super.key,
    required this.anchor,
    required this.items,
    required this.onClose,
    this.minWidth = 130,
    this.maxWidth = double.infinity,
    this.disabledMaxLines = 1,
    this.takesFocus = true,
  });

  final Offset anchor;
  final List<EditorMenuItem> items;
  final void Function(EditorMenuItem? chosen, {required bool restoreFocus})
  onClose;

  /// The narrowest a panel draws (its border included).
  final double minWidth;

  /// The widest a panel draws (its border included).
  final double maxWidth;

  /// The most lines a disabled item's label wraps to.
  final int disabledMaxLines;

  /// Whether the menu takes the focus after its first frame (SpellingMenu).
  /// False leaves the focus where it was: a text field keeps its focus,
  /// selection overlay and caret, as it did under its own toolbar. Such a
  /// menu still takes its keys ahead of the focused widget, so its opener
  /// closes it when the focus leaves the widget that held it.
  final bool takesFocus;

  @override
  State<EditorContextMenu> createState() => _EditorContextMenuState();
}

/// A panel's rows sit this far inside its top edge (border 1 + padding 4).
const double _kPanelTop = 5;

/// A panel's rows sit this far inside its left and right edges.
const double _kRowInset = 4;

/// One open panel: the root menu or an open submenu.
class _Level {
  _Level(this.items, [this.highlight]);

  final List<EditorMenuItem> items;

  /// The highlighted item (an index into [items]), or null.
  int? highlight;
}

class _EditorContextMenuState extends State<EditorContextMenu> {
  final _focus = FocusNode(debugLabel: 'editor-context-menu');

  /// The open panels: the root menu, then each open submenu.
  late List<_Level> _levels = [_Level(widget.items)];

  /// Set by the first activation or dismissal: nothing runs after it.
  bool _closed = false;

  /// Each open panel's box, by depth.
  final _panelKeys = <GlobalKey>[];

  /// The row box of each submenu item, by depth and index, where its
  /// submenu lines up (by position: the same item may show twice).
  final _triggerKeys = <(int, int), GlobalKey>{};

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_onKey);
    if (widget.takesFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_closed) _focus.requestFocus();
      });
    }
  }

  @override
  void didUpdateWidget(EditorContextMenu old) {
    super.didUpdateWidget(old);
    if (identical(old.items, widget.items)) return;
    // New items (the opener showed the menu again in place): the root
    // keeps the highlighted item when it is still there.
    final root = _levels.first;
    final was = switch (root.highlight) {
      final i? when i < root.items.length => root.items[i].key,
      _ => null,
    };
    final at = was == null
        ? -1
        : widget.items.indexWhere((e) => e.enabled && e.key == was);
    _levels = [_Level(widget.items, at < 0 ? null : at)];
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    _focus.dispose();
    super.dispose();
  }

  void _close(EditorMenuItem? chosen, {required bool restoreFocus}) {
    if (_closed) return;
    _closed = true;
    widget.onClose(chosen, restoreFocus: restoreFocus);
  }

  /// The first enabled item of [items], or null.
  static int? _first(List<EditorMenuItem> items) {
    final i = items.indexWhere((e) => e.enabled);
    return i < 0 ? null : i;
  }

  /// The next enabled item of [level] from its highlight in direction
  /// [step] (1 or -1), wrapping; null when no item is enabled.
  static int? _next(_Level level, int step) {
    final items = level.items;
    final n = items.length;
    var i = level.highlight ?? (step > 0 ? -1 : n);
    for (var tried = 0; tried < n; tried++) {
      i = (i + step) % n;
      if (items[i].enabled) return i;
    }
    return null;
  }

  /// Opens the submenu of item [index] at [depth], closing any deeper
  /// panel. [highlightFirst] highlights its first enabled item.
  void _open(int depth, int index, {required bool highlightFirst}) {
    final level = _levels[depth];
    final children = level.items[index].children;
    setState(() {
      if (_levels.length > depth + 1 && level.highlight == index) {
        // Already open: keep it, and its own open submenu.
        final sub = _levels[depth + 1];
        if (highlightFirst && sub.highlight == null) {
          sub.highlight = _first(children);
        }
        return;
      }
      _levels.removeRange(depth + 1, _levels.length);
      level.highlight = index;
      _levels.add(_Level(children, highlightFirst ? _first(children) : null));
    });
  }

  /// Closes the innermost open submenu; its trigger stays highlighted.
  void _pop() => setState(() => _levels.removeLast());

  /// A click (or the keyboard: [keyboard]) on item [index] at [depth]: a
  /// submenu item opens its submenu, any other enabled item is chosen.
  void _activate(int depth, int index, {required bool keyboard}) {
    if (_closed || depth >= _levels.length) return;
    final item = _levels[depth].items[index];
    if (!item.enabled) return;
    if (item.hasSubmenu) {
      _open(depth, index, highlightFirst: keyboard);
    } else {
      _close(item, restoreFocus: true);
    }
  }

  KeyEventResult _onKey(KeyEvent event) {
    final key = event.logicalKey;
    final isEnter =
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter;
    final isVertical =
        key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown;
    final ours =
        isEnter ||
        isVertical ||
        key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.escape;
    if (!ours) return KeyEventResult.ignored;
    if (event is KeyUpEvent || _closed) return KeyEventResult.handled;
    final depth = _levels.length - 1;
    final level = _levels[depth];
    if (isVertical) {
      final next = _next(level, key == LogicalKeyboardKey.arrowDown ? 1 : -1);
      if (next != null) setState(() => level.highlight = next);
      return KeyEventResult.handled;
    }
    // A held key (from before the menu opened, or after an activation)
    // never opens, closes or chooses.
    if (event is! KeyDownEvent) return KeyEventResult.handled;
    final highlight = level.highlight;
    if (isEnter) {
      if (highlight == null) {
        _close(null, restoreFocus: true);
      } else {
        _activate(depth, highlight, keyboard: true);
      }
    } else if (key == LogicalKeyboardKey.arrowRight) {
      if (highlight != null && level.items[highlight].hasSubmenu) {
        _activate(depth, highlight, keyboard: true);
      }
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      if (depth > 0) _pop();
    } else if (depth > 0) {
      _pop();
    } else {
      _close(null, restoreFocus: true);
    }
    return KeyEventResult.handled;
  }

  /// The pointer went into ([inside]) or out of item [index] at [depth].
  void _hover(int depth, int index, {required bool inside}) {
    if (_closed || depth >= _levels.length) return;
    final level = _levels[depth];
    if (index >= level.items.length) return;
    final item = level.items[index];
    if (!inside) {
      // A submenu item keeps its highlight while its submenu is open.
      if (level.highlight == index && _levels.length == depth + 1) {
        setState(() => level.highlight = null);
      }
      return;
    }
    if (item.enabled && item.hasSubmenu) {
      _open(depth, index, highlightFirst: false);
      return;
    }
    final next = item.enabled ? index : null;
    if (next == level.highlight && _levels.length == depth + 1) return;
    setState(() {
      _levels.removeRange(depth + 1, _levels.length);
      level.highlight = next;
    });
  }

  GlobalKey _panelKey(int depth) {
    while (_panelKeys.length <= depth) {
      _panelKeys.add(GlobalKey(debugLabel: 'editor-menu-panel'));
    }
    return _panelKeys[depth];
  }

  GlobalKey _triggerKey(int depth, int index) =>
      _triggerKeys[(depth, index)] ??= GlobalKey(
        debugLabel: 'editor-menu-trigger',
      );

  RenderBox? _box(GlobalKey key) {
    final box = key.currentContext?.findRenderObject();
    return box is RenderBox && box.attached && box.hasSize ? box : null;
  }

  /// The top of the trigger of the submenu at [depth] + 1, in the panel at
  /// [depth]; null when either is not laid out.
  double? _triggerTop(int depth) {
    if (depth >= _levels.length) return null;
    final level = _levels[depth];
    final i = level.highlight;
    if (i == null || i >= level.items.length) return null;
    final panel = _box(_panelKey(depth));
    final trigger = _box(_triggerKey(depth, i));
    if (panel == null || trigger == null) return null;
    return trigger.localToGlobal(Offset.zero, ancestor: panel).dy;
  }

  Widget _row(int depth, int index, EditorMenuItem item) {
    if (item.isSeparator) {
      return SizedBox(
        key: item.key,
        height: 9,
        child: Center(child: Container(height: 1, color: OmColors.line2)),
      );
    }
    final enabled = item.enabled;
    final highlighted = enabled && _levels[depth].highlight == index;
    void tap() => _activate(depth, index, keyboard: false);
    final label = Text(
      item.label,
      maxLines: enabled ? 1 : widget.disabledMaxLines,
      overflow: TextOverflow.ellipsis,
      style: OmType.sans(
        size: 13,
        height: 1.2,
        color: enabled ? OmColors.fg0 : OmColors.fg3,
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: _kRowInset - 1),
      child: Semantics(
        key: item.key,
        container: true,
        button: true,
        enabled: enabled,
        checked: item.checked ? true : null,
        label: item.label,
        onTap: enabled ? tap : null,
        excludeSemantics: true,
        child: MouseRegion(
          key: item.hasSubmenu ? _triggerKey(depth, index) : null,
          onEnter: (_) => _hover(depth, index, inside: true),
          onExit: (_) => _hover(depth, index, inside: false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: enabled ? tap : null,
            // At least 24 px tall, growing with the text scale.
            child: Container(
              constraints: const BoxConstraints(minHeight: 24),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
              alignment: Alignment.centerLeft,
              decoration: highlighted
                  ? BoxDecoration(
                      color: OmColors.surface5,
                      borderRadius: BorderRadius.circular(4),
                    )
                  : null,
              child: Row(
                children: [
                  Expanded(child: label),
                  if (item.checked) ...[
                    const SizedBox(width: 6),
                    const Icon(
                      LucideIcons.check,
                      size: 12,
                      color: OmColors.accent,
                    ),
                  ],
                  if (item.hasSubmenu) ...[
                    const SizedBox(width: 6),
                    Icon(
                      LucideIcons.chevronRight,
                      size: 12,
                      color: !enabled
                          ? OmColors.fg3
                          : highlighted
                          ? OmColors.fg0
                          : OmColors.fg2,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _panel(int depth) {
    final items = _levels[depth].items;
    void outside(PointerDownEvent _) => _close(null, restoreFocus: false);
    // Inside the text fields' group too: a click on the menu leaves a
    // focused field focused. A menu that leaves the focus in a field (as
    // the toolbar it replaces did) closes on a click outside that whole
    // group; one that takes the focus on a click outside its panels.
    return TextFieldTapRegion(
      key: _panelKey(depth),
      onTapOutside: widget.takesFocus ? null : outside,
      child: TapRegion(
        groupId: this,
        onTapOutside: widget.takesFocus ? outside : null,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: widget.minWidth,
            maxWidth: widget.maxWidth,
          ),
          child: IntrinsicWidth(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: OmColors.surface3,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: OmColors.line3),
                boxShadow: const [
                  BoxShadow(
                    color: OmColors.menuShadow,
                    offset: Offset(0, 10),
                    blurRadius: 28,
                  ),
                ],
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 1,
                  vertical: _kPanelTop,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, item) in items.indexed) _row(depth, i, item),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // The overlay has no Material above it: the labels' whole style comes
    // from here (no fallback underline).
    final menu = DefaultTextStyle(
      style: OmType.sans(size: 13, height: 1.2),
      child: CustomMultiChildLayout(
        delegate: _MenuLayout(
          anchor: widget.anchor,
          depth: _levels.length,
          triggerTop: _triggerTop,
        ),
        children: [
          for (var d = 0; d < _levels.length; d++)
            LayoutId(id: d, child: _panel(d)),
        ],
      ),
    );
    if (!widget.takesFocus) return menu;
    return Focus(
      focusNode: _focus,
      onFocusChange: (focused) {
        if (!focused) _close(null, restoreFocus: false);
      },
      child: menu,
    );
  }
}

/// Places the root panel with its top-left corner at [anchor] and each open
/// submenu beside its parent, every panel kept inside the window.
class _MenuLayout extends MultiChildLayoutDelegate {
  _MenuLayout({
    required this.anchor,
    required this.depth,
    required this.triggerTop,
  });

  final Offset anchor;

  /// How many panels are open.
  final int depth;

  /// The top of the trigger row of the submenu at depth `d + 1`, in the
  /// panel at depth `d`.
  final double? Function(int d) triggerTop;

  @override
  void performLayout(Size size) {
    Rect? parent;
    var leftward = false;
    for (var d = 0; d < depth; d++) {
      if (!hasChild(d)) break;
      final s = layoutChild(d, BoxConstraints.loose(size));
      var at = anchor;
      if (parent != null) {
        final top = parent.top + (triggerTop(d - 1) ?? 0) - _kPanelTop;
        final right = parent.right - _kRowInset;
        final left = parent.left + _kRowInset - s.width;
        final fitsRight = right + s.width <= size.width;
        final fitsLeft = left >= 0;
        // A submenu keeps its parent's side while it fits there.
        leftward = leftward ? fitsLeft || !fitsRight : !fitsRight && fitsLeft;
        at = Offset(leftward ? left : right, top);
      }
      final x = math.max(0.0, math.min(at.dx, size.width - s.width));
      final y = math.max(0.0, math.min(at.dy, size.height - s.height));
      positionChild(d, Offset(x, y));
      parent = Offset(x, y) & s;
    }
  }

  @override
  bool shouldRelayout(_MenuLayout old) => true;
}

// ------------------------------------------------------------- opening

/// The [ContextMenuButtonType] part of an item's Key.
String _typeKey(ContextMenuButtonType type) => switch (type) {
  ContextMenuButtonType.cut => 'cut',
  ContextMenuButtonType.copy => 'copy',
  ContextMenuButtonType.paste => 'paste',
  ContextMenuButtonType.selectAll => 'select-all',
  ContextMenuButtonType.delete => 'delete',
  ContextMenuButtonType.lookUp => 'look-up',
  ContextMenuButtonType.searchWeb => 'search-web',
  ContextMenuButtonType.share => 'share',
  ContextMenuButtonType.liveTextInput => 'live-text-input',
  ContextMenuButtonType.custom => 'custom',
};

/// [buttons] (a text field's context menu items) as editor menu items, in
/// their order, labelled as the platform's text selection toolbar labels
/// them (`AdaptiveTextSelectionToolbar.getButtonLabel` from [context]),
/// under the Keys `editor-menu-cut`, `-copy`, `-paste`, `-select-all`
/// (and `-<type>` for any other type). A button without `onPressed` is a
/// disabled item.
List<EditorMenuItem> editorMenuItemsOf(
  BuildContext context,
  List<ContextMenuButtonItem> buttons,
) => [
  for (final (i, b) in buttons.indexed)
    EditorMenuItem(
      key: Key(
        b.type == ContextMenuButtonType.custom
            ? 'editor-menu-custom-$i'
            : 'editor-menu-${_typeKey(b.type)}',
      ),
      label: AdaptiveTextSelectionToolbar.getButtonLabel(context, b),
      onSelected: b.onPressed,
      enabled: b.onPressed != null,
    ),
];

/// The shared editor context menu of [buttons] (a text field's context menu
/// items, as [editorMenuItemsOf] maps them) at global [anchor], in place of
/// the text selection toolbar an editor path showed before (WI #330). It
/// leaves the focus where it is. Closing it calls [hide] (which removes
/// it), then runs the chosen item's action.
///
/// [leading] (WI #332: the table items) comes first, then a separator, then
/// the buttons' items.
EditorContextMenu editorButtonsMenu(
  BuildContext context, {
  required Offset anchor,
  required List<ContextMenuButtonItem> buttons,
  required VoidCallback hide,
  List<EditorMenuItem> leading = const [],
}) => EditorContextMenu(
  anchor: anchor,
  items: [
    ...leading,
    if (leading.isNotEmpty && buttons.isNotEmpty)
      const EditorMenuItem.separator(),
    ...editorMenuItemsOf(context, buttons),
  ],
  takesFocus: false,
  onClose: (chosen, {required restoreFocus}) {
    hide();
    chosen?.onSelected?.call();
  },
);
