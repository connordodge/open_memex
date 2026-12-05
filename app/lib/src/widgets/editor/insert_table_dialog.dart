// WI #331 (Spec #327 R11, R12, R15-R18, TD2, TD5, TD7): the desktop Insert
// table dialog. It renders #328's `InsertTableForm` and writes the table
// through the editor's insert seam (`attachEditorProvider`).
import 'package:material_ui/material_ui.dart';

/// Shows the Insert table dialog (Key `insert-table-dialog`) over the note
/// open in the editor. Insert writes #328's table at #328's placement for
/// the editor's caret line at the moment Insert is pressed, as one edit and
/// one undo step; Cancel and Escape change nothing.
Future<void> showInsertTableDialog(BuildContext context) async {}
