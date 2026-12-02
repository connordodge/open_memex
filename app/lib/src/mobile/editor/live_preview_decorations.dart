// WI #305 (Spec #299 Reqs 6, 11, 12, 20; rulings D6, D8, D11, D13, D16,
// D17): the decoration layer of the live-preview editor, stacked over the
// field: list glyphs, task checkboxes and quote bars drawn at the geometry
// of their hidden markers, for the lines in view plus one screen above and
// below. #306 adds block painters to the same host.
//
// Also the list-shaped parts of the field itself: the marker runs the
// controller draws (hidden, taking the room of their glyph), the caret
// clamp its `value` setter applies (D8) and the marker Backspace formatter
// (`inputFormatters[1]`, D6).
import 'dart:math' as math;
import 'dart:ui' as ui show BoxHeightStyle, LineMetrics;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../editor/editor_rows.dart' show SegmentSelection;
import '../../editor/markdown_lines.dart';
import '../markdown/markdown_styles.dart';
import '../read/read_blocks.dart' show readSpans, toggleTaskAt;
import 'list_markers.dart';

/// The Key of the decoration layer over the editor field (D11).
const mobileEditorDecorationsKey = Key('mobile-editor-decorations');

/// The Key of the checkbox target of the task on 0-based [line] of the
/// field's text (D11).
Key mobileEditorTaskKey(int line) => Key('mobile-editor-task-$line');

/// A task checkbox's diameter (#301's `MarkdownCheckbox`).
const double _checkboxSize = 22;

/// A checkbox target's side: at least 44 x 44 (D11).
const double _targetSize = 44;

// ---------------------------------------------------------------------------
// Marker runs (drawn by the field's controller)
// ---------------------------------------------------------------------------

/// One run of the field's text, `[start, end)`, and the style it draws in.
typedef MarkerRun = ({int start, int end, TextStyle style});

/// A hidden marker code unit: zero width and no height.
const TextStyle _hidden = TextStyle(
  fontSize: 0,
  letterSpacing: 0,
  wordSpacing: 0,
);

/// The x of an item line's text from the line's left edge, as the read view
/// lays its rows out (#301's metrics): a bullet or number's inset, marker box
/// and gap; a task's inset, checkbox and gap; a quote's bar and inset.
double _textLeft(
  MdLine line,
  MobileMarkdownStyles styles,
  double Function(String marker) markerWidth,
) {
  final inset = MobileMarkdownStyles.listInset(line.indent);
  switch (line.kind) {
    case MdLineKind.task:
      return inset + _checkboxSize + MobileMarkdownStyles.taskGap;
    case MdLineKind.quote:
      return MobileMarkdownStyles.quoteBarWidth +
          MobileMarkdownStyles.quoteInset;
    default:
      final box = math.max(
        MobileMarkdownStyles.markerBoxWidth,
        markerWidth(_markerText(line)),
      );
      return inset + box + styles.markerGap;
  }
}

/// The text a bullet or numbered line's glyph draws: `•`, or the number as
/// written and `.`.
String _markerText(MdLine line) => line.kind == MdLineKind.numbered
    ? MobileMarkdownStyles.numberedMarker(line.number!)
    : MobileMarkdownStyles.bulletGlyph;

/// The styles of item and quote lines in the field (Spec #299 Req 11): each
/// marker (indentation, marker and separator) is hidden and never revealed;
/// its last code unit is drawn transparent and as wide as the room the
/// read view gives the line's glyph, so the item's text starts where the
/// read view's does. On a task line that unit also makes the line at least
/// 44 tall (Req 6). A task's text is `fg2` once done (no strikethrough), a
/// quote's `fg1`.
class ListLineStyles {
  /// The styles for the field drawn in [context] with [fieldStyle] (its
  /// root style).
  ListLineStyles(BuildContext context, TextStyle? fieldStyle, this._text)
    : _styles = MobileMarkdownStyles.of(context),
      _scaler = MediaQuery.textScalerOf(context),
      _field = fieldStyle ?? const TextStyle();

