// WI #357 (Spec #349 R8, R11, R25, R26, R28, R38, R42; rulings D3, D14):
// the one painter, read back by pixel probes. Probes sample card fill 4 px
// inside a corner, points just outside a card edge, and connector runs
// (D14). Maps render at 4 device pixels per map pixel, so a probe 1 px
// outside an edge is 4 device pixels clear of antialiasing.
//
// The two board tests (AC 23) paint the D1 and D2 map regions and compare
// them with the board PNGs in design/348-mind-maps/: a pixel differs when a
// channel differs by more than 24/255; at most 3% may differ (pack 357).
// They print `WI357 mismatch` lines for the PR body. The crop stops at
// y 815, above the hint bar and the zoom cluster (the pack's region is "the
// map canvas only"; the painter never draws those).

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';
import 'package:open_memex_app/src/mind_map/mind_map_layout.dart';
import 'package:open_memex_app/src/mind_map/mind_map_paint.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../mind_map/mind_map_layout_fixtures.dart';

const _scale = 4.0;

/// A rendered map, read in map coordinates.
class _Shot {
  _Shot(this.pixels, this.width, this.origin);

  final Uint8List pixels;
  final int width;
  final Offset origin;

  int get height => pixels.length ~/ (4 * width);

  Color at(double x, double y) {
    final px = ((x - origin.dx) * _scale).floor();
    final py = ((y - origin.dy) * _scale).floor();
    expect(
      px >= 0 && py >= 0 && px < width && py < height,
      isTrue,
      reason: 'probe ($x, $y) inside the render',
    );
    final i = 4 * (py * width + px);
    return Color.fromARGB(255, pixels[i], pixels[i + 1], pixels[i + 2]);
  }
}

List<int> _rgb(Color c) => [
  (c.r * 255).round(),
  (c.g * 255).round(),
  (c.b * 255).round(),
];

/// The largest channel difference, 0-255.
int _dist(Color a, Color b) {
  final x = _rgb(a);
  final y = _rgb(b);
  return [for (var i = 0; i < 3; i++) (x[i] - y[i]).abs()].reduce(math.max);
}

Matcher _near(Color expected, [int tolerance = 3]) => predicate<Color>(
  (c) => _dist(c, expected) <= tolerance,
  'within $tolerance of ${_rgb(expected)}',
);

double _luma(Color c) {
  final v = _rgb(c);
  return 0.2126 * v[0] + 0.7152 * v[1] + 0.0722 * v[2];
}

int _chroma(Color c) {
  final v = _rgb(c);
  return v.reduce(math.max) - v.reduce(math.min);
}

/// The HSV hue of [c] in degrees.
double _hue(Color c) {
  final v = _rgb(c).map((e) => e / 255).toList();
  final mx = v.reduce(math.max);
  final mn = v.reduce(math.min);
  final d = mx - mn;
  if (d == 0) return 0;
  double h;
  if (mx == v[0]) {
    h = ((v[1] - v[2]) / d) % 6;
  } else if (mx == v[1]) {
    h = (v[2] - v[0]) / d + 2;
  } else {
    h = (v[0] - v[1]) / d + 4;
  }
  return (h * 60 + 360) % 360;
}

/// The branch hue index nearest to [c]'s hue.
int _nearestHue(Color c) {
  final h = _hue(c);
  var best = -1;
  var bestD = 1e9;
  for (var i = 0; i < 5; i++) {
    final d0 = (_hue(_branchHex[i]) - h).abs();
    final d = math.min(d0, 360 - d0);
    if (d < bestD) {
      bestD = d;
      best = i;
    }
  }
  return best;
}

const _branchHex = [
  Color(0xFF7AA2FF),
  Color(0xFFFFD27A),
  Color(0xFFFF9F80),
  Color(0xFFF0A0D8),
  Color(0xFF62BFF0),
];

