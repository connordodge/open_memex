import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../db.dart';
import '../../state/canvas_actions.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';

/// The sidebar canvas row menu's panel (design pack 370, X1 / C3): two
/// 28 px rows in a 5 px pad.
const Size kCanvasRowMenuSize = Size(160, 66);

/// The gap between a right-clicked canvas row and its menu.
const double kCanvasRowMenuGap = 6;

/// What the canvas row menu picked.
enum CanvasRowMenuChoice { rename, delete }

/// Where the row menu of a row at [row], right-clicked at [pointer], goes in
/// a window of [window] (all in the same coordinates): its left edge at the
/// pointer, [kCanvasRowMenuGap] under the row. Past the right edge it flips
/// left (its right edge at the pointer); past the bottom it opens above the
/// row, [kCanvasRowMenuGap] over it. It never starts left of or above the
/// window.
Rect canvasRowMenuRect(Rect row, Offset pointer, Size window) {
  final size = kCanvasRowMenuSize;
  var left = pointer.dx;
  if (left + size.width > window.width) {
    left = math.max(0, pointer.dx - size.width);
  }
  var top = row.bottom + kCanvasRowMenuGap;
  if (top + size.height > window.height) {
    top = math.max(0, row.top - kCanvasRowMenuGap - size.height);
  }
  return Offset(left, top) & size;
}

/// Opens the canvas row menu (Key `canvas-row-menu`) for the row at [row],
/// right-clicked at [pointer] (both global). Resolves the picked item, or
/// null when it closes without one (Esc, a click outside).
Future<CanvasRowMenuChoice?> showCanvasRowMenu(
  BuildContext context, {
  required Rect row,
  required Offset pointer,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
  final rect = canvasRowMenuRect(
    Rect.fromPoints(
      overlay.globalToLocal(row.topLeft),
      overlay.globalToLocal(row.bottomRight),
    ),
    overlay.globalToLocal(pointer),
    overlay.size,
  );
  return showGeneralDialog<CanvasRowMenuChoice>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close menu',
    barrierColor: Colors.transparent,
    transitionDuration: Duration.zero,
    pageBuilder: (ctx, _, _) {
      void pick(CanvasRowMenuChoice? choice) => Navigator.of(ctx).pop(choice);
      return Stack(
        children: [
          Positioned.fromRect(
            rect: rect,
            child: Focus(
              autofocus: true,
              onKeyEvent: (_, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.escape) {
                  pick(null);
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: CanvasRowMenu(
                onRename: () => pick(CanvasRowMenuChoice.rename),
                onDelete: () => pick(CanvasRowMenuChoice.delete),
              ),
            ),
          ),
        ],
      );
    },
  );
}

/// The canvas row menu (X1 `Sidebar · right-click a canvas`, C3): `Rename…`
/// (Key `canvas-row-menu-rename`, fg0) then `Delete…` (Key
/// `canvas-row-menu-delete`, danger).
class CanvasRowMenu extends StatelessWidget {
  const CanvasRowMenu({
    super.key,
    required this.onRename,
    required this.onDelete,
  });

  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: Container(
        key: const Key('canvas-row-menu'),
        width: kCanvasRowMenuSize.width,
        height: kCanvasRowMenuSize.height,
        // The board's 5 px pad, measured from the outer edge of the border.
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
            _RowMenuItem(
              key: const Key('canvas-row-menu-rename'),
              label: 'Rename…',
              color: OmColors.fg0,
              onTap: onRename,
            ),
            _RowMenuItem(
              key: const Key('canvas-row-menu-delete'),
              label: 'Delete…',
              color: OmColors.danger,
              onTap: onDelete,
            ),
          ],
        ),
      ),
    );
  }
}

class _RowMenuItem extends StatefulWidget {
  const _RowMenuItem({
    super.key,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  State<_RowMenuItem> createState() => _RowMenuItemState();
}

class _RowMenuItemState extends State<_RowMenuItem> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return _KeyboardButton(
      onTap: widget.onTap,
      onFocusChange: (f) => setState(() => _focused = f),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            height: 28,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            alignment: Alignment.centerLeft,
            decoration: BoxDecoration(
              color: _hovered || _focused ? OmColors.surface4 : null,
              borderRadius: BorderRadius.circular(5),
            ),
            child: Text(
              widget.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: OmType.sans(size: 13, color: widget.color),
            ),
          ),
        ),
      ),
    );
  }
}

