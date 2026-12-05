// WI #333 (Spec #327 R24, R26, TD7; pack 333 M4-M6): the mobile "Insert
// table" dialog the accessory bar's Table button opens. It renders #328's
// `InsertTableForm` and applies #328's `planTableInsert` (through the
// form's `plan`) to the editor field.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../editor/insert_table_form.dart';
import '../../state/editor_controller.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../note/note_actions.dart' show MobileAlert, MobileAlertAction;
import 'mobile_editor.dart' show mobileEditorReadOnlyProvider;
import 'web_link_dialog.dart' show stillOpenNoteId;

/// The dialog's robot Keys (TD7). [mobileInsertTableDialogKey] holds the
/// whole alert; [mobileInsertTableColumnsKey], [mobileInsertTableRowsKey]
/// and [mobileInsertTableHeadersKey] each hold one EditableText; each
/// stepper Key sits on its >= 44x44 target (one VoiceOver button); the
/// error, caption and no-preview Keys each hold that line's text.
const mobileInsertTableDialogKey = Key('mobile-insert-table-dialog');
const mobileInsertTableColumnsKey = Key('mobile-insert-table-columns');
const mobileInsertTableColumnsMinusKey = Key(
  'mobile-insert-table-columns-minus',
);
const mobileInsertTableColumnsPlusKey = Key('mobile-insert-table-columns-plus');
const mobileInsertTableRowsKey = Key('mobile-insert-table-rows');
const mobileInsertTableRowsMinusKey = Key('mobile-insert-table-rows-minus');
const mobileInsertTableRowsPlusKey = Key('mobile-insert-table-rows-plus');
const mobileInsertTableHeadersKey = Key('mobile-insert-table-headers');
const mobileInsertTablePreviewKey = Key('mobile-insert-table-preview');
const mobileInsertTableCaptionKey = Key('mobile-insert-table-caption');
const mobileInsertTableColumnsErrorKey = Key(
  'mobile-insert-table-columns-error',
);
const mobileInsertTableRowsErrorKey = Key('mobile-insert-table-rows-error');
const mobileInsertTableNoPreviewKey = Key('mobile-insert-table-no-preview');
const mobileInsertTableCancelKey = Key('mobile-insert-table-cancel');
const mobileInsertTableInsertKey = Key('mobile-insert-table-insert');

/// The alert scrim (common.md: black alpha 140), as Add web link's.
const _scrim = Color(0x8C000000);

/// The field ring (the web-link field's alpha 31).
const _ring = Color(0x1FFFFCF0);

/// Inserts a table into [controller], the note field's controller, through
/// the "Insert table" dialog shown over [context] (Spec #327 R24, R26).
///
/// Opens nothing on a note the editor treats as read-only (R26). Otherwise
/// everything Insert needs is captured now, as Add web link does: the
/// provider container, the open note, the focus the tap found and the
/// field's value. Insert writes the table (#328's plan, placed after the
/// line the selection ends on) in one value write, at the selection
/// captured now, or the field's current selection when its text changed
/// while the dialog was open (a refill). Insert changes nothing when the
/// note became read-only or is no longer the open note. The focus the tap
/// found is given back when the dialog closes, unless Insert changed
/// nothing for either of those reasons.
Future<void> addTable(
  BuildContext context,
  TextEditingController controller,
) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final noteId = container.read(editorControllerProvider.notifier).activeNoteId;
  if (noteId == null || container.read(mobileEditorReadOnlyProvider(noteId))) {
    return;
  }
  final focus = FocusManager.instance.primaryFocus;
  final captured = controller.value;
  final form = await showGeneralDialog<InsertTableForm>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Cancel',
    barrierColor: _scrim,
    transitionDuration: const Duration(milliseconds: 150),
    pageBuilder: (context, _, _) => const InsertTableDialog(),
    transitionBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
  );
  if (form != null) {
    final open = stillOpenNoteId(container, noteId);
    if (open == null || container.read(mobileEditorReadOnlyProvider(open))) {
      return;
    }
    final now = controller.value;
    final selection = now.text == captured.text
        ? captured.selection
        : now.selection;
    final text = now.text;
    int? anchor;
    if (selection.isValid) {
      final at = selection.end.clamp(0, text.length);
      anchor = '\n'.allMatches(text.substring(0, at)).length;
    }
    final plan = form.plan(body: text, anchorLine: anchor, daily: false);
    if (plan != null) {
      controller.value = TextEditingValue(
        text: text.replaceRange(plan.start, plan.end, plan.replacement),
        selection: TextSelection.collapsed(offset: plan.caret),
      );
    }
  }
  if (focus != null && focus.context?.mounted == true && !focus.hasFocus) {
    focus.requestFocus();
  }
}

