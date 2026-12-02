// WI #305 (Spec #299 Reqs 6, 11, 12, 20; rulings D6, D8, D11, D17): shared
// probes of the live-preview editor's decoration layer and its list rows.
//
// The decoration layer is the widget keyed `mobileEditorDecorationsKey`
// stacked over the editor field (D11, D16). Drawn glyphs are read as the
// RichText widgets under it (a `Text` builds one), checkboxes as #301's
// `MarkdownCheckbox`, quote bars as a `DecoratedBox` with #301's
// `quoteDecoration`. Positions are global; line geometry comes from the
// pumped field's RenderEditable (its own boxes), never from bare
// TextPainter line metrics. Geometry is compared with closeTo.
//
// Invented note text only.
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/live_preview_decorations.dart';
import 'package:open_memex_app/src/mobile/markdown/markdown_styles.dart';

import 'mobile_live_preview_rig.dart';

/// Geometry tolerance in logical pixels.
const double wi305Eps = 1.0;

/// The editor's save debounce.
const Duration wi305Debounce = Duration(milliseconds: 500);

/// The decoration layer over the editor field.
Finder wi305Layer() =>
    find.byKey(mobileEditorDecorationsKey, skipOffstage: false);

/// Every drawn glyph under the decoration layer whose text is exactly
/// [text] (a RichText; a Text builds one).
Finder wi305Glyphs(String text) => find.descendant(
  of: wi305Layer(),
  matching: find.byWidgetPredicate(
    (w) => w is RichText && w.text.toPlainText() == text,
    skipOffstage: false,
  ),
  skipOffstage: false,
);

/// Every drawn glyph under the decoration layer, whatever its text.
Finder wi305AnyGlyph() => find.descendant(
  of: wi305Layer(),
  matching: find.byType(RichText, skipOffstage: false),
  skipOffstage: false,
);

/// Every #301 checkbox under the decoration layer.
Finder wi305Checkboxes() => find.descendant(
  of: wi305Layer(),
  matching: find.byType(MarkdownCheckbox, skipOffstage: false),
  skipOffstage: false,
);

/// Every quote bar under the decoration layer: #301's quote decoration.
Finder wi305QuoteBars() => find.descendant(
  of: wi305Layer(),
  matching: find.byWidgetPredicate(
    (w) =>
        w is DecoratedBox &&
        w.decoration == MobileMarkdownStyles.quoteDecoration,
    skipOffstage: false,
  ),
  skipOffstage: false,
);

/// The offset of the first [needle] in [text] at or after [from].
int wi305At(String text, String needle, {int from = 0}) {
  final i = text.indexOf(needle, from);
  expect(i, isNonNegative, reason: '"$needle" is in the text');
  return i;
}

/// The start offset of every line of [text] (0-based line index).
List<int> wi305LineStarts(String text) => [
  0,
  for (var i = 0; i < text.length; i++)
    if (text.codeUnitAt(i) == 0x0A) i + 1,
];

/// The 0-based line of [text] holding [offset].
int wi305LineOf(String text, int offset) =>
    '\n'.allMatches(text.substring(0, offset)).length;

/// The global rect of the laid-out glyph box of the code unit at [offset].
Rect wi305GlyphRect(WidgetTester tester, LivePreviewRig rig, int offset) {
  final boxes = rig.boxes(tester, offset, offset + 1);
  expect(boxes, isNotEmpty, reason: 'the code unit at $offset is laid out');
  final b = boxes.first;
  final re = rig.renderEditable(tester);
  return Rect.fromPoints(
    re.localToGlobal(Offset(b.left, b.top)),
    re.localToGlobal(Offset(b.right, b.bottom)),
  );
}

/// The global x of the field's text start: the left of the first glyph of
/// the plain line starting at [plainOffset].
double wi305ContentLeft(
  WidgetTester tester,
  LivePreviewRig rig,
  int plainOffset,
) => wi305GlyphRect(tester, rig, plainOffset).left;

