// The mind map drag layer (Spec #349 R65, R70-R73; rulings D3, D14, D16,
// D17, D18; WI #375), shared by the desktop host (#359) and the phone host
// (#372): the gesture, the dimmed branch, the ghost (Key
// `mind-map-drag-ghost`), the target marks, the outcome pill (Key
// `mind-map-drop-pill`), edge auto-scroll, cancel and the commit. It imports
// nothing from `widgets/editor/`, `widgets/note_editor.dart` or `screens/`:
// the phone imports it.

import 'package:material_ui/material_ui.dart';

/// How a drag starts.
enum MindMapDragTrigger {
  /// Desktop: a press on a card body that moves past the drag slop.
  pressAfterSlop,

  /// Phone: a long-press on a card, then a move.
  longPress,
}

/// The drag layer over a host's node boxes.
class MindMapDragLayer extends StatelessWidget {
  const MindMapDragLayer({super.key, required this.trigger});

  final MindMapDragTrigger trigger;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