  final MobileMarkdownStyles _styles;
  final TextScaler _scaler;
  final TextStyle _field;
  final String _text;

  /// The runs of item or quote line [line] (none for any other line).
  Iterable<MarkerRun> runsOf(MdLine line) sync* {
    if (!line.isItem) return;
    final textStart = line.textStart;
    if (textStart <= line.start || textStart > _text.length) return;
    final spacer = textStart - 1;
    if (spacer > line.start) {
      yield (start: line.start, end: spacer, style: _hidden);
    }
    final task = line.kind == MdLineKind.task;
    final width = _textLeft(
      line,
      _styles,
      (marker) => _advance(marker, _styles.marker, _scaler),
    );
    yield (
      start: spacer,
      end: textStart,
      style: _spacer(_text.substring(spacer, textStart), width, task: task),
    );
    if (line.contentEnd <= textStart) return;
    final color = switch (line.kind) {
      MdLineKind.task => _styles.taskText(done: line.done).color,
      MdLineKind.quote => _styles.quoteText.color,
      _ => null,
    };
    if (color != null) {
      yield (
        start: textStart,
        end: line.contentEnd,
        style: TextStyle(color: color),
      );
    }
  }

  /// The style of a marker's last code unit [unit]: transparent, [width]
  /// wide; on a task line [_taskSpacer] tall.
  TextStyle _spacer(String unit, double width, {required bool task}) {
    final base = task ? _taskSpacer(_field, _scaler) : _plainSpacer;
    final advance = _unitAdvance(unit, _field.merge(base), _scaler);
    return base.copyWith(letterSpacing: width - advance);
  }
}

/// A marker's last code unit on a bullet, numbered or quote line:
/// transparent, its own advance only (no spacing of the field's).
const TextStyle _plainSpacer = TextStyle(
  color: Colors.transparent,
  letterSpacing: 0,
  wordSpacing: 0,
);

/// A task line's marker's last code unit in the field drawn in [field] at
/// [scaler]: as [_plainSpacer], and at least
/// [MobileMarkdownStyles.taskRowHeight] tall (never below the field's line
/// height), its leading split evenly so the task's text sits mid-line.
TextStyle _taskSpacer(TextStyle field, TextScaler scaler) {
  final size = scaler.scale(field.fontSize ?? 14);
  return _plainSpacer.copyWith(
    height: math.max(
      MobileMarkdownStyles.taskRowHeight / size,
      field.height ?? 1,
    ),
    leadingDistribution: TextLeadingDistribution.even,
  );
}

/// How far below the top of a task marker's last code unit's box (in
/// [boxStyle], the field's selection box style) the centre of its line is,
/// in the field drawn in [field] at [scaler]. Lines are measured in the
/// frame of the field's own boxes, where a plain line's box is that line.
/// The text engine offsets a box's top from its line's by an amount that
/// depends on the font and the line's runs (and its bottom by the next
/// line's), so this measures it once per style on a probe laid out like
/// the field: a plain line, then a task's marker.
double _taskCentreShift(
  TextStyle field,
  TextScaler scaler,
  ui.BoxHeightStyle boxStyle,
) {
  _hookFonts();
  if (_shifts.length > 64) _shifts.clear();
  return _shifts.putIfAbsent((field, scaler, boxStyle), () {
    // Line 1 plain, line 2 a task's spacer: the first line is laid out
    // apart, so it is never measured.
    final painter = TextPainter(
      text: TextSpan(
        style: field,
        children: [
          const TextSpan(text: 'x\nx\n'),
          const TextSpan(text: '-', style: _hidden),
          TextSpan(text: ' ', style: _taskSpacer(field, scaler)),
          const TextSpan(text: 'x'),
        ],
      ),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      strutStyle: StrutStyle.disabled,
    )..layout();
    List<TextBox> boxOf(int offset) => painter.getBoxesForSelection(
      TextSelection(baseOffset: offset, extentOffset: offset + 1),
      boxHeightStyle: boxStyle,
    );
    final plain = boxOf(2);
    final spacer = boxOf(5);
    final lines = painter.computeLineMetrics();
    painter.dispose();
    if (plain.isEmpty || spacer.isEmpty || lines.length < 3) return 0;
    double top(ui.LineMetrics m) => m.baseline - m.ascent;
    final frame = plain.first.top - top(lines[1]);
    final task = lines[2];
    final taskTop = top(task) + frame;
    return taskTop + (task.ascent + task.descent) / 2 - spacer.first.top;
  });
}

