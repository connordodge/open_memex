// WI #306 (Spec #299 Reqs 4, 8, 14-16, 20; rulings D11, D13, D18): shared
// probes of the live-preview editor's block lines (fenced code, rules,
// image lines, transclusion lines). Every name carries the wi306 prefix.
//
// - Image blocks are found by their Key `mobile-editor-image-<line>` (D11),
//   their bytes come from a recording fake behind `inlineImageSourceProvider`
//   (the read view's image source, D13).
// - Drawn boxes, rules and glyphs are read from recorded paint calls of the
//   whole editor (whatever draws them: a widget or a painter), in global
//   coordinates and in draw order, so "behind the text" is "drawn before
//   the field's paragraph". Never pixels.
// - Line geometry comes from the pumped field's own boxes (wi305 probes),
//   never from bare TextPainter spans. Compare with closeTo.
//
// Invented note text only.
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/mobile_editor.dart';
import 'package:open_memex_app/src/state/mobile/inline_image_source.dart';
import 'package:open_memex_app/src/vault_access/attachments_access.dart';

import 'mobile_live_preview_rig.dart';
import 'wi305_list_decorations.dart';

/// Geometry tolerance in logical pixels.
const double wi306Eps = 1.0;

/// The read view's image block height while it has no picture (pack 260).
const double wi306LoadingHeight = 236;

/// A valid Attachment content hash (64 lowercase hex characters).
final String wi306Hash = 'ab${'c' * 62}';

/// The Attachment path of [name].
String wi306Path(String name) => 'objects/ab/$wi306Hash/$name';

/// The image line of Attachment [name] (`![name](objects/…)`).
String wi306ImageLine(String name) => '![$name](${wi306Path(name)})';

/// The Key of the image block of the image line on 0-based [line] (D11).
Key wi306ImageKey(int line) => Key('mobile-editor-image-$line');

/// The image block of 0-based [line].
Finder wi306Block(int line) => find.byKey(wi306ImageKey(line));

/// Every image block laid out (offstage included).
Finder wi306AnyBlock() => find.byWidgetPredicate((w) {
  final key = w.key;
  return key is ValueKey<String> &&
      key.value.startsWith('mobile-editor-image-');
}, skipOffstage: false);

/// The 0-based line of [text] holding [offset].
int wi306LineOf(String text, int offset) => wi305LineOf(text, offset);

/// The start offset of 0-based [line] of [text].
int wi306LineStart(String text, int line) => wi305LineStarts(text)[line];

/// The content end of 0-based [line] of [text] (before its terminator).
int wi306LineEnd(String text, int line) {
  final start = wi306LineStart(text, line);
  final nl = text.indexOf('\n', start);
  return nl < 0 ? text.length : nl;
}

// ------------------------------------------------------------ image source

/// A recording image source: every load of a path is counted; [answer]
/// says what a load gets (null: it is held until [complete]).
class Wi306Images {
  /// Loads per decoded path, in order.
  final Map<String, int> calls = {};

  /// Held loads per decoded path.
  final Map<String, List<Completer<AttachmentReadResult>>> held = {};

  /// The answer of a load of a path; null holds it.
  AttachmentReadResult? Function(String path) answer = (_) => null;

  Future<AttachmentReadResult> load(String path) {
    calls[path] = (calls[path] ?? 0) + 1;
    final a = answer(path);
    if (a != null) return Future.value(a);
    final c = Completer<AttachmentReadResult>();
    held.putIfAbsent(path, () => []).add(c);
    return c.future;
  }

  /// How many loads of the Attachment named [name] there were.
  int loadsOf(String name) => calls[wi306Path(name)] ?? 0;

  /// Completes every held load of [name] with [result].
  void complete(String name, AttachmentReadResult result) {
    final loads = held.remove(wi306Path(name)) ?? const [];
    for (final c in loads) {
      if (!c.isCompleted) c.complete(result);
    }
  }

  /// The override that puts this source behind the read view's image
  /// source.
  Override get override => inlineImageSourceProvider.overrideWith(
    (ref, image) => InlineImageSource(load: () => load(image.path)),
  );
}

/// A failed read.
const AttachmentReadResult wi306Failed = AttachmentReadFailed(
  AttachmentLookupFailure.offline,
);

