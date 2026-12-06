// The host of a mind map note on desktop (Spec #349 R1, R23, TD6, TD7;
// rulings D10, D17; WI #359): it owns the note's hydration (`loadNote` once
// per note id) and shows the Map view or, in Text mode, the note editor
// with `hydrate: false`. ⌘1 / ⌘2 switch the mode and never load the note.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Shows mind map note [noteId] in the active tab (a note tab, or a canvas
/// tab zoomed into the note).
class MindMapNoteHost extends ConsumerStatefulWidget {
  const MindMapNoteHost({
    super.key,
    required this.noteId,
    required this.rightPanelOpen,
    required this.onToggleRightPanel,
  });

  final String noteId;

  /// Passed through to the note editor in Text mode.
  final bool rightPanelOpen;
  final VoidCallback onToggleRightPanel;

  @override
  ConsumerState<MindMapNoteHost> createState() => _MindMapNoteHostState();
}

class _MindMapNoteHostState extends ConsumerState<MindMapNoteHost> {
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
