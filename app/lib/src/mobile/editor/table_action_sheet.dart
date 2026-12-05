// WI #334 (Spec #327 R4, R5, R9, R10, R21 inside a table, R25, R26, TD7;
// ledger L7, L9, L10, L17, L23; pack 334 M7, M8): the Table action sheet the
// accessory bar's Table button opens while the field's caret is on a table
// line. Every action goes through #328's `applyTableAction` (D1); "Insert
// table…" opens #333's dialog (`addTable`). The sheet follows A1.2
// (`add_photo_sheet.dart`): groups, rows, separators and scrim.
import 'dart:math' show max;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../editor/markdown_table.dart' show TableAlign, parseTable;
import '../../editor/table_edits.dart';
import '../../state/editor_controller.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import 'insert_table_dialog.dart' show addTable;
import 'mobile_editor.dart' show mobileEditorReadOnlyProvider;
import 'web_link_dialog.dart' show stillOpenNoteId;

/// The sheet's robot Keys (TD7).
const mobileTableSheetKey = Key('mobile-table-sheet');
const mobileTableAddRowAboveKey = Key('mobile-table-action-add-row-above');
const mobileTableAddRowBelowKey = Key('mobile-table-action-add-row-below');
const mobileTableDeleteRowKey = Key('mobile-table-action-delete-row');
const mobileTableAddColumnLeftKey = Key('mobile-table-action-add-column-left');
const mobileTableAddColumnRightKey = Key(
  'mobile-table-action-add-column-right',
);
const mobileTableDeleteColumnKey = Key('mobile-table-action-delete-column');
const mobileTableAlignLeftKey = Key('mobile-table-action-align-left');
const mobileTableAlignCenterKey = Key('mobile-table-action-align-center');
const mobileTableAlignRightKey = Key('mobile-table-action-align-right');
const mobileTableInsertTableKey = Key('mobile-table-action-insert-table');
const mobileTableCancelKey = Key('mobile-table-action-cancel');

/// The scrim behind the sheet (common.md): black alpha 140.
const _scrim = Color(0x8C000000);

/// The sheet's separators (common.md, A1.2).
final _separator = const Color(0xFFFFFCF0).withAlpha(20);

/// The caret offset of [value]'s selection (its extent), or null when it
/// has none.
int? _caretOf(TextEditingValue value) {
  final selection = value.selection;
  if (!selection.isValid) return null;
  return selection.extentOffset.clamp(0, value.text.length);
}

/// The table and cell [value]'s caret is in (#328's mapping, R4), or null
/// when the caret is not on a table line (header, delimiter or body).
TableTarget? tableAtCaret(TextEditingValue value) {
  final caret = _caretOf(value);
  if (caret == null) return null;
  return tableTargetAt(value.text, caret);
}

/// The sheet caption's cell line for [target] in [text] (R25): "Row 2,
/// Status column", "Header row, Status column" (the delimiter line is the
/// header row), or with a blank header cell "Column N" (1-based) for the
/// name, e.g. "Row 1, Column 2".
String tableCellCaption(String text, TableTarget target) {
  final cell = target.cell;
  final rowText = text.substring(target.start, target.end);
  final header = parseTable(rowText)?.header.cells;
  final name = header != null && cell.column < header.length
      ? header[cell.column].text(rowText)
      : '';
  final column = name.isEmpty ? 'Column ${cell.column + 1}' : '$name column';
  final row = cell.row == 0 ? 'Header row' : 'Row ${cell.row}';
  return '$row, $column';
}

/// What the sheet closed with: a table action, or "Insert table…".
final class _Choice {
  const _Choice.action(TableAction this.action);
  const _Choice.insertTable() : action = null;

  /// The action, or null for "Insert table…".
  final TableAction? action;
}

