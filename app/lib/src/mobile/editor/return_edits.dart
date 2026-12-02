// Return in the mobile editor continues lists and tasks by the desktop
// Source-mode rules (Spec #296 Req 1-7, WI #297, ruling D0).
//
// Pure Dart: no Flutter imports (like `editor/row_edits.dart`), so #293's
// live-preview editor calls [returnEdit] unchanged.

import 'dart:math' show min;

import '../../editor/editor_rows.dart';
import '../../editor/row_edits.dart';

/// The field value after a continued Return: its text and selection.
typedef ReturnEditResult = ({String text, SegmentSelection selection});

/// The continued value of a platform text update, or null when the update
/// isn't a Return (Spec #296 Req 4-5) or `sourceEnter` gives a plain
/// newline; the field then keeps the value the platform sent.
///
/// The field held [oldText] with [oldSelection]; the update makes it
/// [newText] with [newSelection]. [composing] is true when the old or the
/// new value carries an active composing range (IME marked text, ruling D6).
///
/// The update is a Return when [newSelection] is a caret `c'` right after a
/// `\n`, the text after `c'` equals the old text after the old selection,
/// the text the update wrote before `c'` holds no other line break, and the
/// update wrote something before `c'` (a deletion, or an update that
/// changes no text, that leaves the caret after a line break is no Return,
/// lead ruling R1). Over a range selection the written text starts no later
/// than the selection start, so a paste of two line breaks over a selected
/// line break is no Return (Req 5). The written text must start after the
/// start of the line its `\n` ends: an update that writes from a line start
/// (a pasted or dictated line ending in a line break) is no Return; a Return
/// at a line start gives a plain newline under `sourceEnter` anyway. The
/// result is `sourceEnter` on [newText] without that `\n`, with the caret
/// where it was: for a plain Return, the same as `sourceEnter` on the old
/// value.
ReturnEditResult? returnEdit({
  required String oldText,
  required SegmentSelection oldSelection,
  required String newText,
  required SegmentSelection newSelection,
  required bool composing,
}) {
  if (composing || !newSelection.isCollapsed) return null;
  final caret = newSelection.extentOffset;
  final a = oldSelection.start;
  final b = oldSelection.end;
  if (a < 0 || b > oldText.length) return null;
  if (caret < 1 || caret > newText.length) return null;
  if (newText.codeUnitAt(caret - 1) != _lf) return null;
  // Nothing after the old selection changed.
  if (newText.substring(caret) != oldText.substring(b)) return null;
  // The update wrote nothing (a selection change alone) or nothing before
  // the caret (Backspace, Cut).
  if (newText == oldText) return null;
  if (caret <= a &&
      newText.substring(0, caret) == oldText.substring(0, caret)) {
    return null;
  }
  // `p`: the common prefix of the old text before the selection start and
  // the new text before the line break. The update wrote `[p, caret)`, and
  // only its last unit may be a line break. For a caret (`a == b`) this is
  // the old text before the selection end, as Req 4 states; a range is
  // replaced from its start, so text that happens to match the selected
  // text is still written.
  final limit = min(a, caret - 1);
  var p = 0;
  while (p < limit && oldText.codeUnitAt(p) == newText.codeUnitAt(p)) {
    p++;
  }
  for (var i = p; i < caret - 1; i++) {
    final unit = newText.codeUnitAt(i);
    if (unit == _lf || unit == _cr) return null;
  }
  // The line the `\n` ends must have started before the update's first
  // change: an update that writes from a line start (a pasted or dictated
  // whole line ending in a line break, or a whole-text write) is no Return
  // (review r2, finding 1).
  if (p == 0 || newText.codeUnitAt(p - 1) == _lf) return null;
  final base = newText.replaceRange(caret - 1, caret, '');
  final edit = sourceEnter(base, SegmentSelection.collapsed(caret - 1));
  if (edit == null) return null;
  return (text: edit.apply(base), selection: edit.selection!);
}

const _lf = 0x0A;
const _cr = 0x0D;