bool _accentLike(Color c) {
  final v = _rgb(c);
  return v[1] > 200 && v[0] < 170 && v[2] > 120 && v[2] < 215;
}

Color get _bg => MindMapPaintStyle.standard.background;

/// Renders [layout] at 4x over the style's background.
Future<_Shot> _render(
  WidgetTester tester,
  MindMapLayout layout, {
  MindMapDecorations decorations = MindMapDecorations.none,
}) async {
  expect(layout.nodes, isNotEmpty, reason: 'the map is laid out');
  final region = layout.bounds.inflate(32);
  final w = (region.width * _scale).ceil();
  final h = (region.height * _scale).ceil();
  final shot = await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..scale(_scale)
      ..translate(-region.left, -region.top);
    canvas.drawRect(region, Paint()..color = _bg);
    paintMindMap(
      canvas,
      layout,
      MindMapPaintStyle.standard,
      decorations: decorations,
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(w, h);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    picture.dispose();
    return _Shot(data!.buffer.asUint8List(), w, region.topLeft);
  });
  return shot!;
}

/// The Lisbon map (D1's, Balanced, Miradouros folded) laid out with the
/// painter's own measurer.
(MindMapDocument, MindMapLayout) _lisbon() {
  final doc = lisbonDoc(ginjinha: false);
  final layout = layoutMindMap(
    doc,
    lisbonViewState(MindMapLayoutStyle.balanced).forDocument(doc),
    MindMapMetrics.desktop,
    mindMapTextMeasurer(MindMapMetrics.desktop),
  );
  return (doc, layout);
}

/// The fill expected 4 px inside a card of [card]'s role (no decoration).
Color _fillOf(MindMapNodeLayout card) => switch (card.role) {
  MindMapRole.central => OmColors.surface4,
  MindMapRole.mainBranch => Color.alphaBlend(
    OmColors.branchHues[card.colorIndex].withValues(alpha: 0.16),
    OmColors.surface2,
  ),
  MindMapRole.node => OmColors.surface3,
};

/// The editing "paper": fg0 at 20% over surface2 (pack _common.md).
final _paper = Color.alphaBlend(
  OmColors.fg0.withValues(alpha: 0.2),
  OmColors.surface2,
);

/// The accent ring's top and bottom rows (map y) in [card]'s centre column.
(double, double)? _ringRows(_Shot shot, Rect card) {
  double? top;
  double? bottom;
  for (var y = card.top - 6; y < card.bottom + 4; y += 1 / _scale) {
    if (_accentLike(shot.at(card.center.dx, y))) {
      top ??= y;
      bottom = y;
    }
  }
  return top == null ? null : (top, bottom!);
}

/// The straight part of the band [from]..[to] px above [card]: for each
/// device column, whether any pixel in it is bright and neutral (an fg0
/// outline), and every pixel sampled.
(List<bool>, List<Color>) _outlineBand(
  _Shot shot,
  MindMapNodeLayout card,
  double from,
  double to,
  double radius,
) {
  final columns = <bool>[];
  final all = <Color>[];
  final r = card.rect;
  for (var x = r.left + radius + 2; x < r.right - radius - 2; x += 1 / _scale) {
    var bright = false;
    for (var y = r.top - to; y < r.top - from; y += 1 / _scale) {
      final c = shot.at(x, y);
      all.add(c);
      if (_luma(c) > 150 && _chroma(c) < 40) bright = true;
    }
    columns.add(bright);
  }
  return (columns, all);
}

/// Bright neutral rows in [card]'s centre column, from 8 px above to the
/// card's top edge.
int _outlineThickness(_Shot shot, Rect card) {
  var n = 0;
  for (var y = card.top - 8; y < card.top - 0.5; y += 1 / _scale) {
    final c = shot.at(card.center.dx, y);
    if (_luma(c) > 150 && _chroma(c) < 40) n++;
  }
  return n;
}

