// WI #305 (Spec #299 Reqs 6, 11, 12, 20; rulings D6, D8, D11, D13, D16,
// D17): the decoration layer of the live-preview editor, stacked over the
// field: list glyphs, task checkboxes and quote bars drawn at the geometry
// of their hidden markers, for the lines in view plus one screen above and
// below.
//
// WI #306 (Spec #299 Reqs 4, 8, 14-16, 20; D11, D13): the block lines, for
// the same band of lines. Painted behind the field's text: fenced code
// blocks' code boxes, horizontal rules and transclusion lines' excerpt
// glyphs (none takes a press). Over the field: each image line's image
// block (the read view's `ReadImage`), the only block that takes presses.
//
// Also the list-shaped parts of the field itself: the marker runs the
// controller draws (hidden, taking the room of their glyph), the caret
// clamp its `value` setter applies (D8) and the marker Backspace formatter
// (`inputFormatters[1]`, D6).
import 'dart:math' as math;
import 'dart:ui' as ui show BoxHeightStyle, LineMetrics;

import 'package:flutter/gestures.dart' show kLongPressTimeout, kTouchSlop;
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../editor/editor_rows.dart' show SegmentSelection;
import '../../editor/markdown_lines.dart';
import '../../theme/colors.dart';
import '../markdown/markdown_styles.dart';
import '../read/read_blocks.dart' show readSpans, toggleTaskAt;
import '../read/read_image.dart' show ReadImage, mobileReadImageRetryKey;
import 'list_markers.dart';
import 'live_preview_controller.dart';
import 'live_preview_model.dart';
import 'mobile_editor.dart' show MobileEditor;

/// The Key of the decoration layer over the editor field (D11).
const mobileEditorDecorationsKey = Key('mobile-editor-decorations');

/// The Key of the checkbox target of the task on 0-based [line] of the
/// field's text (D11).
Key mobileEditorTaskKey(int line) => Key('mobile-editor-task-$line');

/// The Key of the image block of the image line on 0-based [line] of the
/// field's text (D11).
Key mobileEditorImageKey(int line) => Key('mobile-editor-image-$line');

/// The excerpt glyph's size before the text scale.
const double _excerptGlyphSize = 16;

/// The gap between the excerpt glyph and the title.
const double _excerptGlyphGap = 6;

/// The excerpt glyph's drawn size at [scaler].
double _excerptGlyphSide(TextScaler scaler) => scaler.scale(_excerptGlyphSize);

/// The room a transclusion line's title starts after at [scaler]: the
/// excerpt glyph and its gap (taken by the hidden `[` before the title).
double excerptGlyphRoom(TextScaler scaler) =>
    _excerptGlyphSide(scaler) + _excerptGlyphGap;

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
    _depths.clear();
  });
}

