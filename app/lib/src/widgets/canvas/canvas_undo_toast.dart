import 'package:material_ui/material_ui.dart';

import '../../theme/colors.dart';
import '../../theme/typography.dart';

/// How long the undo toast stays (X1-03).
const Duration kCanvasUndoToastDuration = Duration(seconds: 6);

/// The undo toast's text after removing the notes titled [titles] from the
/// canvas (X1-03): one note names it in curly quotes; several give the count.
String canvasRemovedToastText(List<String> titles) => titles.length == 1
    ? 'Removed “${titles.single}” from the canvas. The note is unchanged.'
    : 'Removed ${titles.length} notes from the canvas. '
          'The notes are unchanged.';

/// The one-line undo toast (X1-03, C2): [message] then an `Undo ⌘Z` button.
/// 40 px high; its width hugs the text, up to what its parent allows.
class CanvasUndoToast extends StatelessWidget {
  const CanvasUndoToast({
    super.key,
    required this.message,
    required this.onUndo,
  });

  final String message;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final hint = OmType.mono(size: 10.5, color: OmColors.fg2, height: 1.2);
    return Container(
      key: const Key('canvas-undo-toast'),
      height: 40,
      padding: const EdgeInsets.only(left: 15, right: 7),
      decoration: BoxDecoration(
        color: OmColors.surface4,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: OmColors.line3),
        boxShadow: const [
          BoxShadow(
            color: OmColors.toastShadow,
            offset: Offset(0, 10),
            blurRadius: 24,
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              message,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: OmType.sans(size: 13, color: OmColors.fg0, height: 1.2),
            ),
          ),
          const SizedBox(width: 12),
          // A button named `Undo` to assistive tech, reachable and pressable
          // from the keyboard (Tab, then Enter or Space).
          Semantics(
            button: true,
            label: 'Undo',
            onTap: onUndo,
            excludeSemantics: true,
            child: FocusableActionDetector(
              actions: <Type, Action<Intent>>{
                ActivateIntent: CallbackAction<ActivateIntent>(
                  onInvoke: (_) {
                    onUndo();
                    return null;
                  },
                ),
              },
              child: _undoButton(hint),
            ),
          ),
        ],
      ),
    );
  }

  Widget _undoButton(TextStyle hint) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        key: const Key('canvas-undo-toast-undo'),
        behavior: HitTestBehavior.opaque,
        onTap: onUndo,
        child: Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: OmColors.line3),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Undo',
                style: OmType.sans(
                  size: 12.5,
                  color: OmColors.fg0,
                  height: 1.2,
                ),
              ),
              const SizedBox(width: 4),
              Text('⌘', style: hint),
              Text('Z', style: hint),
            ],
          ),
        ),
      ),
    );
  }
}
