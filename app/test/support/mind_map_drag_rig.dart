// WI #375 (C5, Spec #349 R65, R70-R73; rulings D3, D14, D14a, D16): drag
// helpers over A5's desktop Map view pump (`mind_map_pump.dart`) and the
// words both platforms' pills show.
//
// Seams (Keys) the drag layer adds: `mind-map-drag-ghost` (the ghost card,
// 36 high) and `mind-map-drop-pill` (the outcome pill box itself: 30 high on
// desktop, 34 on the phone). A drag here is a real mouse press on a card
// body that moves past the 4 px slop (pack 375). Preconditions read A3's
// `dropOutcomeAt` over the layout the map shows (rebuilt with the view's
// measurer), so a test that points at a target knows the point is that
// target before it checks what the drag layer shows. Invented note text only.
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';
import 'package:open_memex_app/src/mind_map/mind_map_drop.dart';
import 'package:open_memex_app/src/mind_map/mind_map_layout.dart';
import 'package:open_memex_app/src/mind_map/mind_map_paint.dart';
import 'package:open_memex_app/src/widgets/mind_map/mind_map_view.dart';

import 'mind_map_pump.dart';

/// The pill words for the five outcomes over the Lisbon map, as both
/// platforms show them (R71; pack 375: `Can’t` with U+2019).
const wi375MoveInto = 'Move into Where to stay';
const wi375Between = 'Between Tram 28 and Belém Tower';
const wi375ToRight = 'To right side';
const wi375Refused = 'Can’t drop into its own branch';
const wi375Cancel = 'Release to cancel';

/// [text] without whitespace, the way [MindMapHarness.textUnder] reads.
String wi375Squash(String text) => text.replaceAll(RegExp(r'\s+'), '');

/// The board fill under the map (`OmColors.surface0`).
const wi375Surface0 = Color(0xFF07090B);

/// The index path of index key [key] (`c` is the central node).
List<int> wi375Path(String key) =>
    key == 'c' ? const [] : [for (final s in key.split('.')) int.parse(s)];

/// The weight of the text run [text] (trimmed) drawn under [under], its
/// inherited style applied, or null when no run reads [text].
FontWeight? wi375WeightOf(WidgetTester tester, Finder under, String text) {
  FontWeight? found;
  var seen = false;
  void visit(InlineSpan span, TextStyle inherited) {
    final style = inherited.merge(span.style);
    if (span is TextSpan) {
      if (span.text != null && span.text!.trim() == text) {
        found = style.fontWeight ?? FontWeight.w400;
        seen = true;
      }
      for (final child in span.children ?? const <InlineSpan>[]) {
        visit(child, style);
      }
    }
  }

  for (final e
      in find
          .descendant(of: under, matching: find.byType(RichText))
          .evaluate()) {
    visit((e.widget as RichText).text, const TextStyle());
  }
  return seen ? found : null;
}

/// One pointer down on the map, where it is now.
class Wi375Pointer {
  Wi375Pointer(this.tester, this.gesture, this.at);

  final WidgetTester tester;
  final TestGesture gesture;
  Offset at;

  /// Moves to global [to] in [steps] even steps, a frame after each.
  Future<void> moveTo(Offset to, {int steps = 4}) async {
    final from = at;
    for (var i = 1; i <= steps; i++) {
      at = Offset.lerp(from, to, i / steps)!;
      await gesture.moveTo(at);
      await tester.pump();
    }
  }

  /// Moves by [by] in one event and pumps a frame.
  Future<void> moveBy(Offset by) async {
    at += by;
    await gesture.moveTo(at);
    await tester.pump();
  }

  Future<void> up() async {
    await gesture.up();
    await tester.pump();
  }
}

extension Wi375Drag on MindMapHarness {
  Finder get ghost => byKey('mind-map-drag-ghost');
  Finder get pill => byKey('mind-map-drop-pill');

  /// Whether the ghost or the pill shows.
  bool get dragShown =>
      ghost.evaluate().isNotEmpty || pill.evaluate().isNotEmpty;

  /// The pill's words, whitespace removed.
  String get pillWords {
    expect(pill, findsOneWidget, reason: 'the drop pill shows');
    return textUnder(pill);
  }

  /// Fails unless the pill reads [words] (whitespace ignored).
  void expectPill(String words) =>
      expect(pillWords, wi375Squash(words), reason: 'the pill reads $words');

  /// The layout the map shows (A3 over the controller's document and view
  /// state, measured as the desktop view measures, at the window's text
  /// scale: the workspace pump sets 0.5).
  MindMapLayout shownLayout() {
    final scaler = MediaQuery.textScalerOf(tester.element(view));
    // A test that lays the map out with board widths overrides the measurer.
    final override = read(mindMapMeasurerOverrideProvider);
    return layoutMindMap(
      ms.doc,
      ms.viewState.forDocument(ms.doc),
      MindMapMetrics.desktop,
      override != null
          ? override(scaler)
          : mindMapTextMeasurer(MindMapMetrics.desktop, textScaler: scaler),
    );
  }

  /// The map point under global point [p].
  Offset toMap(Offset p) => viewport!.toMap(p - canvasRect.topLeft);

