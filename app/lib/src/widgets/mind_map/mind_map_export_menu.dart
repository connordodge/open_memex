// The Map view's Export button and menu (Spec #349 R56-R59; board D3-20;
// packs 359, 377; WI #377): `Export as PNG…` and `Export as PDF…` run
// `exportMindMap`, and the outcome shows in the desktop snackbar.

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../mind_map/mind_map_export.dart' show mindMapExportFileName;
import '../../state/file_revealer.dart';
import '../../state/mind_map_export.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import 'mind_map_glyph.dart';
import 'mind_map_pressable.dart';

/// The menu's size (pack 377).
const kMindMapExportMenuSize = Size(292, 106);

/// The menu's top-right corner from the button's bottom-right (pack 377: 4
/// below, right-aligned +3).
const _menuOffset = Offset(3, 4);

/// The Export button (Key `mind-map-export-button`; pack 359: 28×28, r6,
/// 1 line2, Lucide `share`). It opens the Export menu (Key
/// `mind-map-export-menu`) under it.
class MindMapExportButton extends ConsumerStatefulWidget {
  const MindMapExportButton({
    super.key,
    required this.noteId,
    required this.title,
  });

  /// The map note to export.
  final String noteId;

  /// The map's title (the export file name).
  final String title;

  @override
  ConsumerState<MindMapExportButton> createState() =>
      _MindMapExportButtonState();
}

class _MindMapExportButtonState extends ConsumerState<MindMapExportButton> {
  final _menu = OverlayPortalController();
  final _link = LayerLink();
  final _menuFocus = FocusNode(debugLabel: 'mind-map-export-menu');
  FocusNode? _returnFocus;

  @override
  void dispose() {
    _menuFocus.dispose();
    super.dispose();
  }

  void _toggle() => _menu.isShowing ? _close() : _open();

  void _open() {
    _returnFocus = FocusManager.instance.primaryFocus;
    setState(_menu.show);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _menu.isShowing) _menuFocus.requestFocus();
    });
  }

  void _close() {
    if (!_menu.isShowing) return;
    final hadFocus = _menuFocus.hasFocus;
    setState(_menu.hide);
    final back = _returnFocus;
    _returnFocus = null;
    if (hadFocus && back != null && back.context != null) back.requestFocus();
  }

  Future<void> _export(MapExportFormat format) async {
    _close();
    final messenger = ScaffoldMessenger.maybeOf(context);
    final revealer = ref.read(fileRevealerProvider);
    final outcome = await exportMindMap(
      context,
      noteId: widget.noteId,
      format: format,
    );
    if (messenger == null || !messenger.mounted) return;
    switch (outcome) {
      case MapExportExported(:final path):
        final name = path == null
            ? mindMapExportFileName(widget.title, format)
            : p.basename(path);
        messenger.showSnackBar(
          SnackBar(
            content: Text('Exported $name'),
            action: path == null
                ? null
                : SnackBarAction(
                    label: 'Show in Finder',
                    textColor: OmColors.info,
                    onPressed: () => revealer.reveal(path),
                  ),
          ),
        );
      case MapExportFailed():
        messenger.showSnackBar(
          SnackBar(content: Text(mapExportFailureText(outcome))),
        );
      case MapExportCancelled():
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final open = _menu.isShowing;
    return OverlayPortal(
      controller: _menu,
      overlayChildBuilder: _overlay,
      child: CompositedTransformTarget(
        link: _link,
        child: Semantics(
          key: const Key('mind-map-export-button'),
          container: true,
          button: true,
          label: 'Export',
          onTap: _toggle,
          child: MindMapPressable(
            onTap: _toggle,
            child: Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: open ? OmColors.surface4 : null,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: open ? OmColors.accentSoft : OmColors.line2,
                ),
              ),
              child: const MindMapGlyph(LucideIcons.share, color: OmColors.fg1),
            ),
          ),
        ),
      ),
    );
  }

  Widget _overlay(BuildContext context) => Stack(
    children: [
      // A press anywhere outside the menu closes it (and does nothing else).
      Positioned.fill(
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (_) => _close(),
        ),
      ),
      CompositedTransformFollower(
        link: _link,
        showWhenUnlinked: false,
        targetAnchor: Alignment.bottomRight,
        followerAnchor: Alignment.topRight,
        offset: _menuOffset,
        child: RepaintBoundary(
          child: MindMapExportMenu(
            focusNode: _menuFocus,
            onChoose: _export,
            onDismiss: _close,
          ),
        ),
      ),
    ],
  );
}

