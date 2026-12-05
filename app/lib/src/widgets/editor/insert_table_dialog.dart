// WI #331 (Spec #327 R11, R12, R15-R18, TD2, TD7; design pack
// design/325-table-insert/packs/331.md, boards D4, D5, D6, D10): the
// desktop Insert table dialog. It renders #328's `InsertTableForm` (every
// rule, copy and preview shape is the form's) and writes the table through
// the editor's insert seam (`attachEditorProvider`, `PlanInsertEditor`).
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../editor/insert_table_form.dart';
import '../../state/attach_controller.dart';
import '../../state/vault_access_state.dart';
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';

/// Shows the Insert table dialog (Key `insert-table-dialog`) over the note
/// open in the editor. Insert writes #328's table at #328's placement for
/// the editor's caret line at the moment Insert is pressed, as one edit and
/// one undo step; Cancel and Escape change nothing. With no note open it
/// shows nothing.
Future<void> showInsertTableDialog(BuildContext context) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final editor = container.read(attachEditorProvider);
  if (editor == null) return;
  await showDialog<void>(
    context: context,
    traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
    builder: (_) => _InsertTableDialog(
      container: container,
      session: editor.session,
      vault: container.read(currentVaultProvider),
    ),
  );
}

/// The dialog's fields, in Tab order.
enum _Field { columns, rows, headers }

class _InsertTableDialog extends StatefulWidget {
  const _InsertTableDialog({
    required this.container,
    required this.session,
    required this.vault,
  });

  final ProviderContainer container;

  /// The editor session (one note in one editor) the dialog opened over.
  final Object session;

  /// The vault open when the dialog opened.
  final VaultRef? vault;

  @override
  State<_InsertTableDialog> createState() => _InsertTableDialogState();
}

class _InsertTableDialogState extends State<_InsertTableDialog> {
  var _form = const InsertTableForm();

  /// Set by the first Insert (a press or Return): later ones do nothing.
  var _done = false;

  late final _columns = TextEditingController.fromValue(
    TextEditingValue(
      text: _form.columnsText,
      // Selected on open, so typing replaces it (R15).
      selection: TextSelection(
        baseOffset: 0,
        extentOffset: _form.columnsText.length,
      ),
    ),
  );
  late final _rows = TextEditingController(text: _form.rowsText);
  final _headers = TextEditingController();
  final _focus = {for (final f in _Field.values) f: FocusNode()};

  @override
  void initState() {
    super.initState();
    _focus[_Field.columns]!.addListener(_onColumnsFocus);
    _focus[_Field.rows]!.addListener(_onRowsFocus);
    _focus[_Field.headers]!.addListener(_onHeadersFocus);
  }