void main() {
  test('withTextScaler keeps every other style value', () {
    final base = MindMapPaintStyle.standard;
    expect(base.textScaler, TextScaler.noScaling);
    const scaler = TextScaler.linear(2);
    final scaled = base.withTextScaler(scaler);
    expect(scaled.textScaler, scaler);
    expect(scaled.background, base.background);
    expect(scaled.centralFill, base.centralFill);
    expect(scaled.centralBorder, base.centralBorder);
    expect(scaled.mainFillBase, base.mainFillBase);
    expect(scaled.nodeFill, base.nodeFill);
    expect(scaled.nodeBorder, base.nodeBorder);
    expect(scaled.text, base.text);
    expect(scaled.nodeText, base.nodeText);
    expect(scaled.meta, base.meta);
    expect(scaled.placeholder, base.placeholder);
    expect(scaled.accent, base.accent);
    expect(scaled.accentGlow, base.accentGlow);
    expect(scaled.shadow, base.shadow);
    expect(scaled.info, base.info);
    expect(scaled.infoBg, base.infoBg);
    expect(scaled.agent, base.agent);
    expect(scaled.badgeFill, base.badgeFill);
    expect(scaled.branchHues, base.branchHues);
  });

  group('decorations', () {
    testWidgets(
      'with no decorations a probe just outside each card reads the background',
      (tester) async {
        final (_, layout) = _lisbon();
        final shot = await _render(tester, layout);
        for (final card in layout.nodes.values) {
          final r = card.rect;
          for (final p in [
            Offset(r.center.dx, r.top - 1),
            Offset(r.center.dx, r.bottom + 1),
            Offset(r.left - 1, r.top + 4),
            Offset(r.right + 1, r.top + 4),
          ]) {
            expect(
              shot.at(p.dx, p.dy),
              _near(_bg, 2),
              reason: '${card.key} $p',
            );
          }
          // Card fill 5 px inside the corners (the boards' 1 px border sits
          // inside the r12 central card and covers its arc at 4 px): undimmed,
          // the role's fill.
          for (final p in [
            Offset(r.left + 5, r.top + 5),
            Offset(r.right - 5, r.bottom - 5),
          ]) {
            expect(
              shot.at(p.dx, p.dy),
              _near(_fillOf(card), 4),
              reason: '${card.key} fill $p',
            );
          }
        }
      },
    );

    testWidgets(
      'selected draws an accent ring outside the card and lifts it 2 px',
      (tester) async {
        final (doc, layout) = _lisbon();
        final card = cardOf(layout, doc, 'Pastéis de nata');
        final r = card.rect;
        final plain = await _render(tester, layout);
        expect(_ringRows(plain, r), isNull, reason: 'no ring without the flag');
        final shot = await _render(
          tester,
          layout,
          decorations: MindMapDecorations(selected: card.key),
        );
        final rows = _ringRows(shot, r);
        expect(rows, isNotNull, reason: 'an accent ring in the centre column');
        final (top, bottom) = rows!;
        expect((top + bottom) / 2, closeTo(r.center.dy - 2, 0.6));
        expect(bottom - top, inInclusiveRange(r.height - 1.5, r.height + 2.5));
        // 1 px outside the lifted card's left edge: accent glow, not background.
        final glow = shot.at(r.left - 1, r.center.dy - 2);
        final v = _rgb(glow);
        expect(v[1] - v[0], greaterThan(15), reason: 'accent-tinted $v');
        expect(v[1] - v[2], greaterThan(5), reason: 'accent-tinted $v');
        expect(plain.at(r.left - 1, r.center.dy - 2), _near(_bg, 2));
      },
    );

    testWidgets(
      'editing paints the paper fill and a 1 px border with no ring',
      (tester) async {
        final (doc, layout) = _lisbon();
        final card = cardOf(layout, doc, 'Time Out Market');
        final r = card.rect;
        final shot = await _render(
          tester,
          layout,
          decorations: MindMapDecorations(editing: card.key),
        );
        // Paper 4 px inside the corners.
        expect(shot.at(r.left + 4, r.top + 4), _near(_paper, 3));
        expect(shot.at(r.right - 4, r.bottom - 4), _near(_paper, 3));
        // A 1 px fg2 border, not lifted: paper again 1.5 px in.
        expect(shot.at(r.left + 0.25, r.center.dy), _near(OmColors.fg2, 6));
        expect(shot.at(r.center.dx, r.top + 0.25), _near(OmColors.fg2, 6));
        expect(shot.at(r.left + 1.5, r.center.dy), _near(_paper, 3));
        expect(shot.at(r.center.dx, r.top + 1.5), _near(_paper, 3));
        // No ring or glow outside.
        for (final p in [
          Offset(r.center.dx, r.top - 1),
          Offset(r.center.dx, r.bottom + 1),
          Offset(r.left - 1, r.top + 4),
          Offset(r.right + 1, r.top + 4),
        ]) {
          expect(shot.at(p.dx, p.dy), _near(_bg, 2), reason: '$p');
        }
        expect(_ringRows(shot, r), isNull);
      },
    );

    testWidgets(
      'find draws a dashed fg0 outline on other matches and a solid one on the current match',
      (tester) async {
        final (doc, layout) = _lisbon();
        final other = cardOf(layout, doc, 'Belém Tower');
        final current = cardOf(layout, doc, 'Time Out Market');
        final shot = await _render(
          tester,
          layout,
          decorations: MindMapDecorations(
            findMatches: {other.key},
            currentMatch: current.key,
          ),
        );
        const radius = 8.0 + 4;
        final (otherColumns, otherPixels) = _outlineBand(
          shot,
          other,
          2,
          7,
          radius,
        );
        final (currentColumns, currentPixels) = _outlineBand(
          shot,
          current,
          2,
          7,
          radius,
        );
        // Dashed: alternating lit and unlit columns along the edge.
        final lit = otherColumns.where((b) => b).length / otherColumns.length;
        expect(lit, inExclusiveRange(0.25, 0.85), reason: 'dashed, lit $lit');
        var flips = 0;
        for (var i = 1; i < otherColumns.length; i++) {
          if (otherColumns[i] != otherColumns[i - 1]) flips++;
        }
        expect(flips, greaterThanOrEqualTo(6));
        // Solid: every column lit, and about 2 px thick (8 device rows).
        expect(currentColumns, everyElement(isTrue));
        expect(_outlineThickness(shot, current.rect), inInclusiveRange(6, 10));
        // Never a branch hue: every outline-band pixel is neutral.
        for (final c in [...otherPixels, ...currentPixels]) {
          expect(_chroma(c), lessThan(40), reason: 'neutral ${_rgb(c)}');
        }
        // The current match's text sits on an fg0 chip; the other match has
        // no fill.
        int chipPixels(Rect r) {
          var n = 0;
          var all = 0;
          final inner = r.deflate(3);
          for (var y = inner.top; y < inner.bottom; y += 1 / _scale) {
            for (var x = inner.left; x < inner.right; x += 1 / _scale) {
              all++;
              if (_dist(shot.at(x, y), OmColors.fg0) <= 8) n++;
            }
          }
          return (1000 * n / all).round();
        }

        expect(chipPixels(current.rect), greaterThan(150));
        expect(chipPixels(other.rect), lessThan(10));
        // Without the flags: no outline.
        final plain = await _render(tester, layout);
        final (plainColumns, _) = _outlineBand(plain, current, 2, 7, radius);
        expect(plainColumns, everyElement(isFalse));
      },
    );
  });

  testWidgets('a probe on each connector reads its branch hue', (tester) async {
    final (_, layout) = _lisbon();
    final shot = await _render(tester, layout);
    var probes = 0;
    for (final card in layout.nodes.values) {
      if (card.role == MindMapRole.central) continue;
      final c = card.connector;
      expect(c, hasLength(4), reason: card.key);
      // The last run into the card is this connector's alone (trunks are
      // shared by siblings).
      final p = Offset((c[2].dx + c[3].dx) / 2, c[3].dy);
      final color = shot.at(p.dx, p.dy);
      expect(
        _chroma(color),
        greaterThan(25),
        reason: '${card.key} ${_rgb(color)}',
      );
      expect(
        _nearestHue(color),
        card.colorIndex % 5,
        reason: '${card.key} ${_rgb(color)}',
      );
      probes++;
    }
    expect(probes, greaterThan(15));
  });

  group('node content (R8, R11, R28)', () {
    /// Rows in the card's text band where no column of the text span shows
    /// the card fill: a line drawn through the whole text.
    int struckRows(_Shot shot, Rect r) {
      var rows = 0;
      for (var y = r.center.dy - 4; y <= r.center.dy + 4; y += 1 / _scale) {
        var gap = false;
        for (var x = r.left + 36; x < r.right - 20; x += 1 / _scale) {
          if (_dist(shot.at(x, y), OmColors.surface3) <= 6) {
            gap = true;
            break;
          }
        }
        if (!gap) rows++;
      }
      return rows;
    }

    testWidgets(
      'a done task has a strikethrough through its text and an open task has none',
      (tester) async {
        final (doc, layout) = _lisbon();
        final done = cardOf(layout, doc, 'Flights booked');
        final open = cardOf(layout, doc, 'Book by Friday');
        expect(done.node.task, MindMapTask.done);
        expect(open.node.task, MindMapTask.open);
        final shot = await _render(tester, layout);
        expect(struckRows(shot, done.rect), greaterThan(0));
        expect(struckRows(shot, open.rect), 0);
        // Text was drawn in both (not an empty card).
        for (final card in [done, open]) {
          var ink = 0;
          final r = card.rect;
          for (var x = r.left + 36; x < r.right - 20; x += 1 / _scale) {
            if (_dist(shot.at(x, r.center.dy), OmColors.surface3) > 30) ink++;
          }
          expect(ink, greaterThan(10), reason: card.key);
        }
      },
    );

    testWidgets('a node with continuation lines draws the note marker', (
      tester,
    ) async {
      final (doc, layout) = _lisbon();
      final tram = cardOf(layout, doc, 'Tram 28');
      expect(tram.node.hasNote, isTrue);
      final shot = await _render(tester, layout);
      final r = tram.rect;
      var drawn = 0;
      for (var y = r.center.dy - 6; y < r.center.dy + 6; y += 1 / _scale) {
        for (var x = r.right - 26; x < r.right - 13; x += 1 / _scale) {
          if (_dist(shot.at(x, y), OmColors.surface3) > 30) drawn++;
        }
      }
      expect(drawn, greaterThan(20), reason: 'marker pixels');
    });

    testWidgets('an empty node draws a faint placeholder', (tester) async {
      final doc = MindMapDocument.parse('Empty', '- Alpha\n  - \n  - Bravo\n');
      final empty = doc.nodes.firstWhere((n) => n.text.trim().isEmpty);
      final layout = layoutMindMap(
        doc,
        const MindMapViewState(),
        MindMapMetrics.desktop,
        mindMapTextMeasurer(MindMapMetrics.desktop),
      );
      final card = layout.nodes[empty.indexKey];
      expect(card, isNotNull, reason: 'the empty node is laid out');
      final shot = await _render(tester, layout);
      final inner = card!.rect.deflate(3);
      var drawn = 0;
      var brightest = 0.0;
      for (var y = inner.top; y < inner.bottom; y += 1 / _scale) {
        for (var x = inner.left; x < inner.right; x += 1 / _scale) {
          final c = shot.at(x, y);
          if (_dist(c, OmColors.surface3) > 20) drawn++;
          brightest = math.max(brightest, _luma(c));
        }
      }
      expect(drawn, greaterThan(20), reason: 'placeholder pixels');
      expect(
        brightest,
        lessThanOrEqualTo(_luma(OmColors.fg3) + 12),
        reason: 'faint (fg3)',
      );
      expect(
        card.rect.width,
        greaterThan(26 + 20),
        reason: 'sized for the placeholder',
      );
    });

    testWidgets(
      'empty nodes read Empty and an empty central node reads Central idea',
      (tester) async {
        final doc = MindMapDocument.parse('', '- Alpha\n  - \n  - Bravo\n');
        expect(doc.central.text.trim(), isEmpty);
        final measure = FakeMeasure();
        final layout = layoutWith(doc, measure: measure);
        expect(layout.nodes, isNotEmpty);
        expect(measure.calls, contains('Central idea|central'));
        expect(measure.calls, contains('Empty|node'));
        expect(measure.calls, isNot(contains('Empty|central')));
        expect(mindMapPlaceholder(MindMapRole.central), 'Central idea');
        expect(mindMapPlaceholder(MindMapRole.node), 'Empty');
        expect(mindMapPlaceholder(MindMapRole.mainBranch), 'Empty');
      },
    );

    testWidgets(
      'an empty central node edited reads the derived editing placeholder and otherwise fg3',
      (tester) async {
        final style = MindMapPaintStyle.standard;
        expect(style.editingPlaceholder, _near(const Color(0xFFB8B7B1), 3));
        final doc = MindMapDocument.parse('', '- Alpha\n');
        final layout = layoutMindMap(
          doc,
          const MindMapViewState(),
          MindMapMetrics.desktop,
          mindMapTextMeasurer(MindMapMetrics.desktop),
        );
        final central = layout.nodes['c']!;
        double brightest(_Shot shot) {
          final inner = central.rect.deflate(3);
          var best = 0.0;
          for (var y = inner.top; y < inner.bottom; y += 1 / _scale) {
            for (var x = inner.left; x < inner.right; x += 1 / _scale) {
              best = math.max(best, _luma(shot.at(x, y)));
            }
          }
          return best;
        }

        final plain = await _render(tester, layout);
        final edited = await _render(
          tester,
          layout,
          decorations: const MindMapDecorations(editing: 'c'),
        );
        expect(brightest(plain), lessThanOrEqualTo(_luma(OmColors.fg3) + 12));
        // The edited placeholder is the lighter derived colour, not fg0.
        expect(
          brightest(edited),
          inInclusiveRange(
            _luma(OmColors.fg3) + 40,
            _luma(const Color(0xFFB8B7B1)) + 6,
          ),
        );
      },
    );
  });

  group('boards (AC 23)', () {
    const crop = Rect.fromLTRB(269, 105, 1440, 815);

    Future<void> compareBoard(
      WidgetTester tester, {
      required String board,
      required MindMapLayoutStyle style,
      required bool ginjinha,
      required double zoom,
      required Offset central,
      required MindMapDecorations Function(MindMapDocument) decorations,
      required List<Offset> probes,
    }) async {
      final doc = lisbonDoc(ginjinha: ginjinha);
      // The boards' card widths come from the font the design was drawn in,
      // which a test machine does not have: card widths use the board text
      // widths, heights the real measurer's (the layout rules stay real).
      final real = mindMapTextMeasurer(MindMapMetrics.desktop);
      final boardWidths = boardTextWidths();
      final layout = layoutMindMap(
        doc,
        lisbonViewState(style).forDocument(doc),
        MindMapMetrics.desktop,
        MindMapMeasurer(
          (text, role) => Size(
            boardWidths[text] ?? real.measure(text, role).width,
            real.measure(text, role).height,
          ),
        ),
      );
      expect(layout.nodes, isNotEmpty, reason: 'the map is laid out');
      final centralRect = layout.nodes['c']!.rect;
      final file = File('../design/348-mind-maps/$board.png');
      expect(file.existsSync(), isTrue, reason: board);
      final w = crop.width.round();
      final h = crop.height.round();
      final (rendered, expected) = (await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        canvas.drawRect(Offset.zero & crop.size, Paint()..color = _bg);
        canvas
          ..translate(central.dx - crop.left, central.dy - crop.top)
          ..scale(zoom)
          ..translate(-centralRect.left, -centralRect.top);
        paintMindMap(
          canvas,
          layout,
          MindMapPaintStyle.standard,
          decorations: decorations(doc),
        );
        final picture = recorder.endRecording();
        final image = await picture.toImage(w, h);
        final mine = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        image.dispose();
        picture.dispose();

        final codec = await ui.instantiateImageCodec(file.readAsBytesSync());
        final frame = await codec.getNextFrame();
        final cropper = ui.PictureRecorder();
        Canvas(cropper)
            .drawImageRect(frame.image, crop, Offset.zero & crop.size, Paint());
        final cropped = cropper.endRecording();
        final boardImage = await cropped.toImage(w, h);
        final theirs = await boardImage.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        boardImage.dispose();
        cropped.dispose();
        frame.image.dispose();
        codec.dispose();
        return (mine!.buffer.asUint8List(), theirs!.buffer.asUint8List());
      }))!;

      var differing = 0;
      for (var i = 0; i < rendered.length; i += 4) {
        for (var k = 0; k < 3; k++) {
          if ((rendered[i + k] - expected[i + k]).abs() > 24) {
            differing++;
            break;
          }
        }
      }
      final percent = 100 * differing / (w * h);
      // ignore: avoid_print
      print('WI357 mismatch $board: ${percent.toStringAsFixed(2)}%');

      // D14 probes: card fill 4 px inside each listed card's top-left corner.
      Color px(Uint8List b, Offset p) {
        final x = (p.dx - crop.left).floor();
        final y = (p.dy - crop.top).floor();
        final i = 4 * (y * w + x);
        return Color.fromARGB(255, b[i], b[i + 1], b[i + 2]);
      }

      for (final p in probes) {
        final at = p + const Offset(4, 4);
        expect(
          px(rendered, at),
          _near(px(expected, at), 24),
          reason: '$board fill at $p',
        );
      }
      expect(percent, lessThanOrEqualTo(3.0), reason: '$board mismatch');
    }

    testWidgets('the D1 map region matches board D1 within tolerance', (
      tester,
    ) async {
      await compareBoard(
        tester,
        board: 'D1-balanced-layout-node-selected',
        style: MindMapLayoutStyle.balanced,
        ginjinha: false,
        zoom: 0.9,
        central: const Offset(730.74, 465.70),
        decorations: (doc) => MindMapDecorations(
          selected: nodeByText(doc, 'Pastéis de nata').indexKey,
        ),
        probes: const [
          Offset(730.74, 465.70),
          Offset(940.24, 363.10),
          Offset(940.24, 453.10),
          Offset(940.24, 562.90),
          Offset(642.89, 427.90),
          Offset(596.72, 537.70),
          Offset(1247.41, 526.0),
          Offset(1086.04, 544.0),
        ],
      );
    });

    testWidgets('the D2 map region matches board D2 within tolerance', (
      tester,
    ) async {
      await compareBoard(
        tester,
        board: 'D2-right-layout-editing-a-new-sibling',
        style: MindMapLayoutStyle.right,
        ginjinha: true,
        zoom: 1,
        central: const Offset(511.41, 463.0),
        decorations: (doc) => MindMapDecorations(
          editing: nodeByText(doc, 'Ginjinha in Rossio').indexKey,
        ),
        probes: const [
          Offset(511.41, 463.0),
          Offset(744.19, 205.0),
          Offset(744.19, 305.0),
          Offset(744.19, 449.0),
          Offset(744.19, 615.0),
          Offset(744.19, 737.0),
          Offset(906.19, 518.0),
          Offset(1085.48, 386.0),
        ],
      );
    });
  });
}
