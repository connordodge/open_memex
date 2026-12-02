// WI #308 (Spec #299 Req 19, ruling D9): which mobile editor's field holds
// the focus, and when the keyboard row (accessory bar and Done) shows.
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The noteId of the mobile editor whose field holds the focus and takes
/// edits (its editor holds the note, which is not read-only, D22); null
/// while no such field has it.
final mobileFocusedEditorProvider =
    NotifierProvider<MobileFocusedEditor, String?>(MobileFocusedEditor.new);

/// Set when an editor field gains the focus (or its focused field starts
/// taking edits); cleared when it loses it (or stops taking edits) only
/// while it still holds that editor's noteId (switching the iPad's right
/// column does not drop the new note's focus).
class MobileFocusedEditor extends Notifier<String?> {
  @override
  String? build() => null;

  /// The field of note [noteId]'s editor gained the focus.
  void gained(String noteId) => state = noteId;

  /// The field of note [noteId]'s editor lost the focus.
  void lost(String noteId) {
    if (state == noteId) state = null;
  }
}

/// Whether the keyboard row shows (D9): the editor is [active] and either
/// the view's [bottomInset] is above 0 (the iOS keyboard is up) or an
/// editor field has the focus ([editorFocused]: a hardware keyboard at
/// inset 0). The nav-bar Done shows on its complement; the tab bar hides
/// while it holds.
bool mobileKeyboardRowShown({
  required bool active,
  required double bottomInset,
  required bool editorFocused,
}) => active && (bottomInset > 0 || editorFocused);