/// The "Insert table" alert (pack 333 M4-M6): Columns and Rows steppers,
/// Headers, the preview grid (or the no-preview box) and its caption, then
/// Cancel and Insert. It opens with no field focused and at the form's
/// defaults. Insert, enabled while the form is valid, closes it once with
/// the [InsertTableForm]; Cancel closes it with null. Return in Headers is
/// Insert while Insert is enabled, else it only drops the keyboard.
class InsertTableDialog extends StatefulWidget {
  const InsertTableDialog({super.key});

  @override
  State<InsertTableDialog> createState() => _InsertTableDialogState();
}

class _InsertTableDialogState extends State<InsertTableDialog> {
  var _form = const InsertTableForm();
  late final _columns = TextEditingController(text: _form.columnsText);
  late final _rows = TextEditingController(text: _form.rowsText);
  final _headers = TextEditingController();
  final _columnsFocus = FocusNode(debugLabel: 'insert-table-columns');
  final _rowsFocus = FocusNode(debugLabel: 'insert-table-rows');

  /// Set by the first Insert or Cancel: the dialog closes once.
  var _closed = false;

  @override
  void initState() {
    super.initState();
    _columnsFocus.addListener(_columnsBlur);
    _rowsFocus.addListener(_rowsBlur);
  }

  @override
  void dispose() {
    _columnsFocus.removeListener(_columnsBlur);
    _rowsFocus.removeListener(_rowsBlur);
    _columns.dispose();
    _rows.dispose();
    _headers.dispose();
    _columnsFocus.dispose();
    _rowsFocus.dispose();
    super.dispose();
  }

  void _columnsBlur() {
    if (!_columnsFocus.hasFocus) _update(_form.blurColumns());
  }

  void _rowsBlur() {
    if (!_rowsFocus.hasFocus) _update(_form.blurRows());
  }

  /// Takes [form] and shows its values in the Columns and Rows fields.
  void _update(InsertTableForm form) {
    if (!mounted) return;
    setState(() => _form = form);
    _show(_columns, form.columnsText);
    _show(_rows, form.rowsText);
  }

  static void _show(TextEditingController controller, String text) {
    if (controller.text == text) return;
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _close(InsertTableForm? form) {
    if (_closed) return;
    _closed = true;
    Navigator.of(context).pop(form);
  }

  void _insert() {
    if (_form.canInsert) _close(_form);
  }

  @override
  Widget build(BuildContext context) {
    final form = _form;
    final columnsError = form.columnsError;
    final rowsError = form.rowsError;
    final hint = OmType.sans(size: 13, height: 1.35, color: OmColors.fg2);
    final error = OmType.sans(size: 13, height: 1.35, color: OmColors.danger);
    final preview = form.preview;
    final caption = form.caption;
    final noPreview = form.noPreviewText;
    return KeyedSubtree(
      key: mobileInsertTableDialogKey,
      child: MobileAlert(
        title: 'Insert table',
        // Cancel and Insert stay shown above the keyboard (a 6-row
        // preview does not fit beside it).
        pinActions: true,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _NumberField(
                    label: 'Columns',
                    fieldKey: mobileInsertTableColumnsKey,
                    controller: _columns,
                    focusNode: _columnsFocus,
                    locked: form.columnsLocked,
                    invalid: columnsError != null,
                    onChanged: (text) => _update(_form.withColumnsText(text)),
                    minus: _Stepper(
                      key: mobileInsertTableColumnsMinusKey,
                      label: 'Fewer columns',
                      icon: LucideIcons.minus,
                      onTap: form.canDecrementColumns
                          ? () => _update(_form.stepColumns(-1))
                          : null,
                    ),
                    plus: _Stepper(
                      key: mobileInsertTableColumnsPlusKey,
                      label: 'More columns',
                      icon: LucideIcons.plus,
                      onTap: form.canIncrementColumns
                          ? () => _update(_form.stepColumns(1))
                          : null,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _NumberField(
                    label: 'Rows',
                    fieldKey: mobileInsertTableRowsKey,
                    controller: _rows,
                    focusNode: _rowsFocus,
                    locked: false,
                    invalid: rowsError != null,
                    onChanged: (text) => _update(_form.withRowsText(text)),
                    minus: _Stepper(
                      key: mobileInsertTableRowsMinusKey,
                      label: 'Fewer rows',
                      icon: LucideIcons.minus,
                      onTap: form.canDecrementRows
                          ? () => _update(_form.stepRows(-1))
                          : null,
                    ),
                    plus: _Stepper(
                      key: mobileInsertTableRowsPlusKey,
                      label: 'More rows',
                      icon: LucideIcons.plus,
                      onTap: form.canIncrementRows
                          ? () => _update(_form.stepRows(1))
                          : null,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            // An error line replaces both hints, full width (M6).
            if (columnsError != null || rowsError != null) ...[
              if (columnsError != null)
                Text(
                  columnsError,
                  key: mobileInsertTableColumnsErrorKey,
                  style: error,
                ),
              if (rowsError != null)
                Text(
                  rowsError,
                  key: mobileInsertTableRowsErrorKey,
                  style: error,
                ),
            ] else
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: Text(form.columnsHint, style: hint)),
                  const SizedBox(width: 8),
                  Expanded(child: Text(form.rowsHint, style: hint)),
                ],
              ),
            const SizedBox(height: 12),
            _HeadersField(
              controller: _headers,
              onChanged: (text) => _update(_form.withHeadersText(text)),
              onSubmitted: _insert,
            ),
            const SizedBox(height: 6),
            Text(
              'Comma-separated. Fills the header row and sets Columns.',
              style: hint,
            ),
            const SizedBox(height: 12),
            if (preview != null)
              _PreviewGrid(key: mobileInsertTablePreviewKey, shape: preview)
            else if (noPreview != null)
              _NoPreview(text: noPreview),
            if (caption != null) ...[
              const SizedBox(height: 6),
              Text(
                caption,
                key: mobileInsertTableCaptionKey,
                style: OmType.mono(size: 11, height: 1.2, color: OmColors.fg2),
              ),
            ],
          ],
        ),
        actions: [
          MobileAlertAction(
            key: mobileInsertTableCancelKey,
            label: 'Cancel',
            onTap: () => _close(null),
          ),
          MobileAlertAction(
            key: mobileInsertTableInsertKey,
            label: 'Insert',
            bold: true,
            onTap: form.canInsert ? _insert : null,
          ),
        ],
      ),
    );
  }
}