/// The keys that press a focused [_KeyboardButton]: Return, the numpad
/// Return and Space, with no modifier held.
const Map<ShortcutActivator, Intent> _kPressKeys = {
  SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
  SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
  SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
};

/// Makes [child] a keyboard button: focusable while [onTap] is set, pressed
/// by Return or Space while it has focus (the key then never reaches the
/// dialog's own Return binding), and announced as a button.
class _KeyboardButton extends StatelessWidget {
  const _KeyboardButton({
    required this.onTap,
    required this.onFocusChange,
    required this.child,
    this.autofocus = false,
  });

  final VoidCallback? onTap;
  final ValueChanged<bool> onFocusChange;
  final bool autofocus;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final onTap = this.onTap;
    // One merged node per button: the role, state, tap action and focus
    // flags sit on the node that carries the label, so a screen reader
    // announces the label as a button.
    return MergeSemantics(
      child: FocusableActionDetector(
        enabled: onTap != null,
        autofocus: autofocus,
        onFocusChange: onFocusChange,
        shortcuts: _kPressKeys,
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              onTap?.call();
              return null;
            },
          ),
        },
        child: Semantics(
          button: true,
          enabled: onTap != null,
          onTap: onTap,
          child: child,
        ),
      ),
    );
  }
}

/// `Rename…` from the sidebar: the rename dialog over [hostContext] (the
/// rail's), which renames [canvas] through `renameSidebarCanvas` and stays
/// open on an inline error.
Future<void> renameCanvasFromSidebar(
  BuildContext hostContext,
  CanvasRow canvas,
) async {
  final container = ProviderScope.containerOf(hostContext);
  await showDialog<void>(
    context: hostContext,
    builder: (_) => CanvasRenameDialog(
      title: canvas.title,
      onRename: (text) => renameSidebarCanvas(
        container,
        hostContext,
        canvas: canvas,
        title: text,
      ),
    ),
  );
}

/// `Delete…` from the sidebar: the delete confirm over [hostContext] (the
/// rail's); once it closes on Delete, `deleteSidebarCanvas` deletes
/// [canvas].
Future<void> deleteCanvasFromSidebar(
  BuildContext hostContext,
  CanvasRow canvas,
) async {
  final container = ProviderScope.containerOf(hostContext);
  final confirmed = await showDialog<bool>(
    context: hostContext,
    builder: (_) => CanvasDeleteDialog(title: canvas.title),
  );
  if (confirmed != true || !hostContext.mounted) return;
  await deleteSidebarCanvas(container, hostContext, canvas: canvas);
}

/// The dialog chrome both canvas dialogs share (pack 370): 400 wide,
/// surface2, 1 px line2, r10, content inset 23, in its own repaint boundary.
class _CanvasDialogFrame extends StatelessWidget {
  const _CanvasDialogFrame({
    required this.frameKey,
    required this.bottom,
    required this.child,
  });