/// How far below the bottom of the line above's terminator box a hidden
/// line's terminator box ends, in the field drawn in [field] at [scaler]
/// with [boxStyle] (the field's selection box style): measured once per
/// style on a probe laid out like the field, a plain line then a hidden
/// one (the first line is laid out apart, so it is never measured).
double _hiddenLineDepth(
  TextStyle field,
  TextScaler scaler,
  ui.BoxHeightStyle boxStyle,
) {
  _hookFonts();
  if (_depths.length > 64) _depths.clear();
  return _depths.putIfAbsent((field, scaler, boxStyle), () {
    final painter = TextPainter(
      text: TextSpan(
        style: field,
        children: const [
          TextSpan(text: 'x\nx\n'),
          TextSpan(text: '-', style: _hidden),
          TextSpan(text: '\nx'),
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
    final above = boxOf(3);
    final hidden = boxOf(5);
    painter.dispose();
    if (above.isEmpty || hidden.isEmpty) return 0;
    return math.max(hidden.last.bottom - above.last.bottom, 0);
  });
}

final Map<(TextStyle, TextScaler, ui.BoxHeightStyle), double> _depths = {};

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
/// Behind the field's text it paints each fenced code block's code box, each
/// horizontal rule and each transclusion line's excerpt glyph; over it, each
/// image line's image block (Key [mobileEditorImageKey], the field's width,
/// as tall as its line), offstage while its line is revealed (#306).
///
/// Every decoration ignores pointers except the task checkbox targets
/// (Key [mobileEditorTaskKey], 44 x 44, opaque) and the image blocks: a tap
/// on a picture puts the caret at the end of its line and gives the field
/// focus; a tap on its Retry retries; a drag on it still scrolls the field. A target's tap toggles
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

  /// Ticks when the field scrolls: the block painter repaints.
  final _scrolled = ValueNotifier<int>(0);

  /// The GlobalKey of the read view image of each Attachment path laid out
  /// (#306): its picture survives the line numbers above it changing.
  final Map<String, GlobalKey> _imageKeys = {};

  /// The image block heights laid out this frame, by Attachment path, to
  /// apply after it.
  final Map<String, double> _sized = {};

  /// The wrapper laid out just before the field: it applies
  /// [_pendingCorrection].
  final _correctKey = GlobalKey();

  /// The change of the field's scroll offset owed to image lines above its
  /// view changing height, applied in the next layout before the field's.
  double _pendingCorrection = 0;

  /// The excerpt glyph, laid out at its last size (the painted picture
  /// keeps its paragraph, so it lives until the size changes).
  TextPainter? _glyph;

  /// The excerpt glyph at [scaler].
  TextPainter _excerptGlyph(TextScaler scaler) {
    final side = _excerptGlyphSide(scaler);
    final cached = _glyph;
    if (cached != null && cached.text?.style?.fontSize == side) return cached;
    cached?.dispose();
    return _glyph = _excerptGlyphPainter(side);
  }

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
    _scrolled.dispose();
    _glyph?.dispose();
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
      _scrolled.value++;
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
        // The code boxes, rules and excerpt glyphs, behind the text (#306).
        child: CustomPaint(
          painter: _BlockPainter(
            this,
            screen: MediaQuery.sizeOf(context).height,
            scaler: MediaQuery.textScalerOf(context),
            repaint: Listenable.merge([widget.controller, _scrolled]),
          ),
          child: _BeforeLayout(
            key: _correctKey,
            onLayout: _applyCorrection,
            child: KeyedSubtree(key: _fieldKey, child: widget.child),
          ),
        ),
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
    // The lines within one screen height above and below the view.
    final screen = MediaQuery.sizeOf(context).height;
    final frame = _frameFor(screen);
    if (frame == null) return const SizedBox.shrink();
    final _Frame(:re, :from, :to, :viewport, :left) = frame;
    final inLayer = frame.inLayer;
    final text = widget.controller.text;
    final items = _itemsOf(text);
    final children = <Widget>[];
    _addImageBlocks(children, frame, screen);
    if (items.isEmpty && children.isEmpty) return const SizedBox.shrink();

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

  // ------------------------------------------------------------- #306 blocks

  /// The field's geometry now, for the lines within [screen] above and
  /// below its view; null before it is laid out.
  _Frame? _frameFor(double screen) {
    final re = _findEditable();
    final holder = _fieldKey.currentContext?.findRenderObject();
    if (re == null || !re.attached || !re.hasSize || holder is! RenderBox) {
      return null;
    }
    final from = re
        .getPositionForPoint(re.localToGlobal(Offset(0, -screen)))
        .offset;
    final to = re
        .getPositionForPoint(
          re.localToGlobal(Offset(re.size.width, re.size.height + screen)),
        )
        .offset;
    return _Frame(re, re.getTransformTo(holder), from, to);
  }

  /// Adds the image block of each image line of [frame]'s band to
  /// [children] (D11, D13): the read view's image at the field's width at
  /// its line's top, kept offstage (its picture kept) while its line is
  /// revealed. A block's picture loads once the block comes within half of
  /// [screen] of the view and stays while the block is laid out; until then
  /// the block (clipped out of sight) is only its line's reserved height.
  void _addImageBlocks(List<Widget> children, _Frame frame, double screen) {
    final live = widget.controller;
    final used = <String>{};
    if (live is LivePreviewController) {
      final lines = live.previewLines;
      final revealed = live.revealedLines;
      final geometry = _LineGeometry(frame.re, lines, revealed, live);
      final noteId =
          context.findAncestorWidgetOfExactType<MobileEditor>()?.noteId ?? '';
      final last = _lineIndexAt(lines, frame.to);
      for (var i = _lineIndexAt(lines, frame.from); i <= last; i++) {
        final line = lines[i];
        final image = line.image;
        if (line.kind != PreviewLineKind.imageLine || image == null) continue;
        final top = geometry.top(i);
        if (top == null) continue;
        final path = image.target.path;
        final reserved = live.imageBlockHeight(path);
        final near =
            top + reserved >= -screen / 2 &&
            top <= frame.re.size.height + screen / 2;
        final Widget picture;
        if (near || _imageKeys.containsKey(path)) {
          // One picture per path keeps its state across line changes.
          final key = used.add(path)
              ? _imageKeys.putIfAbsent(path, GlobalKey.new)
              : null;
          picture = _ReportSize(
            onSize: (size) => _imageSized(path, size.height),
            child: ReadImage(
              key: key,
              noteId: noteId,
              path: path,
              name: image.target.name,
            ),
          );
        } else {
          picture = SizedBox(height: reserved);
        }
        final rect = MatrixUtils.transformRect(
          frame.toLayer,
          Rect.fromLTWH(0, top, frame.re.size.width, 0),
        );
        final end = line.contentEnd;
        children.add(
          Positioned(
            left: rect.left,
            top: rect.top,
            width: rect.width,
            child: _HitThrough(
              child: Offstage(
                offstage: revealed.contains(i),
                child: _ImageBlock(
                  key: mobileEditorImageKey(i),
                  onTap: () => _tapImage(end),
                  child: picture,
                ),
              ),
            ),
          ),
        );
      }
    }
    _imageKeys.removeWhere((path, _) => !used.contains(path));
  }

  /// The image block of the Attachment at [path] was laid out [height]
  /// tall (its picture loaded, failed or changed width). Called during
  /// layout: the heights of a frame are applied together after it.
  void _imageSized(String path, double height) {
    final first = _sized.isEmpty;
    _sized[path] = height;
    if (first) SchedulerBinding.instance.addPostFrameCallback(_applySizes);
  }

  /// Gives the image lines the block heights laid out in the frame. The
  /// field's scroll offset moves by the change of each such line starting
  /// above its view (never above the start of the text), so the text below
  /// those lines stays where it is on screen. The offset moves in the next
  /// layout, just before the field lays its text out with the new heights.
  void _applySizes(Duration _) {
    final sized = Map.of(_sized);
    _sized.clear();
    final live = widget.controller;
    if (!mounted || live is! LivePreviewController) return;
    final re = _findEditable();
    if (re != null && re.attached && re.hasSize && re.offset.hasPixels) {
      final lines = live.previewLines;
      final geometry = _LineGeometry(re, lines, live.revealedLines, live);
      final viewTop = re.getPositionForPoint(re.localToGlobal(Offset.zero));
      final last = math.min(
        _lineIndexAt(lines, viewTop.offset),
        lines.length - 1,
      );
      var correction = 0.0;
      for (var i = 0; i <= last; i++) {
        final path = lines[i].image?.target.path;
        final height = sized[path];
        if (path == null || height == null) continue;
        final delta = height - live.imageBlockHeight(path);
        if (delta.abs() < 0.01 || geometry._reserved(i) == null) continue;
        final top = geometry.top(i);
        if (top == null || top >= 0) continue;
        correction += delta;
      }
      if (correction != 0) {
        _pendingCorrection += correction;
        _correctKey.currentContext?.findRenderObject()?.markNeedsLayout();
      }
    }
    for (final MapEntry(key: path, value: height) in sized.entries) {
      live.reportImageBlockHeight(path, height);
    }
  }

  /// Moves the field's scroll offset by [_pendingCorrection] (never above
  /// the start of the text). Runs during layout, before the field's own
  /// layout and after the frame's animation ticks: a running fling's tick
  /// has set its position, and the field's layout then restarts the fling
  /// from the corrected one.
  void _applyCorrection() {
    final correction = _pendingCorrection;
    _pendingCorrection = 0;
    if (correction == 0) return;
    final re = _findEditable();
    if (re == null || !re.attached || !re.offset.hasPixels) return;
    final offset = re.offset;
    final clamped = math.max(correction, -offset.pixels);
    if (clamped != 0) offset.correctBy(clamped);
  }

  /// A tap on an image block: the caret at [offset] (its line's end) and
  /// the focus to the field, which reveals the line (Req 15). The text
  /// never changes. Does nothing while [LivePreviewDecorations.canToggle]
  /// is false (the note loading or read-only).
  void _tapImage(int offset) {
    if (!widget.canToggle()) return;
    final controller = widget.controller;
    controller.selection = TextSelection.collapsed(
      offset: math.min(offset, controller.text.length),
    );
    _editableState()?.requestKeyboard();
  }

  /// The field's EditableText state, or null.
  EditableTextState? _editableState() {
    EditableTextState? found;
    void visit(Element e) {
      if (found != null) return;
      if (e is StatefulElement && e.state is EditableTextState) {
        found = e.state as EditableTextState;
        return;
      }
      e.visitChildren(visit);
    }

    final root = _fieldKey.currentContext;
    if (root is Element) root.visitChildren(visit);
    return found;
  }

  /// Paints the band's code boxes, rules and excerpt glyphs behind the
  /// field's text (Reqs 4, 16, 20), clipped to the field's viewport. None
  /// takes a press (D11).
  void _paintBlocks(
    Canvas canvas,
    Size size,
    double screen,
    TextScaler scaler,
  ) {
    final live = widget.controller;
    if (live is! LivePreviewController) return;
    final frame = _frameFor(screen);
    if (frame == null) return;
    final lines = live.previewLines;
    if (lines.isEmpty) return;
    final revealed = live.revealedLines;
    final geometry = _LineGeometry(frame.re, lines, revealed, live);
    final width = frame.re.size.width;
    Rect inLayer(Rect r) => MatrixUtils.transformRect(frame.toLayer, r);

    canvas
      ..save()
      ..clipRect(
        Rect.fromLTRB(0, frame.viewport.top, size.width, frame.viewport.bottom),
      );
    var i = _lineIndexAt(lines, frame.from);
    // A code block the band starts in is drawn from its opening fence.
    while (i > 0 &&
        (lines[i].kind == PreviewLineKind.fenceInside ||
            lines[i].kind == PreviewLineKind.fenceClose)) {
      i--;
    }
    final last = _lineIndexAt(lines, frame.to);
    for (; i <= last; i++) {
      final line = lines[i];
      switch (line.kind) {
        case PreviewLineKind.fenceOpen:
          // Its closing fence, else (unclosed) its last code line.
          var end = i + 1;
          while (end < lines.length &&
              lines[end].kind == PreviewLineKind.fenceInside) {
            end++;
          }
          if (end == lines.length ||
              lines[end].kind != PreviewLineKind.fenceClose) {
            end--;
          }
          final top = geometry.top(i);
          final bottom = geometry.bottom(end);
          if (top != null && bottom != null && bottom > top) {
            const pad = MobileMarkdownStyles.codeBlockPadding;
            _paintCodeBox(
              canvas,
              inLayer(Rect.fromLTRB(-pad, top, width + pad, bottom)),
            );
          }
          i = end;
        case PreviewLineKind.rule:
          if (revealed.contains(i)) continue;
          final top = geometry.top(i);
          final bottom = geometry.bottom(i);
          if (top == null || bottom == null) continue;
          final y = (top + bottom) / 2;
          canvas.drawRect(
            inLayer(Rect.fromLTWH(0, y - _ruleThickness / 2, width, 1)),
            Paint()..color = OmColors.line2,
          );
        case PreviewLineKind.transclusionLine:
          if (revealed.contains(i)) continue;
          for (final token in line.tokens) {
            if (token.kind != PreviewTokenKind.transclusion) continue;
            final title = token.shown;
            if (title.isEmpty) break;
            final boxes = frame.re.getBoxesForSelection(
              TextSelection(
                baseOffset: title.start,
                extentOffset: title.start + 1,
              ),
            );
            if (boxes.isEmpty) break;
            // At the line's left edge, centred on the title's row.
            final row = inLayer(boxes.first.toRect());
            final glyph = _excerptGlyph(scaler);
            glyph.paint(
              canvas,
              Offset(frame.left, row.center.dy - glyph.height / 2),
            );
            break;
          }
        default:
          break;
      }
    }
    canvas.restore();
  }
}

/// A rule's thickness (the read view's `Divider`).
const double _ruleThickness = 1;

/// Paints the read view's code box (`codeBlockDecoration`) over [rect].
void _paintCodeBox(Canvas canvas, Rect rect) {
  final painter = MobileMarkdownStyles.codeBlockDecoration.createBoxPainter();
  painter.paint(
    canvas,
    rect.topLeft,
    ImageConfiguration(size: rect.size, textDirection: TextDirection.ltr),
  );
  painter.dispose();
}

/// The excerpt glyph (a quote mark in `fg2`) laid out at [side].
TextPainter _excerptGlyphPainter(double side) {
  const icon = LucideIcons.textQuote;
  return TextPainter(
    text: TextSpan(
      text: String.fromCharCode(icon.codePoint),
      style: TextStyle(
        fontFamily: icon.fontFamily,
        package: icon.fontPackage,
        fontSize: side,
        height: 1,
        color: OmColors.fg2,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: side);
}

/// The index of the line of [lines] holding [offset]: the last one starting
/// at or before it (0 when none does).
int _lineIndexAt(List<PreviewLine> lines, int offset) {
  var lo = 0;
  var hi = lines.length;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (lines[mid].start <= offset) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return math.max(lo - 1, 0);
}

/// The field's geometry for one layout or paint of the decorations: its
/// RenderEditable, the transform from it to the layer, and the text range
/// `[from, to]` of the lines within one screen above and below its view.
class _Frame {
  _Frame(this.re, this.toLayer, this.from, this.to);

  final RenderEditable re;
  final Matrix4 toLayer;
  final int from;
  final int to;

  /// The field's view, in the layer.
  Rect get viewport =>
      MatrixUtils.transformRect(toLayer, Offset.zero & re.size);

  /// The field's text left edge, in the layer.
  double get left => MatrixUtils.transformPoint(toLayer, Offset.zero).dx;

  /// [b] (in the field) in the layer.
  Rect inLayer(TextBox b) => MatrixUtils.transformRect(toLayer, b.toRect());
}

/// Where the field lays its lines out vertically, in its RenderEditable's
/// coordinates. A line's top is the bottom of the line above's terminator
/// box (the field's own boxes, so a block sits where the text around it
/// does); an image line shown as its block is as tall as the height it
/// reserves.
class _LineGeometry {
  _LineGeometry(this.re, this.lines, this.revealed, this.controller);

  final RenderEditable re;
  final List<PreviewLine> lines;
  final Set<int> revealed;
  final LivePreviewController controller;

  /// The height line [i] reserves for its image block; null when it shows
  /// no block.
  double? _reserved(int i) {
    final line = lines[i];
    final image = line.image;
    if (line.kind != PreviewLineKind.imageLine ||
        image == null ||
        line.contentEnd <= line.start ||
        revealed.contains(i)) {
      return null;
    }
    return controller.imageBlockHeight(image.target.path);
  }

  /// The top of line [i] (for [i] equal to the line count: the bottom of
  /// the last line's terminator); null when it is not laid out.
  double? top(int i) {
    var below = 0.0;
    var j = i - 1;
    // An image line's terminator box is its reserving run's, not its line's.
    for (double? h; j >= 0 && (h = _reserved(j)) != null; j--) {
      below += h!;
    }
    if (j < 0) return (re.offset.hasPixels ? -re.offset.pixels : 0) + below;
    final line = lines[j];
    if (line.end <= line.contentEnd) return null;
    final boxes = re.getBoxesForSelection(
      TextSelection(baseOffset: line.end - 1, extentOffset: line.end),
    );
    if (boxes.isEmpty) return null;
    return boxes.last.bottom + below;
  }

  /// The bottom of line [i]; null when it is not laid out.
  double? bottom(int i) {
    final reserved = _reserved(i);
    if (reserved != null) {
      final top = this.top(i);
      return top == null ? null : top + reserved;
    }
    final line = lines[i];
    if (i + 1 < lines.length || line.end > line.contentEnd) return top(i + 1);
    // The last line, with no terminator: its lowest box.
    final lineTop = top(i);
    var bottom = lineTop;
    for (final b in re.getBoxesForSelection(
      TextSelection(baseOffset: line.start, extentOffset: line.end),
    )) {
      bottom = math.max(bottom ?? b.bottom, b.bottom);
    }
    // A hidden closing fence or rule there lays out no height of its own:
    // it takes the height it has with a terminator.
    if (lineTop != null &&
        bottom != null &&
        !revealed.contains(i) &&
        (line.kind == PreviewLineKind.fenceClose ||
            line.kind == PreviewLineKind.rule)) {
      final depth = _hiddenLineDepth(
        re.text?.style ?? const TextStyle(),
        re.textScaler,
        re.selectionHeightStyle,
      );
      bottom = math.max(bottom, lineTop + depth);
    }
    return bottom;
  }
}

/// Paints the block lines behind the field's text (#306).
class _BlockPainter extends CustomPainter {
  _BlockPainter(
    this._state, {
    required this.screen,
    required this.scaler,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final _LivePreviewDecorationsState _state;
  final double screen;
  final TextScaler scaler;

  @override
  void paint(Canvas canvas, Size size) =>
      _state._paintBlocks(canvas, size, screen, scaler);

  // A new painter comes with each rebuild of the layer, which follows every
  // change of the field's text, selection, focus or scroll.
  @override
  bool shouldRepaint(_BlockPainter oldDelegate) => true;
}

/// Hit-tests its child and then lets the hit go on to whatever is under it
/// (the field): an image block's own recognizers come first in the gesture
/// arena, so a tap goes to the block (or its Retry) while a drag still
/// scrolls the field and the field stays where hits land.
class _HitThrough extends SingleChildRenderObjectWidget {
  const _HitThrough({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderHitThrough();
}

class _RenderHitThrough extends RenderProxyBox {
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (size.contains(position)) hitTestChildren(result, position: position);
    return false;
  }
}

/// An image line's block (D11): [child] (the read view's image) at the
/// field's width, taking the presses on it. A tap (not on Retry, not a long
/// press, not a drag) calls [onTap]; a long press does nothing.
class _ImageBlock extends StatefulWidget {
  const _ImageBlock({super.key, required this.onTap, required this.child});

  final VoidCallback onTap;
  final Widget child;

  @override
  State<_ImageBlock> createState() => _ImageBlockState();
}

class _ImageBlockState extends State<_ImageBlock> {
  /// The pointer that may be a tap, its down position and time.
  int? _pointer;
  Offset _down = Offset.zero;
  Duration _downAt = Duration.zero;

  /// Whether global [point] is on the image's Retry (its own press).
  bool _onRetry(Offset point) {
    RenderBox? retry;
    void visit(Element e) {
      if (retry != null) return;
      if (e.widget.key == mobileReadImageRetryKey) {
        final box = e.renderObject;
        if (box is RenderBox && box.attached && box.hasSize) retry = box;
        return;
      }
      e.visitChildren(visit);
    }

    (context as Element).visitChildren(visit);
    final box = retry;
    return box != null &&
        (Offset.zero & box.size).contains(box.globalToLocal(point));
  }

  void _pointerDown(PointerDownEvent e) {
    if (_pointer != null || _onRetry(e.position)) return;
    _pointer = e.pointer;
    _down = e.position;
    _downAt = e.timeStamp;
  }

  void _pointerMove(PointerMoveEvent e) {
    if (e.pointer == _pointer && (e.position - _down).distance > kTouchSlop) {
      _pointer = null;
    }
  }

  void _pointerUp(PointerUpEvent e) {
    if (e.pointer != _pointer) return;
    _pointer = null;
    if (e.timeStamp - _downAt >= kLongPressTimeout) return;
    widget.onTap();
  }

  void _pointerCancel(PointerCancelEvent e) {
    if (e.pointer == _pointer) _pointer = null;
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.opaque,
    onPointerDown: _pointerDown,
    onPointerMove: _pointerMove,
    onPointerUp: _pointerUp,
    onPointerCancel: _pointerCancel,
    // A long press on the block is its own and is no tap: it wins over the
    // field's (whose recognizer joins the arena after it), so it never
    // moves the caret or starts a selection.
    child: GestureDetector(onLongPress: _longPress, child: widget.child),
  );

  void _longPress() => _pointer = null;
}

/// Calls [onLayout] at the start of each of its layouts, before its child
/// lays out.
class _BeforeLayout extends SingleChildRenderObjectWidget {
  const _BeforeLayout({super.key, required this.onLayout, super.child});

  final VoidCallback onLayout;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderBeforeLayout(onLayout);

  @override
  void updateRenderObject(BuildContext context, _RenderBeforeLayout r) =>
      r.onLayout = onLayout;
}

class _RenderBeforeLayout extends RenderProxyBox {
  _RenderBeforeLayout(this.onLayout);

  VoidCallback onLayout;

  @override
  void performLayout() {
    onLayout();
    super.performLayout();
  }
}

/// Reports its child's laid-out size, during layout, each time it changes:
/// [onSize] must change nothing laid out.
class _ReportSize extends SingleChildRenderObjectWidget {
  const _ReportSize({required this.onSize, super.child});

  final ValueChanged<Size> onSize;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderReportSize(onSize);

  @override
  void updateRenderObject(BuildContext context, _RenderReportSize r) =>
      r.onSize = onSize;
}

class _RenderReportSize extends RenderProxyBox {
  _RenderReportSize(this.onSize);

  ValueChanged<Size> onSize;
  Size? _reported;

  @override
  void performLayout() {
    super.performLayout();
    final laidOut = size;
    if (laidOut == _reported) return;
    _reported = laidOut;
    onSize(laidOut);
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