  @override
  void dispose() {
    _columns.dispose();
    _rows.dispose();
    _headers.dispose();
    for (final node in _focus.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _onColumnsFocus() {
    if (!_focus[_Field.columns]!.hasFocus) {
      _set(_form.blurColumns());
    } else {
      setState(() {});
    }
  }

  void _onRowsFocus() {
    if (!_focus[_Field.rows]!.hasFocus) {
      _set(_form.blurRows());
    } else {
      setState(() {});
    }
  }

  void _onHeadersFocus() => setState(() {});

  /// Shows [next], and the field texts it gives (digits only; Columns set
  /// by Headers while locked).
  void _set(InsertTableForm next) {
    if (!mounted) return;
    setState(() => _form = next);
    _sync(_columns, next.columnsText);
    _sync(_rows, next.rowsText);
  }

  static void _sync(TextEditingController controller, String text) {
    if (controller.text == text) return;
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  /// Insert (R12, R18): the caret line now is the anchor. With the note
  /// closed, another note shown, another vault open or the vault no longer
  /// writable, it changes nothing. Either way the dialog closes.
  void _insert() {
    if (_done || !_form.canInsert) return;
    _done = true;
    final container = widget.container;
    final editor = container.read(attachEditorProvider);
    final writable = container.read(vaultAccessProvider)?.canWrite ?? false;
    final same =
        editor != null &&
        identical(editor.session, widget.session) &&
        container.read(currentVaultProvider) == widget.vault;
    final anchor = same ? editor.caretLine : null;
    final form = _form;
    Navigator.of(context).pop();
    if (same && writable && editor is PlanInsertEditor) {
      (editor as PlanInsertEditor).insertPlan(
        (body, daily) =>
            form.plan(body: body, anchorLine: anchor, daily: daily),
      );
    }
  }

  /// Return in any field inserts when Insert is enabled; a key repeat
  /// never does (R18).
  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.enter &&
        key != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    final inField = _focus.values.any((node) => node.hasPrimaryFocus);
    if (!inField) return KeyEventResult.ignored;
    if (event is KeyDownEvent) _insert();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final form = _form;
    final columnsError = form.columnsError;
    final rowsError = form.rowsError;
    // Two error lines side by side share the row; one may push Rows right.
    final groupMax = columnsError != null && rowsError != null
        ? (_contentWidth - _timesWidth - 2 * _groupGap) / 2
        : _contentWidth - _timesWidth - 2 * _groupGap - _groupWidth;
    final preview = form.preview;
    final caption = form.caption;
    final noPreview = form.noPreviewText;
    return Dialog(
      key: const Key('insert-table-dialog'),
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: TextSelectionTheme(
          data: TextSelectionThemeData(
            cursorColor: OmColors.accent,
            selectionColor: OmColors.selection,
          ),
          child: FocusTraversalGroup(
            policy: OrderedTraversalPolicy(),
            child: Container(
              width: 420,
              // 24 from the outer edge: the 1 px border is inside it.
              padding: const EdgeInsets.all(23),
              decoration: BoxDecoration(
                color: OmColors.surface2,
                border: Border.all(color: OmColors.line2),
                borderRadius: BorderRadius.circular(10),
                boxShadow: const [
                  BoxShadow(
                    color: OmColors.dialogShadow,
                    offset: Offset(0, 12),
                    blurRadius: 32,
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Insert table',
                    style: OmType.sans(
                      size: 16,
                      weight: FontWeight.w600,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _NumberGroup(
                        maxWidth: groupMax,
                        label: 'Columns',
                        field: _NumberField(
                          fieldKey: const Key('insert-table-columns'),
                          semanticsLabel: 'Columns',
                          controller: _columns,
                          focusNode: _focus[_Field.columns]!,
                          order: 1,
                          autofocus: true,
                          locked: form.columnsLocked,
                          invalid: columnsError != null,
                          onChanged: (t) => _set(_form.withColumnsText(t)),
                        ),
                        minus: _Stepper(
                          stepperKey: const Key('insert-table-columns-minus'),
                          label: 'Fewer columns',
                          icon: LucideIcons.minus,
                          onPressed: form.canDecrementColumns
                              ? () => _set(_form.stepColumns(-1))
                              : null,
                        ),
                        plus: _Stepper(
                          stepperKey: const Key('insert-table-columns-plus'),
                          label: 'More columns',
                          icon: LucideIcons.plus,
                          onPressed: form.canIncrementColumns
                              ? () => _set(_form.stepColumns(1))
                              : null,
                        ),
                        hint: form.columnsHint,
                        error: columnsError,
                        errorKey: const Key('insert-table-columns-error'),
                      ),
                      const SizedBox(width: _groupGap),
                      Padding(
                        padding: const EdgeInsets.only(top: 24),
                        child: SizedBox(
                          width: _timesWidth,
                          child: Text(
                            '×',
                            textAlign: TextAlign.center,
                            style: OmType.sans(
                              size: 15,
                              height: 1.2,
                              color: OmColors.fg2,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: _groupGap),
                      _NumberGroup(
                        maxWidth: groupMax,
                        label: 'Rows',
                        field: _NumberField(
                          fieldKey: const Key('insert-table-rows'),
                          semanticsLabel: 'Rows',
                          controller: _rows,
                          focusNode: _focus[_Field.rows]!,
                          order: 2,
                          locked: false,
                          invalid: rowsError != null,
                          onChanged: (t) => _set(_form.withRowsText(t)),
                        ),
                        minus: _Stepper(
                          stepperKey: const Key('insert-table-rows-minus'),
                          label: 'Fewer rows',
                          icon: LucideIcons.minus,
                          onPressed: form.canDecrementRows
                              ? () => _set(_form.stepRows(-1))
                              : null,
                        ),
                        plus: _Stepper(
                          stepperKey: const Key('insert-table-rows-plus'),
                          label: 'More rows',
                          icon: LucideIcons.plus,
                          onPressed: form.canIncrementRows
                              ? () => _set(_form.stepRows(1))
                              : null,
                        ),
                        hint: form.rowsHint,
                        error: rowsError,
                        errorKey: const Key('insert-table-rows-error'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Text.rich(
                    TextSpan(
                      text: 'Headers',
                      style: OmType.sans(size: 13, height: 1.2),
                      children: [
                        TextSpan(
                          text: ' · optional',
                          style: OmType.sans(
                            size: 13,
                            height: 1.2,
                            color: OmColors.fg2,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  _HeadersField(
                    controller: _headers,
                    focusNode: _focus[_Field.headers]!,
                    onChanged: (t) => _set(_form.withHeadersText(t)),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Comma-separated. Fills the header row and sets Columns.',
                    style: _smallStyle(OmColors.fg2),
                  ),
                  const SizedBox(height: 18),
                  Text('PREVIEW', style: OmType.eyebrow()),
                  const SizedBox(height: 8),
                  if (preview != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: _PreviewGrid(shape: preview),
                    ),
                  if (noPreview != null) _NoPreview(text: noPreview),
                  if (caption != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      caption,
                      key: const Key('insert-table-caption'),
                      style: OmType.mono(
                        size: 11,
                        height: 1.2,
                        color: OmColors.fg2,
                      ),
                    ),
                  ],
                  const SizedBox(height: 24),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      FocusTraversalOrder(
                        order: const NumericFocusOrder(4),
                        child: _CancelButton(
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FocusTraversalOrder(
                        order: const NumericFocusOrder(5),
                        child: _InsertButton(
                          onPressed: form.canInsert ? _insert : null,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The dialog's content width: 420 less the padding (the border is
  /// inside it).
  static const double _contentWidth = 420 - 2 * 24;

  /// The `×` column between the groups.
  static const double _timesWidth = 9.19;

  /// The gap on each side of the `×`.
  static const double _groupGap = 14;

  /// A group's width with its hint (the stepper row: 28 + 6 + 48 + 6 + 28).
  static const double _groupWidth = 116;
}

/// A tap outside a field changes nothing.
void _keepFocus(PointerDownEvent _) {}

/// Hint, help and error lines: `OmType.sans(size: 12, height: 1.4)`.
TextStyle _smallStyle(Color color) =>
    OmType.sans(size: 12, height: 1.4, color: color);

/// One of the Columns and Rows groups: label, stepper row, then the hint or
/// the error line in its place. At least 116 wide; an error line widens it
/// up to [maxWidth], then wraps.
class _NumberGroup extends StatelessWidget {
  const _NumberGroup({
    required this.maxWidth,
    required this.label,
    required this.field,
    required this.minus,
    required this.plus,
    required this.hint,
    required this.error,
    required this.errorKey,
  });

  final double maxWidth;
  final String label;
  final Widget field;
  final Widget minus;
  final Widget plus;
  final String hint;
  final String? error;
  final Key errorKey;

  @override
  Widget build(BuildContext context) {
    final error = this.error;
    return ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: _InsertTableDialogState._groupWidth,
        maxWidth: math.max(_InsertTableDialogState._groupWidth, maxWidth),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: OmType.sans(size: 13, height: 1.2)),
          const SizedBox(height: 6),
          SizedBox(
            height: 28,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                minus,
                const SizedBox(width: 6),
                field,
                const SizedBox(width: 6),
                plus,
              ],
            ),
          ),
          const SizedBox(height: 6),
          if (error == null)
            Text(hint, style: _smallStyle(OmColors.fg2))
          else
            // A live region: VoiceOver reads the error when it appears.
            Semantics(
              container: true,
              liveRegion: true,
              child: Text(
                error,
                key: errorKey,
                style: _smallStyle(OmColors.danger),
              ),
            ),
        ],
      ),
    );
  }
}

/// The Columns or Rows value field, 48x28: digits, centred. [locked]: set
/// by Headers, not editable and out of the Tab order.
class _NumberField extends StatelessWidget {
  const _NumberField({
    required this.fieldKey,
    required this.semanticsLabel,
    required this.controller,
    required this.focusNode,
    required this.order,
    required this.locked,
    required this.invalid,
    required this.onChanged,
    this.autofocus = false,
  });

  final Key fieldKey;

  /// The field's VoiceOver name, the visible label above it.
  final String semanticsLabel;
  final TextEditingController controller;
  final FocusNode focusNode;
  final double order;
  final bool locked;
  final bool invalid;
  final ValueChanged<String> onChanged;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final Color border;
    if (locked) {
      border = OmColors.line1;
    } else if (invalid) {
      border = OmColors.danger;
    } else if (focusNode.hasFocus) {
      border = OmColors.accent;
    } else {
      border = OmColors.line3;
    }
    return FocusTraversalOrder(
      order: NumericFocusOrder(order),
      child: Container(
        width: 48,
        height: 28,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: locked ? OmColors.surface2 : OmColors.surface1,
          border: Border.all(color: border),
          borderRadius: BorderRadius.circular(6),
        ),
        // One VoiceOver node: the field named by its visible label.
        child: MergeSemantics(
          child: Semantics(
            label: semanticsLabel,
            child: TextField(
              key: fieldKey,
              controller: controller,
              focusNode: focusNode,
              autofocus: autofocus,
              readOnly: locked,
              canRequestFocus: !locked,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              maxLines: 1,
              style: OmType.mono(
                size: 13,
                height: 1.2,
                color: locked ? OmColors.fg2 : OmColors.fg0,
              ),
              decoration: const InputDecoration.collapsed(hintText: null),
              onChanged: onChanged,
              // A click elsewhere in the dialog (a stepper, a disabled Insert)
              // keeps the field focused; outside it is the barrier, which
              // closes the dialog.
              onTapOutside: _keepFocus,
            ),
          ),
        ),
      ),
    );
  }
}

/// The Headers field: 32 high, the `Name, Date, Notes` placeholder; its
/// border is the accent while focused or filled.
class _HeadersField extends StatelessWidget {
  const _HeadersField({
    required this.controller,
    required this.focusNode,
    required this.onChanged,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final active = focusNode.hasFocus || controller.text.isNotEmpty;
    return FocusTraversalOrder(
      order: const NumericFocusOrder(3),
      child: Container(
        height: 32,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: OmColors.surface1,
          border: Border.all(color: active ? OmColors.accent : OmColors.line3),
          borderRadius: BorderRadius.circular(6),
        ),
        // One VoiceOver node: the field named by its visible label.
        child: MergeSemantics(
          child: Semantics(
            label: 'Headers',
            child: TextField(
              key: const Key('insert-table-headers'),
              controller: controller,
              focusNode: focusNode,
              maxLines: 1,
              style: OmType.sans(size: 13, height: 1.2),
              decoration: InputDecoration.collapsed(
                hintText: 'Name, Date, Notes',
                hintStyle: OmType.sans(
                  size: 13,
                  height: 1.2,
                  color: OmColors.fg2,
                ),
              ),
              onChanged: onChanged,
              // A click elsewhere in the dialog (a stepper, a disabled Insert)
              // keeps the field focused; outside it is the barrier, which
              // closes the dialog.
              onTapOutside: _keepFocus,
            ),
          ),
        ),
      ),
    );
  }
}

/// A − or + stepper, 28x28: pointer and VoiceOver only (never focused).
/// Disabled ([onPressed] null): the locked look.
class _Stepper extends StatelessWidget {
  const _Stepper({
    required this.stepperKey,
    required this.label,
    required this.icon,
    required this.onPressed,
  });

  final Key stepperKey;
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Semantics(
      key: stepperKey,
      container: true,
      button: true,
      enabled: enabled,
      label: label,
      onTap: onPressed,
      excludeSemantics: true,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: GestureDetector(
          onTap: onPressed,
          child: Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: enabled ? OmColors.surface3 : OmColors.surface2,
              border: Border.all(
                color: enabled ? OmColors.line2 : OmColors.line1,
              ),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Icon(
              icon,
              size: 14,
              color: enabled ? OmColors.fg1 : OmColors.fg3,
            ),
          ),
        ),
      ),
    );
  }
}

/// `Cancel`: a text button, 40 high, the accent.
class _CancelButton extends StatelessWidget {
  const _CancelButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
    key: const Key('insert-table-cancel'),
    onPressed: onPressed,
    style: TextButton.styleFrom(
      minimumSize: const Size(0, 40),
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      foregroundColor: OmColors.accent,
      textStyle: OmType.sans(size: 14, weight: FontWeight.w500),
    ),
    child: const Text('Cancel'),
  );
}

/// `Insert`: the accent pill, 40 high; disabled ([onPressed] null) it is
/// `fg0` at 12% with `fg0` at 38% text.
class _InsertButton extends StatelessWidget {
  const _InsertButton({required this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
    key: const Key('insert-table-insert'),
    onPressed: onPressed,
    style: TextButton.styleFrom(
      minimumSize: const Size(0, 40),
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      shape: const StadiumBorder(),
      backgroundColor: OmColors.accent,
      foregroundColor: OmColors.accentFg,
      disabledBackgroundColor: OmColors.fg0.withAlpha(0x1F),
      disabledForegroundColor: OmColors.fg0.withAlpha(0x61),
      textStyle: OmType.sans(size: 14, weight: FontWeight.w500),
    ),
    child: const Text('Insert'),
  );
}

/// The preview grid (Key `insert-table-preview`, L22): 372 wide with its
/// border; a 22 high header band holding the names, body rows 18 high with
/// a 1 px rule between rows; a trailing `…` column 28 wide and `…` row when
/// [shape] says so.
class _PreviewGrid extends StatelessWidget {
  const _PreviewGrid({required this.shape});

  final TablePreviewShape shape;

  static const double _inner = 370;
  static const double _moreWidth = 28;
  static const double _bandHeight = 22;
  static const double _rowHeight = 18;

  @override
  Widget build(BuildContext context) {
    final more = shape.moreColumns;
    final width = (_inner - (more ? _moreWidth : 0)) / shape.columns;
    Widget row(double height, List<Widget> cells, [Widget? last]) => SizedBox(
      height: height,
      child: Row(
        children: [
          for (final cell in cells) SizedBox(width: width, child: cell),
          if (more) SizedBox(width: _moreWidth, child: last),
        ],
      ),
    );
    const ellipsis = _Ellipsis();
    final rule = Container(height: 1, color: OmColors.line2);
    final body = shape.rows + (shape.moreRows ? 1 : 0);
    return Container(
      key: const Key('insert-table-preview'),
      width: _inner + 2,
      decoration: BoxDecoration(
        border: Border.all(color: OmColors.line2),
        borderRadius: BorderRadius.circular(4),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ColoredBox(
              color: OmColors.surface3,
              child: row(_bandHeight, [
                for (final name in shape.headers) _HeaderName(name: name),
              ], ellipsis),
            ),
            for (var i = 0; i < body; i++) ...[
              if (i > 0) rule,
              if (i < shape.rows)
                row(_rowHeight, [
                  for (var c = 0; c < shape.columns; c++) const SizedBox(),
                ], ellipsis)
              else
                row(_rowHeight, [
                  for (var c = 0; c < shape.columns; c++) ellipsis,
                ], ellipsis),
            ],
          ],
        ),
      ),
    );
  }
}

/// A header band cell: the name raw, left-aligned, never wrapped.
class _HeaderName extends StatelessWidget {
  const _HeaderName({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    if (name.isEmpty) return const SizedBox();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Text(
        name,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.clip,
        style: OmType.mono(
          size: 11,
          weight: FontWeight.w700,
          height: 2,
          color: OmColors.fg1,
        ),
      ),
    );
  }
}

/// A `…` cell: centred, regular weight, `fg2`.
class _Ellipsis extends StatelessWidget {
  const _Ellipsis();

  @override
  Widget build(BuildContext context) => Center(
    child: Text(
      '…',
      maxLines: 1,
      softWrap: false,
      style: OmType.mono(size: 11, height: 1.2, color: OmColors.fg2),
    ),
  );
}

/// The No preview box (Key `insert-table-no-preview`): 370x66, a dashed
/// `line3` border, the form's text centred.
class _NoPreview extends StatelessWidget {
  const _NoPreview({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: CustomPaint(
      key: const Key('insert-table-no-preview'),
      painter: _DashedBorder(color: OmColors.line3),
      child: SizedBox(
        width: 370,
        height: 66,
        child: Center(
          child: Text(
            text,
            style: OmType.sans(size: 12, height: 1.2, color: OmColors.fg2),
          ),
        ),
      ),
    ),
  );
}

/// A 1 px dashed (3 on, 3 off) rounded border.
class _DashedBorder extends CustomPainter {
  const _DashedBorder({required this.color});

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
      for (var d = 0.0; d < metric.length; d += 6) {
        canvas.drawPath(metric.extractPath(d, d + 3), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorder old) => old.color != color;
}