/// Opens the Table action sheet for [controller], the note field's
/// controller, over [context] (Spec #327 R21 inside a table, R25, R26).
///
/// Opens nothing on a note the editor treats as read-only, or when the
/// caret is not on a table line. Everything the sheet needs is captured
/// now, as Add web link does: the provider container, the open note, the
/// focus the tap found, the field's value and the caret's cell, so the
/// sheet works after [context] leaves the tree (the keyboard row goes when
/// the keyboard drops).
///
/// An action applies #328's table writer at the caret captured now, or at
/// the field's current caret when its text changed while the sheet was up
/// (a refill), as one value write with #328's caret. It changes nothing
/// when that caret is no longer in a table, when the result is the text as
/// it is, when the note became read-only or is no longer the open note.
/// "Insert table…" opens the "Insert table" dialog, whose table goes after
/// the table that same caret is in; it opens nothing in those same cases
/// (caret no longer in a table, read-only, not the open note). Cancel and
/// the scrim change nothing. Once the sheet (or the dialog it opened) has
/// closed, this requests the focus the tap found again, except when it
/// stopped because the note became read-only or is no longer the open
/// note; it then leaves the focus wherever the sheet's closing put it.
Future<void> openTableActions(
  BuildContext context,
  TextEditingController controller,
) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final noteId = container.read(editorControllerProvider.notifier).activeNoteId;
  if (noteId == null || container.read(mobileEditorReadOnlyProvider(noteId))) {
    return;
  }
  final captured = controller.value;
  final caret = _caretOf(captured);
  final target = tableAtCaret(captured);
  if (caret == null || target == null) return;
  final focus = FocusManager.instance.primaryFocus;
  final navigator = Navigator.of(context, rootNavigator: true);
  final choice = await navigator.push(
    _sheetRoute(
      TableActionSheet(
        caption: tableCellCaption(captured.text, target),
        target: target,
      ),
    ),
  );
  if (choice != null) {
    final open = stillOpenNoteId(container, noteId);
    if (open == null || container.read(mobileEditorReadOnlyProvider(open))) {
      return;
    }
    final now = controller.value;
    final at = now.text == captured.text ? caret : _caretOf(now);
    final action = choice.action;
    if (action == null) {
      if (at != null &&
          tableTargetAt(now.text, at) != null &&
          navigator.mounted) {
        await _insertTableAfter(navigator.context, controller, now, at);
      }
    } else {
      final edit = at == null
          ? null
          : applyTableAction(now.text, target: at, action: action, caret: at);
      if (edit != null) {
        controller.value = TextEditingValue(
          text: now.text.replaceRange(edit.start, edit.end, edit.replacement),
          selection: TextSelection.collapsed(offset: edit.caret),
        );
      }
    }
  }
  if (focus != null && focus.context?.mounted == true && !focus.hasFocus) {
    focus.requestFocus();
  }
}

/// Opens the "Insert table" dialog (`addTable`) so the new table goes after
/// the table [caret] (the sheet's caret in [now], the field's value) is in.
///
/// `addTable` places the table by the line of the selection's end. When
/// that is not [caret] (a range selection whose extent is its start, or a
/// selection that moved while the sheet was up with the text unchanged),
/// the selection collapses to [caret] first; if the dialog then writes
/// nothing, the selection [now] had comes back.
Future<void> _insertTableAfter(
  BuildContext context,
  TextEditingController controller,
  TextEditingValue now,
  int caret,
) async {
  final selection = now.selection;
  if (selection.isValid && selection.end == caret) {
    await addTable(context, controller);
    return;
  }
  final pinned = now.copyWith(
    selection: TextSelection.collapsed(offset: caret),
    composing: TextRange.empty,
  );
  controller.value = pinned;
  await addTable(context, controller);
  if (controller.value == pinned) controller.value = now;
}