final Map<(TextStyle, TextScaler, ui.BoxHeightStyle), double> _shifts = {};

/// Drawn widths by text, style and scaler (cleared when the system fonts
/// change).
final Map<(String, TextStyle, TextScaler, bool), double> _widths = {};
bool _fontsHooked = false;

/// Clears the measurement caches whenever the system fonts change.
void _hookFonts() {
  if (_fontsHooked) return;
  _fontsHooked = true;
  PaintingBinding.instance.systemFonts.addListener(() {
    _widths.clear();
    _shifts.clear();
  });
}

/// The drawn width of [text] in [style] at [scaler], as a Text lays it out.
double _advance(String text, TextStyle style, TextScaler scaler) =>
    _measure(text, style, scaler, unit: false);

/// The advance of code unit [unit] in [style] at [scaler] (its laid-out
/// box, so a space counts).
double _unitAdvance(String unit, TextStyle style, TextScaler scaler) =>
    _measure(unit, style, scaler, unit: true);

double _measure(
  String text,
  TextStyle style,
  TextScaler scaler, {
  required bool unit,
}) {
  _hookFonts();
  if (_widths.length > 256) _widths.clear();
  return _widths.putIfAbsent((text, style, scaler, unit), () {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    var width = painter.width;
    if (unit) {
      width = 0;
      for (final b in painter.getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: text.length),
      )) {
        width += b.right - b.left;
      }
    }
    painter.dispose();
    return width;
  });
}

// ---------------------------------------------------------------------------
// Caret clamp (D8) and marker Backspace (D6)
// ---------------------------------------------------------------------------

/// [next] with its selection clamped out of list and quote markers by
/// #303's `clampSelection` ([old] is the value before the write): selection
/// only, never the text; unchanged while [next] composes. The write that
/// ends a composing range is clamped, so a caret the IME left inside a
/// marker leaves it once composing is over (Req 9, 11). A caret the clamp
/// leaves at an item's text start is downstream.
TextEditingValue clampMarkerSelection(
  TextEditingValue old,
  TextEditingValue next,
) {
  final s = next.selection;
  final text = next.text;
  if (!s.isValid || s.end > text.length) return next;
  // A write that moves nothing after a write that was itself clamped keeps
  // the selection as it was. After a composing write it is clamped: that
  // write skipped the clamp.
  if (s == old.selection && text == old.text && old.composing.isCollapsed) {
    return next;
  }
  if (!_mayBeInMarker(text, s.baseOffset) &&
      !_mayBeInMarker(text, s.extentOffset)) {
    return next;
  }
  final o = old.selection;
  final clamped = clampSelection(
    text,
    o.isValid
        ? SegmentSelection(
            baseOffset: o.baseOffset,
            extentOffset: o.extentOffset,
          )
        : const SegmentSelection.collapsed(-1),
    SegmentSelection(baseOffset: s.baseOffset, extentOffset: s.extentOffset),
    composing: !next.composing.isCollapsed,
  );
  if (clamped.baseOffset == s.baseOffset &&
      clamped.extentOffset == s.extentOffset) {
    // A caret at an item's text start goes with the text (downstream),
    // never with the hidden marker before it (a tap there lands upstream).
    final atTextStart =
        s.isCollapsed &&
        s.affinity == TextAffinity.upstream &&
        next.composing.isCollapsed &&
        listMarkers(text).any((m) => m.textStart == s.extentOffset);
    return atTextStart
        ? next.copyWith(
            selection: s.copyWith(affinity: TextAffinity.downstream),
          )
        : next;
  }
  return next.copyWith(
    selection: TextSelection(
      baseOffset: clamped.baseOffset,
      extentOffset: clamped.extentOffset,
    ),
  );
}

