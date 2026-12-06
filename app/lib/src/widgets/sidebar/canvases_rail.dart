import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../db.dart';
import '../../state/tabs_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import 'canvas_row_menu.dart';

/// The sidebar's canvas list (Key `canvases-rail`, one `canvas-row-<id>` row
/// per canvas, 26 px a row, at most six rows tall before it scrolls), or a
/// "no canvases yet." line when [canvases] is empty. Tapping a row opens or
/// focuses that canvas's tab; right-clicking it opens the row menu
/// (`Rename…`, `Delete…`; canvas_row_menu.dart) and opens no tab.
class CanvasesRail extends ConsumerWidget {
  const CanvasesRail({super.key, required this.canvases, this.activeCanvasId});
  final List<CanvasRow> canvases;

  /// The canvas whose row is highlighted, if any.
  final String? activeCanvasId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (canvases.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 6, 20, 12),
        child: Text(
          'no canvases yet.',
          style: OmType.mono(size: 11, color: OmColors.fg3),
        ),
      );
    }
    return SizedBox(
      key: const Key('canvases-rail'),
      height: (canvases.length * 26.0).clamp(26.0, 156.0),
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        itemCount: canvases.length,
        // Rows are keyed by canvas id; this lets the list move a row's
        // element (and its open menu) to the row's new index on a reorder
        // instead of rebuilding it by position.
        findChildIndexCallback: (key) {
          if (key is! ValueKey<String>) return null;
          final i = canvases.indexWhere((c) => c.canvasId == key.value);
          return i < 0 ? null : i;
        },
        itemBuilder: (_, i) {
          final c = canvases[i];
          final active = c.canvasId == activeCanvasId;
          return _CanvasRow(
            // Keyed by canvas, so a reorder while a row's menu is open keeps
            // that menu (and its highlight) on the canvas it was opened for.
            key: ValueKey(c.canvasId),
            canvas: c,
            active: active,
            onTap: () =>
                ref.read(tabsProvider.notifier).follow(CanvasTab(c.canvasId)),
            onRename: () => renameCanvasFromSidebar(context, c),
            onDelete: () => deleteCanvasFromSidebar(context, c),
          );
        },
      ),
    );
  }
}

class _CanvasRow extends StatefulWidget {
  const _CanvasRow({
    super.key,
    required this.canvas,
    required this.active,
    required this.onTap,
    required this.onRename,
    required this.onDelete,
  });
  final CanvasRow canvas;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  State<_CanvasRow> createState() => _CanvasRowState();
}

class _CanvasRowState extends State<_CanvasRow> {
  bool _hover = false;

  /// While the row menu is open: the row keeps the surface4 fill and a 1 px
  /// accentSoft outline (pack 370, C3).
  bool _menuOpen = false;

  /// Opens the row menu and runs the picked item on the canvas that was
  /// right-clicked: the callbacks are read before the menu opens, so a list
  /// re-read while it is open never retargets the pick.
  Future<void> _openMenu(TapUpDetails details) async {
    final onRename = widget.onRename;
    final onDelete = widget.onDelete;
    final box = context.findRenderObject()! as RenderBox;
    final row = box.localToGlobal(Offset.zero) & box.size;
    setState(() => _menuOpen = true);
    final choice = await showCanvasRowMenu(
      context,
      row: row,
      pointer: details.globalPosition,
    );
    if (!mounted) return;
    setState(() => _menuOpen = false);
    switch (choice) {
      case CanvasRowMenuChoice.rename:
        onRename();
      case CanvasRowMenuChoice.delete:
        onDelete();
      case null:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final raised = widget.active || _menuOpen;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        onSecondaryTapUp: _openMenu,
        child: Container(
          key: Key('canvas-row-${widget.canvas.canvasId}'),
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
          decoration: BoxDecoration(
            color: raised
                ? OmColors.surface4
                : (_hover ? OmColors.surface3 : Colors.transparent),
            borderRadius: BorderRadius.circular(5),
            boxShadow: _menuOpen
                ? const [BoxShadow(color: OmColors.accentSoft, spreadRadius: 1)]
                : null,
          ),
          child: Row(
            children: [
              const SizedBox(width: 11),
              const Icon(
                LucideIcons.layoutDashboard,
                size: 13,
                color: OmColors.fg1,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  widget.canvas.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: OmType.sans(
                    size: 13,
                    color: raised ? OmColors.fg0 : OmColors.fg1,
                  ),
                ),
              ),
              if (widget.canvas.nodeCount > 0)
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: Text(
                    '${widget.canvas.nodeCount}',
                    style: OmType.mono(size: 10.5, color: OmColors.fg3),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