  /// A3's outcome for dragging node [dragged] (index key) to global [p].
  DropOutcome a3At(String dragged, Offset p) {
    final layout = shownLayout();
    // The rebuilt layout is the one the view shows.
    final card = layout.nodes[dragged];
    expect(card, isNotNull, reason: 'node $dragged is laid out');
    final shown = viewport!.toView(card!.rect).shift(canvasRect.topLeft);
    final box = rectOf(dragged);
    expect(shown.left, closeTo(box.left, 0.5), reason: 'rebuilt layout');
    expect(shown.top, closeTo(box.top, 0.5), reason: 'rebuilt layout');
    return dropOutcomeAt(
      layout,
      toMap(p),
      wi375Path(dragged),
      ms.viewState.forDocument(ms.doc),
    );
  }

  /// Fails unless A3 gives [words] for dragging [dragged] to [p]: the point
  /// is the target the test means.
  void expectA3(String dragged, Offset p, String words) => expect(
    a3At(dragged, p).label,
    words,
    reason: 'precondition: A3 gives "$words" at $p',
  );

  /// The middle of the gap between node boxes [above] and [below], at
  /// [below]'s centre x.
  Offset gapPoint(String above, String below) {
    final a = rectOf(above);
    final b = rectOf(below);
    return Offset(b.center.dx, (a.bottom + b.top) / 2);
  }

  /// Empty space [dy] below every node box, [dx] right of the central
  /// card's centre.
  Offset belowAll(double dx, {double dy = 40}) {
    var bottom = rectOf('c').bottom;
    for (final k in nodeKeys) {
      if (rectOf(k).bottom > bottom) bottom = rectOf(k).bottom;
    }
    return Offset(rectOf('c').center.dx + dx, bottom + dy);
  }

  /// A mouse press at global [at].
  Future<Wi375Pointer> pressAt(Offset at) async {
    final g = await tester.startGesture(at, kind: PointerDeviceKind.mouse);
    await tester.pump();
    return Wi375Pointer(tester, g, at);
  }

  /// Presses node [key]'s card (at [at], its centre by default) and moves
  /// 10 px right, past the 4 px slop: the drag has started.
  Future<Wi375Pointer> pickUp(String key, {Offset? at}) async {
    final p = await pressAt(at ?? rectOf(key).center);
    await p.moveBy(const Offset(5, 0));
    await p.moveBy(const Offset(5, 0));
    return p;
  }

  /// Drags node [key] to global [to] and releases there, then pumps frames.
  Future<void> dropAt(String key, Offset to) async {
    final p = await pickUp(key);
    await p.moveTo(to);
    await p.up();
    await settle();
  }

  /// The stored `mind_map` of the map note (null when it has none).
  Map<String, Object?>? get storedMindMap {
    final rows = db.db.select('SELECT frontmatter FROM notes WHERE id = ?', [
      noteId,
    ]);
    final fm = jsonDecode(rows.first['frontmatter'] as String) as Map;
    return (fm['mind_map'] as Map?)?.cast<String, Object?>();
  }

  /// The stored body of the map note.
  String get storedBody {
    final rows = db.db.select('SELECT content_md FROM notes WHERE id = ?', [
      noteId,
    ]);
    return rows.first['content_md'] as String;
  }

  /// The texts of node [path]'s children in the map shown.
  List<String> childTexts(List<int> path) {
    var node = ms.doc.central;
    for (final i in path) {
      node = node.children[i];
    }
    return [for (final c in node.children) c.text];
  }

  /// The main branches' texts in the map shown.
  List<String> get mainTexts => [
    for (final MindMapNode m in ms.doc.mainBranches) m.text,
  ];

  /// The rendered colour of global pixel [p] (floored to its pixel).
  Future<Color> probe(Offset p) => pixel(p);

  /// Node [key]'s card-fill probe (D14a): 4 px inside its left edge, at the
  /// edge's vertical middle.
  Offset fillProbe(String key) {
    final r = rectOf(key);
    return Offset(r.left + 4, r.center.dy);
  }
}

/// A channel of [c] as 0-255.
int wi375Channel(Color c, int i) => switch (i) {
  0 => (c.r * 255).round(),
  1 => (c.g * 255).round(),
  _ => (c.b * 255).round(),
};

/// [over] drawn at [opacity] on [under], per channel.
Color wi375Blend(Color under, Color over, double opacity) {
  int mix(int i) =>
      (wi375Channel(under, i) +
              (wi375Channel(over, i) - wi375Channel(under, i)) * opacity)
          .round();
  return Color.fromARGB(255, mix(0), mix(1), mix(2));
}

/// Fails unless [got] is within [slack] of [want] in every channel.
void wi375ExpectColor(Color got, Color want, {int slack = 4, String? reason}) {
  for (final i in [0, 1, 2]) {
    expect(
      (wi375Channel(got, i) - wi375Channel(want, i)).abs(),
      lessThanOrEqualTo(slack),
      reason: '${reason ?? ''} channel $i: got $got, want $want',
    );
  }
}

/// The largest channel difference between [a] and [b].
int wi375Delta(Color a, Color b) {
  var d = 0;
  for (final i in [0, 1, 2]) {
    final x = (wi375Channel(a, i) - wi375Channel(b, i)).abs();
    if (x > d) d = x;
  }
  return d;
}
