import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The read view slot of the note screen. B3 fills it with
/// `ReadView(noteId:)`, one line, in place.
typedef MobileReadViewSlot = Widget Function(String noteId);

/// The editor slot of the note screen. B4 fills it with
/// `MobileEditor(noteId:, onDone:)`, one line, in place. [onDone] leaves
/// edit for the read view.
typedef MobileEditorSlot = Widget Function(String noteId, VoidCallback onDone);

/// The note screen's read view slot.
final mobileReadViewSlotProvider = Provider<MobileReadViewSlot>(
  (ref) =>
      (_) => const SizedBox.shrink(),
);

/// The note screen's editor slot.
final mobileEditorSlotProvider = Provider<MobileEditorSlot>(
  (ref) =>
      (_, _) => const SizedBox.shrink(),
);

/// One item of the note screen's "…" note menu (ruling Q1).
@immutable
class MobileNoteMenuItem {
  const MobileNoteMenuItem({
    required this.label,
    required this.icon,
    required this.onSelected,
    this.destructive = false,
  });

  /// The item's sentence-case label.
  final String label;
  final IconData icon;
  final VoidCallback onSelected;

  /// Drawn in `danger` (delete, remove).
  final bool destructive;
}

/// The "…" note-menu slot of note [noteId]. B6 fills it, one line, in
/// place. Empty: the nav bar has no "…" button (Q16: daily notes, Today
/// included).
final mobileNoteMenuProvider =
    Provider.family<List<MobileNoteMenuItem>, String>(
      (ref, noteId) => const [],
    );
