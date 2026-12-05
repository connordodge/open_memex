// WI #332 (Spec #327 R9-R14, TD3, TD7, TD10; ledger L7, L9, L10, L11, L17,
// L20, L21; design pack design/325-table-insert/packs/332.md, boards D3,
// D7, D8, D9): the desktop right-click `Insert Table…` item and the
// `Table ▸` submenu of table actions, which every editor right-click path
// puts first in the shared editor context menu (WI #330), in live preview
// and in Source mode. #328's writer (`table_edits.dart`) owns every rule:
// the cell an offset maps to, the disabled items, the edited text and its
// caret.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../editor/editor_rows.dart' show SegmentEdit, SegmentSelection;
import '../../editor/markdown_table.dart' show TableAlign;
import '../../editor/table_edits.dart';
import '../../state/vault_access_state.dart';
import 'editor_context_menu.dart';
import 'insert_table_dialog.dart';
import 'live_preview_decorations.dart' show flashRowLine;
import 'segment_view.dart';

/// The table items of a right click in live preview segment [view]: see
/// [_tableItems]. They act on the segment's text at its selection extent;
/// an action is one segment edit (`SegmentViewState.applyEdit`, one undo
/// step) that puts the caret where #328 says, in the focused, revealed
/// table row, and a new row flashes (`flashRowLine`, D9).
List<EditorMenuItem> liveTableMenuItems(SegmentViewState view) => _tableItems(
  view.context,
  text: view.text,
  extent: view.selection.extentOffset,
  act: (action) {
    if (!view.mounted) return;
    final edit = applyTableAction(
      view.text,
      target: view.selection.extentOffset,
      action: action,
    );
    if (edit == null) return;
    view.applyEdit(
      SegmentEdit(
        start: edit.start,
        end: edit.end,
        replacement: edit.replacement,
        selection: SegmentSelection.collapsed(edit.caret),
      ),
    );
    final row = _rowHolding(view, edit.caret);
    view.activateRow(row, TextSelection.collapsed(offset: edit.caret));
    final added =
        action == TableAction.addRowAbove || action == TableAction.addRowBelow;
    final controller = view.rowController(row);
    final spec = view.rowSpec(row);
    if (added && controller != null && spec != null) {
      flashRowLine(controller, edit.caret - spec.textStart);
    }
  },
);

/// The table items of a right click on the Source field of [ctrl], whose
/// state's [context] opens the Insert table dialog: see [_tableItems].
/// They act on the field's text at its selection extent; an action is one
/// value change of [ctrl] (one step of the field's undo history), which the
/// field reports to the editor.
List<EditorMenuItem> sourceTableMenuItems(
  BuildContext context,
  TextEditingController ctrl,
) => _tableItems(
  context,
  text: ctrl.text,
  extent: ctrl.selection.extentOffset,
  act: (action) {
    final edit = applyTableAction(
      ctrl.text,
      target: ctrl.selection.extentOffset,
      action: action,
    );
    if (edit == null) return;
    final before = ctrl.value;
    final text = before.text.replaceRange(
      edit.start,
      edit.end,
      edit.replacement,
    );
    _sourceSteps[ctrl] = (before: before, after: text);
    ctrl.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: edit.caret),
    );
  },
);

/// The last table action on each Source field's controller: its value
/// before the action and its text after it.
final Expando<({TextEditingValue before, String after})> _sourceSteps = Expando(
  'source-table-step',
);

/// Called after the Source field of [ctrl] ran its own Undo from the text
/// [undoneFrom]. When that Undo took back a table action
/// ([sourceTableMenuItems]), the caret goes back where it was before the
/// action: the field's undo history records no caret move, so it would
/// restore the caret of its last recorded text instead.
void restoreSourceTableCaret(TextEditingController ctrl, String undoneFrom) {
  final step = _sourceSteps[ctrl];
  if (step == null ||
      step.after != undoneFrom ||
      ctrl.text != step.before.text) {
    return;
  }
  _sourceSteps[ctrl] = null;
  ctrl.selection = step.before.selection;
}