  final Key frameKey;
  final double bottom;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Material(
        type: MaterialType.transparency,
        child: RepaintBoundary(
          child: Container(
            key: frameKey,
            width: 400,
            // 23 px from the outer edge, inside the 1 px border.
            padding: EdgeInsets.fromLTRB(22, 22, 22, bottom),
            decoration: BoxDecoration(
              color: OmColors.surface2,
              border: Border.all(color: OmColors.line2),
              borderRadius: BorderRadius.circular(10),
              boxShadow: const [
                BoxShadow(
                  color: OmColors.dialogShadow,
                  offset: Offset(0, 24),
                  blurRadius: 60,
                ),
              ],
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

TextStyle _dialogTitleStyle() =>
    OmType.sans(size: 16, weight: FontWeight.w600, height: 1.25);

/// A 30 px dialog button: [label] centred with 15 px sides. Return or Space
/// presses it while it has focus. [ring] draws the default button's focus
/// ring while it has focus; any other button shows its focus as a 1 px
/// accent outline.
class _DialogButton extends StatefulWidget {
  const _DialogButton({
    super.key,
    required this.label,
    required this.onTap,
    this.fill,
    this.border,
    this.autofocus = false,
    this.ring = false,
  });

  final Widget label;
  final VoidCallback? onTap;
  final Color? fill;
  final Color? border;
  final bool autofocus;
  final bool ring;

  @override
  State<_DialogButton> createState() => _DialogButtonState();
}

class _DialogButtonState extends State<_DialogButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final border = widget.border;
    return _KeyboardButton(
      onTap: widget.onTap,
      autofocus: widget.autofocus,
      onFocusChange: (f) => setState(() => _focused = f),
      child: MouseRegion(
        cursor: widget.onTap == null
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            height: 30,
            padding: EdgeInsets.symmetric(horizontal: border == null ? 15 : 14),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: widget.fill,
              border: border == null ? null : Border.all(color: border),
              borderRadius: BorderRadius.circular(6),
              boxShadow: widget.ring && _focused
                  ? const [
                      BoxShadow(color: OmColors.accent, spreadRadius: 4),
                      BoxShadow(color: OmColors.surface2, spreadRadius: 2),
                    ]
                  : null,
            ),
            // Drawn over the button, so the outline moves nothing.
            foregroundDecoration: !widget.ring && _focused
                ? BoxDecoration(
                    border: Border.all(color: OmColors.accent),
                    borderRadius: BorderRadius.circular(6),
                  )
                : null,
            child: widget.label,
          ),
        ),
      ),
    );
  }
}

/// The rename dialog (X1 `Rename…`, C5; Key `canvas-rename-dialog`): the
/// title `Rename canvas`, the field (Key `canvas-rename-field`) holding
/// [title] selected in full, and `Cancel` (`canvas-rename-cancel`) and
/// `Rename` (`canvas-rename-confirm`). Return renames (or presses the
/// button that has focus) and Esc cancels.
/// `Rename` is disabled while the trimmed text is empty or equals [title].
///
/// [onRename] gets the field's text and resolves the inline error to show
/// under the field (Key `canvas-rename-error`; the dialog stays open), or
/// null to close the dialog.
class CanvasRenameDialog extends StatefulWidget {
  const CanvasRenameDialog({
    super.key,
    required this.title,
    required this.onRename,
  });

  final String title;
  final Future<String?> Function(String text) onRename;

  @override
  State<CanvasRenameDialog> createState() => _CanvasRenameDialogState();
}

class _CanvasRenameDialogState extends State<CanvasRenameDialog> {
  late final _field = TextEditingController.fromValue(
    TextEditingValue(
      text: widget.title,
      selection: TextSelection(
        baseOffset: 0,
        extentOffset: widget.title.length,
      ),
    ),
  );
  String? _error;