/// Whether [offset] can lie in a marker: every code unit between its line's
/// start and it is one a marker is made of. (A cheap test before the clamp
/// parses the whole text.)
bool _mayBeInMarker(String text, int offset) {
  for (var i = offset - 1; i >= 0; i--) {
    final u = text.codeUnitAt(i);
    if (u == 0x0A) return true;
    if (!_isMarkerUnit(u)) return false;
  }
  return true;
}

bool _isMarkerUnit(int u) =>
    u == 0x20 || // space
    u == 0x09 || // tab
    u == 0x2D || // -
    u == 0x2A || // *
    u == 0x2B || // +
    u == 0x3E || // >
    u == 0x5B || // [
    u == 0x5D || // ]
    u == 0x78 || // x
    u == 0x58 || // X
    u == 0x2E || // .
    (u >= 0x30 && u <= 0x39); // digits

/// The field's marker Backspace (D6, `inputFormatters[1]`): a platform
/// Backspace at an item's text start removes its whole marker with its
/// indentation (#303's `markerBackspace`), the caret before the text. Any
/// other update, a whole-text replacement such as a paste included, passes
/// through unchanged, as does every update while either value composes.
final TextInputFormatter markerBackspaceFormatter =
    TextInputFormatter.withFunction((oldValue, newValue) {
      final edit = markerBackspace(
        _fieldValue(oldValue),
        _fieldValue(newValue),
      );
      if (edit == null) return newValue;
      final caret =
          edit.selection ??
          SegmentSelection.collapsed(edit.start + edit.replacement.length);
      return TextEditingValue(
        text: edit.apply(oldValue.text),
        selection: TextSelection(
          baseOffset: caret.baseOffset,
          extentOffset: caret.extentOffset,
        ),
      );
    });

MarkerFieldValue _fieldValue(TextEditingValue v) => (
  text: v.text,
  selection: SegmentSelection(
    baseOffset: v.selection.baseOffset,
    extentOffset: v.selection.extentOffset,
  ),
  composing: SegmentSelection(
    baseOffset: v.composing.start,
    extentOffset: v.composing.end,
  ),
);

// ---------------------------------------------------------------------------
// The decoration layer
// ---------------------------------------------------------------------------

/// The live-preview field area (D11, D16): [child] (the field) under the
/// decoration layer (Key [mobileEditorDecorationsKey]). The layer draws
/// each item line's glyph over its hidden marker (a bullet or number in
/// `fg2`, #301's checkbox, the quote bar) where the field lays the marker
/// out, following the field's scroll offset, for the lines in view plus
/// one screen height above and below only (Req 20).
///
/// Every decoration ignores pointers except the task checkbox targets
/// (Key [mobileEditorTaskKey], 44 x 44, opaque). A target's tap toggles
/// its task as one write of [controller] (D13), leaves the caret, focus and
/// keyboard as they are, takes one tap per frame, and does nothing while
/// [canToggle] is false (the note loading or read-only).
class LivePreviewDecorations extends StatefulWidget {
  const LivePreviewDecorations({
    super.key,
    required this.controller,
    required this.canToggle,
    required this.child,
  });

  /// The field's controller.
  final TextEditingController controller;

  /// Whether a checkbox tap may edit the note now.
  final bool Function() canToggle;

  /// The field (holding one EditableText).
  final Widget child;

  @override
  State<LivePreviewDecorations> createState() => _LivePreviewDecorationsState();
}

/// An item line: its 0-based line in the text and its classification.
typedef _Item = ({int line, MdLine md});

class _LivePreviewDecorationsState extends State<LivePreviewDecorations> {
  final _fieldKey = GlobalKey();
  RenderEditable? _editable;

  String? _itemsText;
  List<_Item> _items = const [];

  /// True from a checkbox toggle until the end of its frame: a second tap
  /// in the same frame is dropped.
  bool _toggling = false;