/// The sheet's route: the scrim, the sheet sliding up; the choice, or null
/// on Cancel or a tap on the scrim.
Route<_Choice> _sheetRoute(TableActionSheet sheet) => RawDialogRoute<_Choice>(
  barrierDismissible: true,
  barrierLabel: 'Cancel',
  barrierColor: _scrim,
  transitionDuration: const Duration(milliseconds: 200),
  pageBuilder: (context, _, _) => sheet,
  transitionBuilder: (_, animation, _, child) => SlideTransition(
    position: Tween<Offset>(
      begin: const Offset(0, 1),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
    child: child,
  ),
);

/// Pops the route [context] is in with [result], once: a second press in
/// the same frame (the route is no longer current) does nothing.
void _popOnce(BuildContext context, _Choice? result) {
  final route = ModalRoute.of(context);
  if (route == null || !route.isCurrent) return;
  Navigator.of(context).pop(result);
}

/// The Table action sheet (pack 334 M7, M8): 8 from the sides, its bottom
/// on the safe area (the keyboard is down while it is up). A main group
/// (the "Table" caption over [caption], ROWS, COLUMNS, the ALIGN COLUMN
/// segmented control with [target]'s column alignment selected), then 8
/// below "Insert table…", then 8 below "Cancel". Items [target] disables
/// (R5) are `fg3` and do nothing on tap.
class TableActionSheet extends StatelessWidget {
  const TableActionSheet({
    super.key,
    required this.caption,
    required this.target,
  });

  /// The caret's cell, as [tableCellCaption] names it.
  final String caption;

  /// The table and cell the caret was in when the sheet opened.
  final TableTarget target;

  Widget _action(
    Key key,
    TableAction action,
    IconData icon,
    String label, {
    bool danger = false,
    bool separatorAbove = true,
  }) => _ActionRow(
    rowKey: key,
    icon: icon,
    label: label,
    color: !target.isEnabled(action)
        ? OmColors.fg3
        : danger
        ? OmColors.danger
        : OmColors.accent,
    separatorAbove: separatorAbove,
    onTap: target.isEnabled(action)
        ? (context) => _popOnce(context, _Choice.action(action))
        : null,
  );

  @override
  Widget build(BuildContext context) {
    // The safe area's bottom inset; the keyboard is down under the sheet.
    final bottom = max(
      MediaQuery.paddingOf(context).bottom,
      MediaQuery.viewPaddingOf(context).bottom,
    );
    final top = max(
      MediaQuery.paddingOf(context).top,
      MediaQuery.viewPaddingOf(context).top,
    );
    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: EdgeInsets.fromLTRB(8, top + 8, 8, bottom),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            key: mobileTableSheetKey,
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: _Group(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _Caption(caption: caption),
                        const _Section(label: 'ROWS'),
                        _action(
                          mobileTableAddRowAboveKey,
                          TableAction.addRowAbove,
                          LucideIcons.arrowUpToLine,
                          'Add Row Above',
                          separatorAbove: false,
                        ),
                        _action(
                          mobileTableAddRowBelowKey,
                          TableAction.addRowBelow,
                          LucideIcons.arrowDownToLine,
                          'Add Row Below',
                        ),
                        _action(
                          mobileTableDeleteRowKey,
                          TableAction.deleteRow,
                          LucideIcons.trash,
                          'Delete Row',
                          danger: true,
                        ),
                        const _Section(label: 'COLUMNS'),
                        _action(
                          mobileTableAddColumnLeftKey,
                          TableAction.addColumnLeft,
                          LucideIcons.arrowLeftToLine,
                          'Add Column Left',
                          separatorAbove: false,
                        ),
                        _action(
                          mobileTableAddColumnRightKey,
                          TableAction.addColumnRight,
                          LucideIcons.arrowRightToLine,
                          'Add Column Right',
                        ),
                        _action(
                          mobileTableDeleteColumnKey,
                          TableAction.deleteColumn,
                          LucideIcons.trash,
                          'Delete Column',
                          danger: true,
                        ),
                        const _Section(label: 'ALIGN COLUMN'),
                        _AlignControl(alignment: target.alignment),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              _Group(
                child: _CentredButton(
                  key: mobileTableInsertTableKey,
                  label: 'Insert table…',
                  icon: LucideIcons.table2,
                  minHeight: 50,
                  onTap: (context) =>
                      _popOnce(context, const _Choice.insertTable()),
                ),
              ),
              const SizedBox(height: 8),
              _Group(
                child: _CentredButton(
                  key: mobileTableCancelKey,
                  label: 'Cancel',
                  bold: true,
                  minHeight: 56,
                  onTap: (context) => _popOnce(context, null),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One rounded `surface4` group of the sheet (r14).
class _Group extends StatelessWidget {
  const _Group({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    color: OmColors.surface4,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    clipBehavior: Clip.antiAlias,
    child: child,
  );
}

/// The caption: "Table" (15 w600 `fg0`) 2 over [caption] (13 `fg2`),
/// centred, padded 12 16 10 16.
class _Caption extends StatelessWidget {
  const _Caption({required this.caption});

  final String caption;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Table',
          textAlign: TextAlign.center,
          style: OmType.sans(
            size: 15,
            weight: FontWeight.w600,
            height: 1.2,
            color: OmColors.fg0,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          caption,
          textAlign: TextAlign.center,
          style: OmType.sans(size: 13, height: 1.38, color: OmColors.fg2),
        ),
      ],
    ),
  );
}

/// A section header ([label] in the eyebrow style, padded 14 16 6 16) under
/// a 1 px separator.
class _Section extends StatelessWidget {
  const _Section({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Container(height: 1, color: _separator),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
        child: Text(label, style: OmType.eyebrow().copyWith(height: 1.3)),
      ),
    ],
  );
}

/// One item row: at least 46 high, [icon] (22) and [label] (17/1.2) in
/// [color], 10 apart, left-aligned, 16 from the sides; a 1 px separator
/// above it when [separatorAbove]. A VoiceOver button leaf named [label]
/// (keyed [rowKey], the separator outside it), disabled when [onTap] is
/// null (a tap then does nothing).
class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.rowKey,
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    required this.separatorAbove,
  });

  final Key rowKey;
  final IconData icon;
  final String label;
  final Color color;
  final void Function(BuildContext context)? onTap;
  final bool separatorAbove;

  @override
  Widget build(BuildContext context) {
    final onTap = this.onTap;
    final tap = onTap == null ? null : () => onTap(context);
    final row = Semantics(
      key: rowKey,
      container: true,
      button: true,
      enabled: onTap != null,
      label: label,
      excludeSemantics: true,
      onTap: tap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: tap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 46),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          alignment: Alignment.centerLeft,
          child: Row(
            children: [
              Icon(icon, size: 22, color: color),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: OmType.sans(size: 17, height: 1.2, color: color),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!separatorAbove) return row;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(height: 1, color: _separator),
        row,
      ],
    );
  }
}

