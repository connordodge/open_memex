// The Notes "+" menu (WI #373, Spec #349 R19, TD14; board P1c; pack 373
// "Notes + menu"), Key `mobile-notes-new-menu`: `New note` (the existing New
// note screen) then `New mind map` (the new-map screen), in a popover under
// the "+" over a scrim below the header. A tap on the scrim, or Esc, closes
// it and opens nothing.
import 'dart:async';

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../mind_map/mobile_new_map.dart';
import '../note/new_note_screen.dart';

/// The popover's width and row height (pack 373: 232×99, two 49 rows and a
/// 1 divider) and its gap under the "+".
const _menuWidth = 232.0;
const _rowHeight = 49.0;
const _gap = 4.0;

/// The Notes tab's "+" (its `onNewNote` slot): opens the menu under the
/// button whose context is [context].
void openMobileNotesNewMenu(BuildContext context) {
  final box = context.findRenderObject();
  final navigator = Navigator.of(context, rootNavigator: true);
  final overlay = navigator.context.findRenderObject();
  if (box is! RenderBox || overlay is! RenderBox || !box.hasSize) return;
  final button = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
  unawaited(
    navigator.push(
      _NewMenuRoute(
        button: button,
        onNewNote: () {
          if (context.mounted) openMobileNewNote(context);
        },
        onNewMap: () {
          if (context.mounted) openMobileNewMindMap(context);
        },
      ),
    ),
  );
}

class _NewMenuRoute extends PopupRoute<void> {
  _NewMenuRoute({
    required this.button,
    required this.onNewNote,
    required this.onNewMap,
  });

  /// The "+" button's rect in the overlay.
  final Rect button;
  final VoidCallback onNewNote;
  final VoidCallback onNewMap;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => 'Close menu';

  @override
  Duration get transitionDuration => const Duration(milliseconds: 120);

  /// Closes the menu, then runs [then].
  void _choose(BuildContext context, VoidCallback then) {
    Navigator.of(context).pop();
    then();
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final width = MediaQuery.sizeOf(context).width;
    final right = width - button.right;
    return FadeTransition(
      opacity: animation,
      child: Stack(
        children: [
          // The scrim below the header; the header stays visible.
          Positioned(
            left: 0,
            right: 0,
            top: button.bottom,
            bottom: 0,
            child: const IgnorePointer(
              child: ColoredBox(color: OmColors.menuScrim),
            ),
          ),
          // The "+" filled while its menu is open.
          Positioned.fromRect(
            rect: button,
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    color: OmColors.surface4,
                    shape: BoxShape.circle,
                  ),
                  child: Center(
                    child: Icon(
                      LucideIcons.plus,
                      size: button.width > 44 ? 28 : 22,
                      color: OmColors.accent,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            right: right,
            top: button.bottom + _gap,
            width: _menuWidth,
            child: Container(
              key: const Key('mobile-notes-new-menu'),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: OmColors.surface4,
                borderRadius: BorderRadius.circular(13),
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
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _MenuRow(
                    key: const Key('mobile-notes-new-note'),
                    label: 'New note',
                    icon: LucideIcons.filePlus,
                    onTap: () => _choose(context, onNewNote),
                  ),
                  ColoredBox(
                    color: OmColors.line1,
                    child: const SizedBox(height: 1),
                  ),
                  _MenuRow(
                    key: const Key('mobile-notes-new-map'),
                    label: 'New mind map',
                    icon: LucideIcons.network,
                    onTap: () => _choose(context, onNewMap),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One menu row (pack 373): 49 high, the label (Inter Tight 16 `fg0`) at
/// x17 and the 18 glyph 17 from the right; one leaf button.
class _MenuRow extends StatelessWidget {
  const _MenuRow({
    super.key,
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    label: label,
    excludeSemantics: true,
    onTap: onTap,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: _rowHeight),
        padding: const EdgeInsets.symmetric(horizontal: 17),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: OmType.sans(size: 16, height: 1.2, color: OmColors.fg0),
              ),
            ),
            const SizedBox(width: 12),
            Icon(icon, size: 18, color: OmColors.fg0),
          ],
        ),
      ),
    ),
  );
}