  /// The text the [_error] answered; editing it away clears the error.
  String? _errorFor;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _field.addListener(_changed);
  }

  @override
  void dispose() {
    _field
      ..removeListener(_changed)
      ..dispose();
    super.dispose();
  }

  void _changed() => setState(() {
    if (_error != null && _field.text != _errorFor) _error = null;
  });

  bool get _canRename {
    final trimmed = _field.text.trim();
    return trimmed.isNotEmpty && trimmed != widget.title;
  }

  Future<void> _submit() async {
    if (_busy || !_canRename) return;
    final text = _field.text;
    setState(() => _busy = true);
    final error = await widget.onRename(text);
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _busy = false;
      _error = error;
      _errorFor = text;
    });
  }

  void _cancel() => Navigator.of(context).pop();

  @override
  Widget build(BuildContext context) {
    final enabled = _canRename && !_busy;
    final error = _error;
    return _CanvasDialogFrame(
      frameKey: const Key('canvas-rename-dialog'),
      bottom: 18,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.enter): _submit,
          const SingleActivator(LogicalKeyboardKey.numpadEnter): _submit,
          const SingleActivator(LogicalKeyboardKey.escape): _cancel,
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Rename canvas', style: _dialogTitleStyle()),
            const SizedBox(height: 12),
            Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(
                color: OmColors.surface1,
                border: Border.all(color: OmColors.accentSoft),
                borderRadius: BorderRadius.circular(6),
              ),
              child: TextField(
                key: const Key('canvas-rename-field'),
                controller: _field,
                autofocus: true,
                cursorColor: OmColors.accent,
                cursorWidth: 1.5,
                cursorHeight: 15,
                style: OmType.sans(size: 13.5, height: 1.3),
                decoration: const InputDecoration.collapsed(hintText: null),
              ),
            ),
            if (error != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                decoration: BoxDecoration(
                  color: OmColors.dangerBg,
                  border: Border.all(color: OmColors.dangerLine),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(
                  children: [
                    const Icon(
                      LucideIcons.triangleAlert,
                      size: 13,
                      color: OmColors.danger,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        error,
                        key: const Key('canvas-rename-error'),
                        style: OmType.sans(
                          size: 12.5,
                          height: 1.3,
                          color: OmColors.danger,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 18),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                _DialogButton(
                  key: const Key('canvas-rename-cancel'),
                  border: OmColors.line3,
                  onTap: _cancel,
                  label: Text('Cancel', style: OmType.sans(size: 13)),
                ),
                const SizedBox(width: 8),
                _DialogButton(
                  key: const Key('canvas-rename-confirm'),
                  fill: enabled
                      ? OmColors.accent
                      : OmColors.accent.withAlpha(102),
                  onTap: enabled ? _submit : null,
                  label: Text(
                    'Rename',
                    style: OmType.sans(size: 13, color: OmColors.accentFg),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The delete confirm (X1 `Delete… confirm`, C4; Key
/// `canvas-delete-dialog`): `Delete canvas “<title>”?`, its body, the hint
/// `default · ↵ esc`, `Cancel` (`canvas-delete-cancel`, the default, focused)
/// and `Delete ⌘⌫` (`canvas-delete-confirm`). Return and Esc cancel; ⌘⌫, a
/// click on Delete, or Return or Space once Tab has moved focus to Delete
/// deletes. Pops true to delete, false otherwise.
class CanvasDeleteDialog extends StatelessWidget {
  const CanvasDeleteDialog({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    void cancel() => Navigator.of(context).pop(false);
    void delete() => Navigator.of(context).pop(true);
    return _CanvasDialogFrame(
      frameKey: const Key('canvas-delete-dialog'),
      bottom: 19,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.enter): cancel,
          const SingleActivator(LogicalKeyboardKey.numpadEnter): cancel,
          const SingleActivator(LogicalKeyboardKey.escape): cancel,
          const SingleActivator(LogicalKeyboardKey.backspace, meta: true):
              delete,
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Delete canvas “$title”?', style: _dialogTitleStyle()),
            const SizedBox(height: 9),
            Text(
              'Its notes and links stay. This can’t be undone.',
              style: OmType.sans(size: 13, color: OmColors.fg1),
            ),
            const SizedBox(height: 18.5),
            Row(
              children: [
                Expanded(
                  // JetBrains Mono has no `↵`; the board draws it in a
                  // system face, here the app's sans.
                  child: Text.rich(
                    TextSpan(
                      style: OmType.mono(size: 10.5, color: OmColors.fg2),
                      children: [
                        const TextSpan(text: 'default · '),
                        TextSpan(
                          text: '↵',
                          style: OmType.sans(size: 10.5, color: OmColors.fg2),
                        ),
                        const TextSpan(text: ' esc'),
                      ],
                    ),
                  ),
                ),
                _DialogButton(
                  key: const Key('canvas-delete-cancel'),
                  fill: OmColors.surface4,
                  border: OmColors.line3,
                  autofocus: true,
                  ring: true,
                  onTap: cancel,
                  label: Text('Cancel', style: OmType.sans(size: 13)),
                ),
                const SizedBox(width: 8),
                _DialogButton(
                  key: const Key('canvas-delete-confirm'),
                  fill: OmColors.dangerBg,
                  border: OmColors.dangerLine,
                  onTap: delete,
                  label: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Delete',
                        style: OmType.sans(size: 13, color: OmColors.danger),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '⌘⌫',
                        style: OmType.sans(size: 12, color: OmColors.danger),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