/// The Export menu (D3-20): surface3, 1 line3, r9, shadow
/// `0 16 36 #00000099`, pad 6; two rows 47 high. The hovered row (the first
/// while none is) fills surface4.
///
/// While [focusNode] has focus, ArrowDown and ArrowUp move the highlight,
/// Enter, numpad Enter or Space chooses the highlighted row, and Escape
/// calls [onDismiss] (Spec #349 R89: every Map view control works from the
/// keyboard).
class MindMapExportMenu extends StatefulWidget {
  const MindMapExportMenu({
    super.key,
    required this.onChoose,
    this.focusNode,
    this.onDismiss,
  });

  final ValueChanged<MapExportFormat> onChoose;

  /// The menu's keyboard focus (the caller requests it when the menu opens).
  final FocusNode? focusNode;

  /// Escape: close the menu without choosing.
  final VoidCallback? onDismiss;

  @override
  State<MindMapExportMenu> createState() => _MindMapExportMenuState();
}

class _MindMapExportMenuState extends State<MindMapExportMenu> {
  int? _hovered;

  static const _rows = [
    (
      key: Key('mind-map-export-png'),
      format: MapExportFormat.png,
      icon: LucideIcons.image,
      label: 'Export as PNG…',
      detail: '2× · as shown, folds included',
    ),
    (
      key: Key('mind-map-export-pdf'),
      format: MapExportFormat.pdf,
      icon: LucideIcons.fileText,
      label: 'Export as PDF…',
      detail: 'one page, sized to the map',
    ),
  ];

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final current = _hovered ?? 0;
    if (key == LogicalKeyboardKey.arrowDown) {
      setState(() => _hovered = (current + 1) % _rows.length);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      setState(() => _hovered = (current - 1 + _rows.length) % _rows.length);
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space) {
      widget.onChoose(_rows[current].format);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape && widget.onDismiss != null) {
      widget.onDismiss!();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) =>
      Focus(focusNode: widget.focusNode, onKeyEvent: _onKey, child: _menu());

  Widget _menu() => Container(
    key: const Key('mind-map-export-menu'),
    width: kMindMapExportMenuSize.width,
    height: kMindMapExportMenuSize.height,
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
      children: [
        for (var i = 0; i < _rows.length; i++)
          _ExportRow(
            key: _rows[i].key,
            icon: _rows[i].icon,
            label: _rows[i].label,
            detail: _rows[i].detail,
            highlighted: (_hovered ?? 0) == i,
            onHover: (on) => setState(
              () => _hovered = on ? i : (_hovered == i ? null : _hovered),
            ),
            onTap: () => widget.onChoose(_rows[i].format),
          ),
      ],
    ),
  );
}

/// One row: 47 high, r5, a 15 px glyph at x10, the label (Inter Tight 13
/// fg0) at x35 y7 and the detail (Inter Tight 12 fg2) at y25. One button in
/// the semantics tree, with no children.
class _ExportRow extends StatelessWidget {
  const _ExportRow({
    super.key,
    required this.icon,
    required this.label,
    required this.detail,
    required this.highlighted,
    required this.onHover,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String detail;
  final bool highlighted;
  final ValueChanged<bool> onHover;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    label: label,
    hint: detail,
    excludeSemantics: true,
    onTap: onTap,
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => onHover(true),
      onExit: (_) => onHover(false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: onTap,
        child: Container(
          height: 47,
          decoration: BoxDecoration(
            color: highlighted ? OmColors.surface4 : null,
            borderRadius: BorderRadius.circular(5),
          ),
          child: Stack(
            children: [
              Positioned(
                left: 10,
                // Board D3-20: the glyph's ink starts 2 below the label's.
                top: 9,
                child: MindMapGlyph(icon, size: 15, color: OmColors.fg1),
              ),
              Positioned(
                left: 35,
                top: 7,
                right: 10,
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: OmType.sans(
                    size: 13,
                    height: 1.2,
                    color: OmColors.fg0,
                  ),
                ),
              ),
              Positioned(
                left: 35,
                top: 25,
                right: 10,
                child: Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: OmType.sans(
                    size: 12,
                    height: 1.2,
                    color: OmColors.fg2,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