/// The table items of the field of [editable] (a live preview row or the
/// Source field): [liveTableMenuItems] inside a live preview segment, else
/// [sourceTableMenuItems].
List<EditorMenuItem> fieldTableMenuItems(EditableTextState editable) {
  if (!editable.mounted) return const [];
  final view = editable.context.findAncestorStateOfType<SegmentViewState>();
  return view != null
      ? liveTableMenuItems(view)
      : sourceTableMenuItems(editable.context, editable.widget.controller);
}

/// The table items of a right click on [text] with the selection extent at
/// [extent] (R11, R13): none while the open vault takes no writes
/// (`VaultAccess.canWrite`); else `Insert Table…` (Key
/// `editor-menu-insert-table`, it opens the Insert table dialog from
/// [context]), and, when [extent] is on a table line (#328's
/// `tableTargetAt`: a fenced pipe line is none), `Table ▸` (Key
/// `editor-menu-table`) of the row group, the column group and `Align
/// Column ▸` with the current alignment checked, each enabled as #328's
/// `TableTarget.isEnabled` says. Choosing an action runs [act].
List<EditorMenuItem> _tableItems(
  BuildContext context, {
  required String text,
  required int extent,
  required void Function(TableAction action) act,
}) {
  if (!context.mounted) return const [];
  final container = ProviderScope.containerOf(context, listen: false);
  if (!(container.read(vaultAccessProvider)?.canWrite ?? false)) {
    return const [];
  }
  final insert = EditorMenuItem(
    key: const Key('editor-menu-insert-table'),
    label: 'Insert Table…',
    onSelected: () {
      if (context.mounted) showInsertTableDialog(context).ignore();
    },
  );
  final target = extent < 0 ? null : tableTargetAt(text, extent);
  if (target == null) return [insert];
  EditorMenuItem item(String key, String label, TableAction action) =>
      EditorMenuItem(
        key: Key('editor-menu-table-$key'),
        label: label,
        enabled: target.isEnabled(action),
        onSelected: () => act(action),
      );
  EditorMenuItem align(String key, String label, TableAlign alignment) =>
      EditorMenuItem(
        key: Key('editor-menu-table-align-$key'),
        label: label,
        checked: target.alignment == alignment,
        onSelected: () => act(switch (alignment) {
          TableAlign.left => TableAction.alignLeft,
          TableAlign.center => TableAction.alignCenter,
          TableAlign.right => TableAction.alignRight,
        }),
      );
  return [
    insert,
    EditorMenuItem(
      key: const Key('editor-menu-table'),
      label: 'Table',
      children: [
        item('add-row-above', 'Add Row Above', TableAction.addRowAbove),
        item('add-row-below', 'Add Row Below', TableAction.addRowBelow),
        item('delete-row', 'Delete Row', TableAction.deleteRow),
        const EditorMenuItem.separator(),
        item('add-column-left', 'Add Column Left', TableAction.addColumnLeft),
        item(
          'add-column-right',
          'Add Column Right',
          TableAction.addColumnRight,
        ),
        item('delete-column', 'Delete Column', TableAction.deleteColumn),
        const EditorMenuItem.separator(),
        EditorMenuItem(
          key: const Key('editor-menu-table-align'),
          label: 'Align Column',
          children: [
            align('left', 'Left', TableAlign.left),
            align('center', 'Center', TableAlign.center),
            align('right', 'Right', TableAlign.right),
          ],
        ),
      ],
    ),
  ];
}

/// The index of [view]'s row holding segment [offset]: the first row
/// ending after it, or the last row (as the rows host counts it).
int _rowHolding(SegmentViewState view, int offset) {
  final count = view.rowCount;
  for (var i = 0; i < count; i++) {
    if (offset < view.rowSpec(i)!.end) return i;
  }
  return count - 1;
}