/// A labelled stepper field (pack 333): the label (15/1.2 `fg1`) above a
/// 50 high `surface3` r10 box (alpha 31 ring, `danger` while [invalid])
/// holding [minus], the value (JetBrains Mono 17, the number pad) and
/// [plus]. A [locked] field takes no typing and shows its value in `fg2`.
class _NumberField extends StatelessWidget {
  const _NumberField({
    required this.label,
    required this.fieldKey,
    required this.controller,
    required this.focusNode,
    required this.locked,
    required this.invalid,
    required this.onChanged,
    required this.minus,
    required this.plus,
  });

  final String label;
  final Key fieldKey;
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool locked;
  final bool invalid;
  final ValueChanged<String> onChanged;
  final Widget minus;
  final Widget plus;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ExcludeSemantics(
        child: Text(
          label,
          style: OmType.sans(size: 15, height: 1.2, color: OmColors.fg1),
        ),
      ),
      const SizedBox(height: 8),
      Container(
        height: 50,
        decoration: BoxDecoration(
          color: OmColors.surface3,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: invalid ? OmColors.danger : _ring),
        ),
        child: Row(
          children: [
            minus,
            Expanded(
              child: Center(
                child: Semantics(
                  label: label,
                  child: TextSelectionTheme(
                    data: TextSelectionThemeData(
                      cursorColor: OmColors.accent,
                      selectionColor: OmColors.selection,
                    ),
                    child: TextField(
                      key: fieldKey,
                      controller: controller,
                      focusNode: focusNode,
                      readOnly: locked,
                      maxLines: 1,
                      textAlign: TextAlign.center,
                      keyboardType: TextInputType.number,
                      textInputAction: TextInputAction.done,
                      autocorrect: false,
                      enableSuggestions: false,
                      onChanged: onChanged,
                      cursorColor: OmColors.accent,
                      style: OmType.mono(
                        size: 17,
                        height: 1.2,
                        color: locked ? OmColors.fg2 : OmColors.fg0,
                      ),
                      decoration: const InputDecoration.collapsed(
                        hintText: null,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            plus,
          ],
        ),
      ),
    ],
  );
}

/// A − or + stepper: a 44x48 target, one VoiceOver button named [label],
/// drawing [icon] 20 in `accent`, `fg3` while disabled (null [onTap]).
class _Stepper extends StatelessWidget {
  const _Stepper({
    super.key,
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final onTap = this.onTap;
    return Semantics(
      container: true,
      button: true,
      enabled: onTap != null,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 44,
          height: 48,
          child: Center(
            child: Icon(
              icon,
              size: 20,
              color: onTap != null ? OmColors.accent : OmColors.fg3,
            ),
          ),
        ),
      ),
    );
  }
}

/// The Headers field: "Headers · optional" over a 50 high `surface3` r10
/// box with the placeholder "Name, Date, Notes". Return runs [onSubmitted]
/// (and drops the keyboard).
class _HeadersField extends StatelessWidget {
  const _HeadersField({
    required this.controller,
    required this.onChanged,
    required this.onSubmitted,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ExcludeSemantics(
        child: Text.rich(
          TextSpan(
            text: 'Headers',
            style: OmType.sans(size: 15, height: 1.2, color: OmColors.fg1),
            children: [
              TextSpan(
                text: ' · optional',
                style: OmType.sans(size: 15, height: 1.2, color: OmColors.fg2),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 8),
      Container(
        constraints: const BoxConstraints(minHeight: 50),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: OmColors.surface3,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _ring),
        ),
        alignment: Alignment.centerLeft,
        child: Semantics(
          label: 'Headers',
          child: TextSelectionTheme(
            data: TextSelectionThemeData(
              cursorColor: OmColors.accent,
              selectionColor: OmColors.selection,
            ),
            child: TextField(
              key: mobileInsertTableHeadersKey,
              controller: controller,
              maxLines: 1,
              keyboardType: TextInputType.text,
              textInputAction: TextInputAction.done,
              onChanged: onChanged,
              onSubmitted: (_) => onSubmitted(),
              cursorColor: OmColors.accent,
              style: OmType.sans(size: 16, height: 1.2, color: OmColors.fg0),
              decoration: InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                hintText: 'Name, Date, Notes',
                hintStyle: OmType.sans(
                  size: 16,
                  height: 1.2,
                  color: OmColors.fg2,
                ),
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
              ),
            ),
          ),
        ),
      ),
    ],
  );
}

/// The preview grid (pack 333; pack 331's rule scaled): border 1 `line2`,
/// radius 4; a 24 high `surface3` header band with the names (JetBrains
/// Mono 700 12 `fg1`, pad h6); 20 high body rows with a 1 px `line2` rule
/// between them; equal columns. Past 8 columns or 6 rows, one more 24 wide
/// `…` column or 20 high `…` row.
class _PreviewGrid extends StatelessWidget {
  const _PreviewGrid({super.key, required this.shape});

  final TablePreviewShape shape;

  /// The `…` column's width.
  static const _moreWidth = 24.0;

  Widget _cells(Widget Function(int column) cell, {required Widget more}) =>
      Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var c = 0; c < shape.columns; c++) Expanded(child: cell(c)),
          if (shape.moreColumns) SizedBox(width: _moreWidth, child: more),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final rule = Container(height: 1, color: OmColors.line2);
    final more = Center(
      child: Text(
        '…',
        maxLines: 1,
        softWrap: false,
        style: OmType.mono(size: 12, height: 1.2, color: OmColors.fg2),
      ),
    );
    final name = OmType.mono(
      size: 12,
      weight: FontWeight.w700,
      height: 1.2,
      color: OmColors.fg1,
    );
    Widget body(Widget Function(int column) cell) =>
        SizedBox(height: 20, child: _cells(cell, more: more));
    return ExcludeSemantics(
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          border: Border.all(color: OmColors.line2),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 24,
              color: OmColors.surface3,
              child: _cells((c) {
                final header = shape.headers[c];
                if (header.isEmpty) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      header,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.clip,
                      style: name,
                    ),
                  ),
                );
              }, more: more),
            ),
            for (var r = 0; r < shape.rows; r++) ...[
              if (r > 0) rule,
              body((_) => const SizedBox.shrink()),
            ],
            if (shape.moreRows) ...[rule, body((_) => more)],
          ],
        ),
      ),
    );
  }
}

/// The box shown in place of the preview while a field is invalid: 67
/// high, a dashed (3 on, 3 off) 1 px `line3` r4 border, [text] centred in
/// Inter 12 `fg2`.
class _NoPreview extends StatelessWidget {
  const _NoPreview({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _DashedBorder(OmColors.line3),
    child: SizedBox(
      height: 67,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            text,
            key: mobileInsertTableNoPreviewKey,
            textAlign: TextAlign.center,
            style: OmType.sans(size: 12, height: 1.2, color: OmColors.fg2),
          ),
        ),
      ),
    ),
  );
}

/// A 1 px dashed (3 on, 3 off) rounded-rectangle border, radius 4.
class _DashedBorder extends CustomPainter {
  const _DashedBorder(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final outline = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(0.5),
          const Radius.circular(4),
        ),
      );
    for (final metric in outline.computeMetrics()) {
      for (var at = 0.0; at < metric.length; at += 6) {
        canvas.drawPath(metric.extractPath(at, at + 3), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorder oldDelegate) => oldDelegate.color != color;
}