  /// True while a rebuild waits for the end of the frame.
  bool _rebuildQueued = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
    PaintingBinding.instance.systemFonts.addListener(_changed);
  }

  @override
  void didUpdateWidget(LivePreviewDecorations old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    PaintingBinding.instance.systemFonts.removeListener(_changed);
    super.dispose();
  }

  /// The field's text, selection, scroll or fonts changed: lay the
  /// decorations out again (after the frame when it changed mid-frame).
  void _changed() {
    if (!mounted) return;
    final binding = SchedulerBinding.instance;
    if (binding.schedulerPhase != SchedulerPhase.persistentCallbacks) {
      setState(() {});
      return;
    }
    if (_rebuildQueued) return;
    _rebuildQueued = true;
    binding.addPostFrameCallback((_) {
      _rebuildQueued = false;
      if (mounted) setState(() {});
    });
  }

  bool _onNotification(Notification n) {
    if (n is ScrollUpdateNotification || n is ScrollMetricsNotification) {
      _changed();
    }
    return false;
  }

  /// Toggles the task on [line] (one write of the controller, D13).
  void _toggle(int line) {
    if (_toggling || !widget.canToggle()) return;
    final controller = widget.controller;
    final next = toggleTaskAt(controller.text, line);
    if (next == null) return;
    _toggling = true;
    final binding = SchedulerBinding.instance;
    binding.addPostFrameCallback((_) => _toggling = false);
    binding.ensureVisualUpdate();
    controller.value = controller.value.copyWith(text: next);
  }

  /// The field's RenderEditable (null before it is laid out).
  RenderEditable? _findEditable() {
    final cached = _editable;
    if (cached != null && cached.attached) return cached;
    final root = _fieldKey.currentContext?.findRenderObject();
    RenderEditable? found;
    void visit(RenderObject o) {
      if (found != null) return;
      if (o is RenderEditable) {
        found = o;
        return;
      }
      o.visitChildren(visit);
    }

    if (root != null) visit(root);
    return _editable = found;
  }

  /// The item lines of [text], in line order.
  List<_Item> _itemsOf(String text) {
    if (identical(text, _itemsText) || text == _itemsText) return _items;
    _itemsText = text;
    return _items = [
      for (final (i, md) in classifyLines(text, atSegmentStart: true).indexed)
        if (md.isItem) (line: i, md: md),
    ];
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      NotificationListener<Notification>(
        onNotification: _onNotification,
        child: KeyedSubtree(key: _fieldKey, child: widget.child),
      ),
      Positioned.fill(
        // Taps on the layer count as taps on the field: they never take
        // its focus away.
        child: TextFieldTapRegion(
          child: LayoutBuilder(
            key: mobileEditorDecorationsKey,
            builder: _layer,
          ),
        ),
      ),
    ],
  );

  /// The decorations, laid out against the field's current geometry. Runs
  /// during layout: the field's text metrics are computed on demand, so they
  /// are this frame's whatever the order the two are laid out in.
  Widget _layer(BuildContext context, BoxConstraints constraints) {
    final re = _findEditable();
    final holder = _fieldKey.currentContext?.findRenderObject();
    if (re == null || !re.attached || !re.hasSize || holder is! RenderBox) {
      return const SizedBox.shrink();
    }
    final text = widget.controller.text;
    final items = _itemsOf(text);
    if (items.isEmpty) return const SizedBox.shrink();

    final toLayer = re.getTransformTo(holder);
    final viewport = MatrixUtils.transformRect(toLayer, Offset.zero & re.size);
    final left = MatrixUtils.transformPoint(toLayer, Offset.zero).dx;
    Rect inLayer(TextBox b) => MatrixUtils.transformRect(toLayer, b.toRect());

    // The lines within one screen height above and below the view.
    final screen = MediaQuery.sizeOf(context).height;
    final from = re
        .getPositionForPoint(re.localToGlobal(Offset(0, -screen)))
        .offset;
    final to = re
        .getPositionForPoint(
          re.localToGlobal(Offset(re.size.width, re.size.height + screen)),
        )
        .offset;
    var first = 0;
    var hi = items.length;
    while (first < hi) {
      final mid = (first + hi) >> 1;
      if (items[mid].md.end <= from) {
        first = mid + 1;
      } else {
        hi = mid;
      }
    }

    final styles = MobileMarkdownStyles.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final fieldStyle = re.text?.style ?? const TextStyle();
    final fieldHeight = fieldStyle.height;
    final markerStyle = fieldHeight == null
        ? styles.marker
        : styles.marker.copyWith(height: fieldHeight);
    final children = <Widget>[];

    for (var i = first; i < items.length; i++) {
      final (:line, :md) = items[i];
      if (md.start > to) break;
      final textStart = md.textStart;
      if (textStart <= md.start || textStart > text.length) continue;
      final boxes = re.getBoxesForSelection(
        TextSelection(baseOffset: textStart - 1, extentOffset: textStart),
      );
      if (boxes.isEmpty) continue;
      final row = inLayer(boxes.first);
      final inset = left + MobileMarkdownStyles.listInset(md.indent);

      switch (md.kind) {
        case MdLineKind.task:
          children.add(
            Positioned(
              left: inset + _checkboxSize / 2 - _targetSize / 2,
              top:
                  row.top +
                  _taskCentreShift(
                    fieldStyle,
                    scaler,
                    re.selectionHeightStyle,
                  ) -
                  _targetSize / 2,
              width: _targetSize,
              height: _targetSize,
              child: _TaskTarget(
                key: mobileEditorTaskKey(line),
                done: md.done,
                label: readSpans(text.substring(textStart, md.contentEnd))
                    .map((s) => s.text)
                    .join(),
                onTap: () => _toggle(line),
              ),
            ),
          );
        case MdLineKind.quote:
          var top = row.top;
          var bottom = row.bottom;
          if (md.contentEnd > textStart) {
            for (final b in re.getBoxesForSelection(
              TextSelection(baseOffset: textStart, extentOffset: md.contentEnd),
            )) {
              final r = inLayer(b);
              top = math.min(top, r.top);
              bottom = math.max(bottom, r.bottom);
            }
          }
          children.add(
            Positioned(
              left: left,
              top: top,
              width: MobileMarkdownStyles.quoteBarWidth,
              height: bottom - top,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: MobileMarkdownStyles.quoteDecoration,
                ),
              ),
            ),
          );
        default:
          final marker = _markerText(md);
          final width = math.max(
            MobileMarkdownStyles.markerBoxWidth,
            _advance(marker, styles.marker, scaler),
          );
          children.add(
            Positioned(
              left: inset,
              top: row.top,
              width: width,
              height: row.height,
              child: IgnorePointer(
                child: ExcludeSemantics(
                  child: Text(
                    marker,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.visible,
                    style: markerStyle,
                  ),
                ),
              ),
            ),
          );
      }
    }

    return ClipRect(
      clipper: _ViewportClip(
        Rect.fromLTRB(0, viewport.top, constraints.maxWidth, viewport.bottom),
      ),
      child: Stack(clipBehavior: Clip.none, children: children),
    );
  }
}

/// A task's checkbox target: #301's checkbox centred in a 44 x 44 opaque
/// box, one VoiceOver checkbox labelled by the task's text.
class _TaskTarget extends StatelessWidget {
  const _TaskTarget({
    super.key,
    required this.done,
    required this.label,
    required this.onTap,
  });

  final bool done;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    checked: done,
    label: label,
    onTap: onTap,
    excludeSemantics: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Center(child: MarkdownCheckbox(done: done)),
    ),
  );
}

/// Clips the layer to the field's viewport (its full width): decorations of
/// lines scrolled out of view neither paint nor take taps.
class _ViewportClip extends CustomClipper<Rect> {
  const _ViewportClip(this.rect);

  final Rect rect;

  @override
  Rect getClip(Size size) => rect;

  @override
  bool shouldReclip(_ViewportClip old) => old.rect != rect;
}