/// Lets the picture of every Image under [block] decode (real async), then
/// lays the editor out again.
Future<void> wi306Decode(WidgetTester tester, Finder block) async {
  bool decoded() {
    final raws = find.descendant(of: block, matching: find.byType(RawImage));
    if (raws.evaluate().isEmpty) return false;
    return tester.widgetList<RawImage>(raws).every((r) => r.image != null);
  }

  for (var i = 0; i < 100 && !decoded(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(decoded(), isTrue, reason: 'the picture decoded');
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
}

// ---------------------------------------------------------------- geometry

/// The pitch of plain body lines: the distance between the tops of the
/// first glyphs of 0-based plain lines [line] and [line] + 1.
double wi306Pitch(WidgetTester tester, LivePreviewRig rig, int line) {
  final text = rig.text(tester);
  return wi305GlyphRect(tester, rig, wi306LineStart(text, line + 1)).top -
      wi305GlyphRect(tester, rig, wi306LineStart(text, line)).top;
}

/// The laid-out height of 0-based [line], read from the plain lines just
/// above and below it: the distance between their first glyphs' tops less
/// one plain line's [pitch].
double wi306LineHeight(
  WidgetTester tester,
  LivePreviewRig rig,
  int line,
  double pitch,
) {
  final text = rig.text(tester);
  final above = wi305GlyphRect(tester, rig, wi306LineStart(text, line - 1));
  final below = wi305GlyphRect(tester, rig, wi306LineStart(text, line + 1));
  return below.top - above.top - pitch;
}

/// The global rect of the field's RenderEditable (its text area).
Rect wi306EditableRect(WidgetTester tester, LivePreviewRig rig) {
  final re = rig.renderEditable(tester);
  return re.localToGlobal(Offset.zero) & re.size;
}

/// Whether a hit test at global [point] reaches the field's RenderEditable
/// (no decoration above it took the press).
bool wi306HitsField(WidgetTester tester, LivePreviewRig rig, Offset point) {
  final re = rig.renderEditable(tester);
  final result = HitTestResult();
  tester.binding.hitTestInView(result, point, tester.view.viewId);
  return result.path.any((e) => e.target == re);
}

/// Whether a hit test at global [point] reaches the render object of
/// [finder]'s widget.
bool wi306Hits(WidgetTester tester, Finder finder, Offset point) {
  final target = tester.renderObject(finder);
  final result = HitTestResult();
  tester.binding.hitTestInView(result, point, tester.view.viewId);
  return result.path.any((e) {
    final t = e.target;
    if (t is! RenderObject) return false;
    RenderObject? o = t;
    while (o != null) {
      if (identical(o, target)) return true;
      o = o.parent;
    }
    return false;
  });
}

// ------------------------------------------------------------------- paint

/// One recorded draw call: its kind, the area it covers (global), its
/// paint's colour (null for a paragraph) and style, its corner radius, and
/// its index among all draws.
class Wi306Op {
  Wi306Op({
    required this.index,
    required this.kind,
    required this.rect,
    this.color,
    this.stroke = false,
    this.radius = 0,
    this.paragraph,
  });

  final int index;
  final Symbol kind;
  final Rect rect;
  final Color? color;
  final bool stroke;
  final double radius;
  final ui.Paragraph? paragraph;

  bool get isParagraph => kind == #drawParagraph;

  bool colored(Color c) => color != null && color!.toARGB32() == c.toARGB32();

  @override
  String toString() =>
      'Wi306Op(#$index $kind $rect ${color == null ? '' : color!.toARGB32().toRadixString(16)}'
      '${stroke ? ' stroke' : ''} r$radius)';
}

/// Every draw of the whole live-preview editor ([MobileEditor]), painted
/// inline (repaint boundaries included), in draw order, in global
/// coordinates.
List<Wi306Op> wi306Paint(WidgetTester tester) {
  final root = tester.renderObject(find.byType(MobileEditor)) as RenderBox;
  final origin = root.localToGlobal(Offset.zero);
  final canvas = TestRecordingCanvas();
  final context = _Wi306PaintingContext(canvas);
  root.paint(context, Offset.zero);
  context.dispose();

  final stack = <Offset>[];
  var shift = origin;
  final ops = <Wi306Op>[];
  void add(
    Symbol kind,
    Rect rect, {
    Paint? paint,
    double radius = 0,
    ui.Paragraph? paragraph,
  }) {
    final stroke = paint?.style == PaintingStyle.stroke;
    final w = paint?.strokeWidth ?? 0;
    ops.add(
      Wi306Op(
        index: ops.length,
        kind: kind,
        rect: (stroke ? rect.inflate(w / 2) : rect).shift(shift),
        color: paint?.color,
        stroke: stroke,
        radius: radius,
        paragraph: paragraph,
      ),
    );
  }

  for (final call in canvas.invocations) {
    final i = call.invocation;
    final args = i.positionalArguments;
    switch (i.memberName) {
      case #save || #saveLayer:
        stack.add(shift);
      case #restore:
        shift = stack.isEmpty ? origin : stack.removeLast();
      case #translate:
        shift += Offset(
          (args[0] as num).toDouble(),
          (args[1] as num).toDouble(),
        );
      case #transform:
        final m = Matrix4.fromFloat64List(args[0] as Float64List);
        shift += Offset(m.storage[12], m.storage[13]);
      case #drawRect:
        add(#drawRect, args[0] as Rect, paint: args[1] as Paint);
      case #drawRRect:
        final r = args[0] as RRect;
        add(
          #drawRRect,
          r.outerRect,
          paint: args[1] as Paint,
          radius: r.tlRadiusX,
        );
      case #drawDRRect:
        final r = args[0] as RRect;
        add(
          #drawDRRect,
          r.outerRect,
          paint: args[2] as Paint,
          radius: r.tlRadiusX,
        );
      case #drawPath:
        add(#drawPath, (args[0] as Path).getBounds(), paint: args[1] as Paint);
      case #drawLine:
        final a = args[0] as Offset;
        final b = args[1] as Offset;
        final paint = args[2] as Paint;
        final half = paint.strokeWidth / 2;
        add(
          #drawLine,
          Rect.fromPoints(a, b).inflate(half),
          paint: Paint()..color = paint.color,
        );
      case #drawCircle:
        final c = args[0] as Offset;
        final r = (args[1] as num).toDouble();
        add(
          #drawCircle,
          Rect.fromCircle(center: c, radius: r),
          paint: args[2] as Paint,
        );
      case #drawOval:
        add(#drawOval, args[0] as Rect, paint: args[1] as Paint);
      case #drawParagraph:
        final p = args[0] as ui.Paragraph;
        final at = args[1] as Offset;
        add(#drawParagraph, at & Size(p.width, p.height), paragraph: p);
      default:
        if (i.memberName.toString().contains('draw')) {
          add(i.memberName, Rect.zero);
        }
    }
  }
  return ops;
}

/// A recording context that keeps a pushed layer's own offset (the field's
/// LeaderLayer paints its text at the layer's offset).
class _Wi306PaintingContext extends TestRecordingPaintingContext {
  _Wi306PaintingContext(super.canvas);

  @override
  void pushLayer(
    Layer childLayer,
    PaintingContextCallback painter,
    Offset offset, {
    Rect? childPaintBounds,
  }) {
    final shift = switch (childLayer) {
      LeaderLayer(:final offset) => offset,
      OffsetLayer(:final offset) => offset,
      _ => Offset.zero,
    };
    canvas.save();
    canvas.translate(shift.dx, shift.dy);
    painter(this, offset);
    canvas.restore();
  }
}

/// The field's own text paragraph among [ops]: the paragraph whose area
/// holds the glyph rect [glyph] of one of the field's code units.
Wi306Op wi306FieldParagraph(List<Wi306Op> ops, Rect glyph) {
  final found = [
    for (final op in ops)
      if (op.isParagraph &&
          op.rect.inflate(wi306Eps).contains(glyph.topLeft) &&
          op.rect.inflate(wi306Eps).contains(glyph.bottomRight))
        op,
  ];
  expect(found, isNotEmpty, reason: 'the field paragraph is drawn');
  // The field's paragraph is the largest one holding the glyph.
  found.sort(
    (a, b) =>
        (b.rect.width * b.rect.height).compareTo(a.rect.width * a.rect.height),
  );
  return found.first;
}

/// Whether [rect] contains [inner] within [eps].
bool wi306Covers(Rect rect, Rect inner, {double eps = wi306Eps}) =>
    rect.left <= inner.left + eps &&
    rect.top <= inner.top + eps &&
    rect.right >= inner.right - eps &&
    rect.bottom >= inner.bottom - eps;
