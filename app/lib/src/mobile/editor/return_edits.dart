// Return in the mobile editor continues lists and tasks by the desktop
// Source-mode rules (Spec #296 Req 1-7, WI #297, ruling D0).
//
// Pure Dart: no Flutter imports (like `editor/row_edits.dart`), so #293's
// live-preview editor calls [returnEdit] unchanged.

import '../../editor/editor_rows.dart';

/// The field value after a continued Return: its text and selection.
typedef ReturnEditResult = ({String text, SegmentSelection selection});

/// The continued value of a platform text update, or null when the update
/// isn't a Return (Spec #296 Req 4-5) or `sourceEnter` gives a plain
/// newline; the field then keeps the value the platform sent.
///
/// The field held [oldText] with [oldSelection]; the update makes it
/// [newText] with [newSelection]. [composing] is true when the update
/// carries an active composing range (IME marked text).
ReturnEditResult? returnEdit({
  required String oldText,
  required SegmentSelection oldSelection,
  required String newText,
  required SegmentSelection newSelection,
  required bool composing,
}) => null;