/// The global rect of [element]'s render box.
Rect wi305RectOf(WidgetTester tester, Element element) {
  final box = element.renderObject! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// The global rects of [finder]'s widgets.
List<Rect> wi305Rects(WidgetTester tester, Finder finder) => [
  for (final e in finder.evaluate()) wi305RectOf(tester, e),
];

bool _centreWithin(Rect r, Rect line) =>
    r.center.dy >= line.top - wi305Eps && r.center.dy <= line.bottom + wi305Eps;

/// The one rect of [rects] whose vertical centre lies within [line]'s
/// vertical span (± [wi305Eps]); fails when there is none or more than one.
Rect wi305OnLine(List<Rect> rects, Rect line, String what) {
  final on = [
    for (final r in rects)
      if (_centreWithin(r, line)) r,
  ];
  expect(on, hasLength(1), reason: 'one $what drawn on the line at $line');
  return on.single;
}

/// The one element of [finder] whose global rect's vertical centre lies
/// within [line]'s vertical span (± [wi305Eps]); fails when there is none
/// or more than one.
Element wi305ElementOnLine(
  WidgetTester tester,
  Finder finder,
  Rect line,
  String what,
) {
  final on = [
    for (final e in finder.evaluate())
      if (_centreWithin(wi305RectOf(tester, e), line)) e,
  ];
  expect(on, hasLength(1), reason: 'one $what drawn on the line at $line');
  return on.single;
}

/// The effective colour of the drawn glyph [element] (a RichText).
Color? wi305GlyphColor(WidgetTester tester, Element element) {
  final rich = element.widget as RichText;
  final runs = styledRuns(rich.text);
  expect(runs, isNotEmpty, reason: 'the glyph draws text');
  return runs.first.style.color;
}

/// The drawn width of marker text [marker] in [style] at [scaler]: the read
/// view lays it out in a Text of that style.
double wi305TextWidth(String marker, TextStyle style, TextScaler scaler) {
  final painter = TextPainter(
    text: TextSpan(text: marker, style: style),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
  )..layout();
  final w = painter.width;
  painter.dispose();
  return w;
}

/// Where the read view starts a bullet or numbered item's text, from the
/// list's left edge: its inset, the marker box (at least
/// `markerBoxWidth`, else the marker's width) and the marker gap.
double wi305ReadMarkerTextLeft(
  WidgetTester tester,
  LivePreviewRig rig,
  String marker,
  int indent,
) {
  final styles = rig.styles(tester);
  final scaler = MediaQuery.textScalerOf(tester.element(rig.editable));
  final box = math.max(
    MobileMarkdownStyles.markerBoxWidth,
    wi305TextWidth(marker, styles.marker, scaler),
  );
  return MobileMarkdownStyles.listInset(indent) + box + styles.markerGap;
}

/// Where the read view starts a task's text from the list's left edge: its
/// inset, the 22 px checkbox and the task gap.
double wi305ReadTaskTextLeft(int indent) =>
    MobileMarkdownStyles.listInset(indent) + 22 + MobileMarkdownStyles.taskGap;

/// Whether drawn [style] paints nothing: a zero font size, or a fully
/// transparent colour or foreground.
bool wi305Invisible(TextStyle style) =>
    style.fontSize == 0 ||
    (style.color != null && style.color!.a == 0) ||
    (style.foreground != null && style.foreground!.color.a == 0);

/// Sends [text] with the caret at [caret] as a platform text update (the
/// soft keyboard or an iPad hardware keyboard: it runs the field's input
/// formatters), with [composing] marked.
Future<void> wi305Send(
  WidgetTester tester,
  String text,
  int caret, {
  TextRange composing = TextRange.empty,
}) async {
  tester.testTextInput.updateEditingValue(
    TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: caret),
      composing: composing,
    ),
  );
  await tester.pump();
}

/// Sends a platform Backspace at the field's collapsed caret: the code unit
/// before it removed, the caret one back.
Future<void> wi305Backspace(
  WidgetTester tester,
  LivePreviewRig rig, {
  TextRange composing = TextRange.empty,
}) async {
  final value = rig.controller(tester).value;
  final caret = value.selection.extentOffset;
  await wi305Send(
    tester,
    value.text.replaceRange(caret - 1, caret, ''),
    caret - 1,
    composing: composing,
  );
}

/// Sends a platform Return at the field's collapsed caret.
Future<void> wi305Return(WidgetTester tester, LivePreviewRig rig) async {
  final value = rig.controller(tester).value;
  final caret = value.selection.extentOffset;
  await wi305Send(
    tester,
    value.text.replaceRange(caret, caret, '\n'),
    caret + 1,
  );
}

/// Presses [key] (an arrow) on the focused field and lets it land.
Future<void> wi305Key(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pump();
}

/// The Key of the checkbox target of the task on 0-based [line] (D11).
Key wi305TaskKey(int line) => Key('mobile-editor-task-$line');