/// The ALIGN COLUMN segmented control (padded 2 12 12 12): a 40-high
/// `surface3` r9 track, inner pad 2, three 36-high r7 segments 2 apart
/// (Left, Center, Right); the one for [alignment] selected (`surface5`, a
/// shadow, `fg0` w600), the others `fg1` w400.
class _AlignControl extends StatelessWidget {
  const _AlignControl({required this.alignment});

  final TableAlign alignment;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
    child: Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: OmColors.surface3,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        children: [
          Expanded(
            child: _Segment(
              key: mobileTableAlignLeftKey,
              icon: LucideIcons.alignLeft,
              label: 'Left',
              action: TableAction.alignLeft,
              selected: alignment == TableAlign.left,
            ),
          ),
          const SizedBox(width: 2),
          Expanded(
            child: _Segment(
              key: mobileTableAlignCenterKey,
              icon: LucideIcons.alignCenter,
              label: 'Center',
              action: TableAction.alignCenter,
              selected: alignment == TableAlign.center,
            ),
          ),
          const SizedBox(width: 2),
          Expanded(
            child: _Segment(
              key: mobileTableAlignRightKey,
              icon: LucideIcons.alignRight,
              label: 'Right',
              action: TableAction.alignRight,
              selected: alignment == TableAlign.right,
            ),
          ),
        ],
      ),
    ),
  );
}

/// One Align segment: [icon] (16) and [label] (15/1.2) 6 apart, centred in
/// a 36-high r7 box. A VoiceOver button leaf named [label], reported
/// [selected].
class _Segment extends StatelessWidget {
  const _Segment({
    super.key,
    required this.icon,
    required this.label,
    required this.action,
    required this.selected,
  });

  final IconData icon;
  final String label;
  final TableAction action;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? OmColors.fg0 : OmColors.fg1;
    void tap() => _popOnce(context, _Choice.action(action));
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: tap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: tap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 36),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? OmColors.surface5 : null,
            borderRadius: BorderRadius.circular(7),
            boxShadow: selected
                ? const [
                    BoxShadow(
                      color: Color(0x66000000),
                      offset: Offset(0, 1),
                      blurRadius: 3,
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: fg),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: OmType.sans(
                    size: 15,
                    height: 1.2,
                    weight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A group's one centred button: at least [minHeight] high, [icon] (22)
/// and [label] in `accent` 10 apart: 17 w400, or 19 w600 when [bold]. A
/// VoiceOver button leaf named [label].
class _CentredButton extends StatelessWidget {
  const _CentredButton({
    super.key,
    required this.label,
    required this.minHeight,
    required this.onTap,
    this.icon,
    this.bold = false,
  });

  final String label;
  final double minHeight;
  final void Function(BuildContext context) onTap;
  final IconData? icon;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final icon = this.icon;
    return Semantics(
      container: true,
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: () => onTap(context),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onTap(context),
        child: Container(
          constraints: BoxConstraints(minHeight: minHeight),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 22, color: OmColors.accent),
                const SizedBox(width: 10),
              ],
              Flexible(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: OmType.sans(
                    size: bold ? 19 : 17,
                    height: 1.2,
                    weight: bold ? FontWeight.w600 : FontWeight.w400,
                    color: OmColors.accent,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
