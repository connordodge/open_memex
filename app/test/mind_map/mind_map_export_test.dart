// WI #377 (C7, Spec #349 R56-R58, TD11; rulings D3, D16; pack 377): the
// export composer and the export file name.
//
// `composeMindMapPng` / `composeMindMapPdf` lay the map out with
// `layoutMindMap` and paint it with `paintMindMap(..., decorations:
// MindMapDecorations.none)` into a PictureRecorder: the whole map (bounds
// plus a 48 px margin on every side) on the paper colour, from the saved
// view state. PNG: ratio min(2, 16384 / longest side). PDF: one page of the
// same size in pt, scaled so neither side passes 14,400 pt, holding the PNG
// rendering.
//
// Sizes are checked against the bytes: the PNG's IHDR, the PDF's MediaBox.
// The size tests use a central-only map with zero card padding and a fixed
// measurer, so the card (and the bounds) is exactly the measured size.
//
// These are plain `test`s (real async: Picture.toImage and PNG encoding
// complete). flutter_test_config.dart preloads the bundled fonts.
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';
import 'package:open_memex_app/src/mind_map/mind_map_export.dart';
import 'package:open_memex_app/src/mind_map/mind_map_layout.dart';
import 'package:open_memex_app/src/mind_map/mind_map_paint.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';

import '../support/wi377_export_fakes.dart';
import 'mind_map_layout_fixtures.dart';

/// Central card = measured text exactly (no padding, no minimum height).
const _flat = MindMapMetrics(
  central: MindMapRoleMetrics(
    radius: 12,
    font: MindMapFont.serif,
    fontSize: 22,
    fontWeight: FontWeight.w500,
  ),
  borderWidth: 1,
);

/// A one-node map whose bounds plus margin are [logical].
({MindMapDocument doc, MindMapMeasurer measurer}) _sized(ui.Size logical) => (
  doc: MindMapDocument.parse('Sized', ''),
  measurer: MindMapMeasurer(
    (_, _) => ui.Size(logical.width - 96, logical.height - 96),
  ),
);

Future<MindMapPngExport> _png(ui.Size logical) {
  final m = _sized(logical);
  return composeMindMapPng(
    doc: m.doc,
    viewState: const MindMapViewState(),
    metrics: _flat,
    measurer: m.measurer,
  );
}

Future<MindMapPdfExport> _pdf(ui.Size logical) {
  final m = _sized(logical);
  return composeMindMapPdf(
    doc: m.doc,
    viewState: const MindMapViewState(),
    metrics: _flat,
    measurer: m.measurer,
  );
}

const _slow = Timeout(Duration(minutes: 3));

/// The image position of map point [p] in an export of a map with
/// [bounds] at [ratio].
Offset _toImage(Offset p, Rect bounds, double ratio) =>
    (p - bounds.topLeft + const Offset(48, 48)) * ratio;

void main() {
  final style = MindMapPaintStyle.standard;

  group('PNG size (AC 1, AC 2)', () {
    test('a 600 by 400 map exports a 1200 by 800 png', () async {
      final out = await _png(const ui.Size(600, 400));
      expect(pngIhdrSize(out.bytes), (1200, 800));
      expect(out.width, 1200);
      expect(out.height, 800);
      expect(out.pixelRatio, 2);
      expect(out.logicalSize.width, closeTo(600, 0.001));
      expect(out.logicalSize.height, closeTo(400, 0.001));
    });

    test('a 10000 by 2000 map lowers the ratio to fit 16384 px', () async {
      // ratio = 16384 / 10000 = 1.6384; height 2000 * 1.6384 = 3276.8,
      // which may round (3277) or floor (3276).
      final out = await _png(const ui.Size(10000, 2000));
      final (w, h) = pngIhdrSize(out.bytes);
      expect(w, 16384);
      expect(h, anyOf(3276, 3277));
      expect(out.width, w);
      expect(out.height, h);
      expect(out.pixelRatio, closeTo(1.6384, 1e-9));
    }, timeout: _slow);

    test('a map exactly 8192 wide exports 16384 px at ratio 2', () async {
      final out = await _png(const ui.Size(8192, 400));
      expect(pngIhdrSize(out.bytes), (16384, 800));
      expect(out.pixelRatio, 2);
    }, timeout: _slow);

    test('a tall map lowers the ratio by its height', () async {
      // The longest side may be the height: 1000 x 9000 -> ratio
      // 16384 / 9000, height 16384.
      final out = await _png(const ui.Size(1000, 9000));
      final (w, h) = pngIhdrSize(out.bytes);
      expect(h, 16384);
      expect(w, anyOf(1820, 1821));
      expect(out.pixelRatio, closeTo(16384 / 9000, 1e-9));
    }, timeout: _slow);
  });

  group('the whole map on paper (AC 3)', () {
    test('every node is inside the png at its 2x position', () async {
      final doc = lisbonDoc();
      const view = MindMapViewState();
      final layout = layoutMindMap(
        doc,
        view.forDocument(doc),
        MindMapMetrics.desktop,
        mindMapTextMeasurer(MindMapMetrics.desktop),
      );
      final out = await composeMindMapPng(doc: doc, viewState: view);
      final b = layout.bounds;
      expect(out.logicalSize.width, closeTo(b.width + 96, 0.01));
      expect(out.logicalSize.height, closeTo(b.height + 96, 0.01));
      expect(out.pixelRatio, 2);
      final px = await decodeWi377Png(out.bytes);
      expect((px.width, px.height), pngIhdrSize(out.bytes));
      expect(layout.nodes, hasLength(25), reason: 'D2 map, nothing folded');
      for (final card in layout.nodes.values) {
        final r = Rect.fromPoints(
          _toImage(card.rect.topLeft, b, 2),
          _toImage(card.rect.bottomRight, b, 2),
        );
        expect(r.left, greaterThanOrEqualTo(0), reason: card.key);
        expect(r.top, greaterThanOrEqualTo(0), reason: card.key);
        expect(r.right, lessThanOrEqualTo(px.width), reason: card.key);
        expect(r.bottom, lessThanOrEqualTo(px.height), reason: card.key);
        // D14a: 4 px inside the left edge at its midpoint is card fill.
        final probe = _toImage(
          Offset(card.rect.left + 4, card.rect.center.dy),
          b,
          2,
        );
        expect(
          px.near(probe.dx, probe.dy, style.background, tolerance: 4),
          isFalse,
          reason: 'card ${card.key} is painted at its 2x position',
        );
      }
    });

    test('the margin is the paper colour on every side', () async {
      final doc = lisbonDoc(ginjinha: false);
      final out = await composeMindMapPng(
        doc: doc,
        viewState: lisbonViewState(MindMapLayoutStyle.balanced),
      );
      expect(out.pixelRatio, 2);
      pngIhdrSize(out.bytes);
      final px = await decodeWi377Png(out.bytes);
      final w = px.width;
      final h = px.height;
      // 96 px of margin at 2x: probe 10 px in from each edge and corner.
      for (final (x, y) in [
        (10, 10),
        (w - 11, 10),
        (10, h - 11),
        (w - 11, h - 11),
        (w ~/ 2, 10),
        (w ~/ 2, h - 11),
        (10, h ~/ 2),
        (w - 11, h ~/ 2),
      ]) {
        expect(px.at(x, y), 0x07090B, reason: 'paper (surface0) at ($x, $y)');
      }
    });
  });

  group('folds (AC 5)', () {
    test('a folded branch is exported folded with its badge', () async {
      final doc = lisbonDoc(ginjinha: false);
      final view = lisbonViewState(MindMapLayoutStyle.balanced);
      final measurer = mindMapTextMeasurer(MindMapMetrics.desktop);
      final folded = layoutMindMap(
        doc,
        view.forDocument(doc),
        MindMapMetrics.desktop,
        measurer,
      );
      final open = layoutMindMap(
        doc,
        const MindMapViewState().forDocument(doc),
        MindMapMetrics.desktop,
        measurer,
      );
      final miradouros = cardOf(folded, doc, 'Miradouros');
      expect(miradouros.hiddenCount, 4, reason: 'fixture: Miradouros +4');

      final out = await composeMindMapPng(doc: doc, viewState: view);
      final b = folded.bounds;
      expect(out.logicalSize.width, closeTo(b.width + 96, 0.01));
      expect(out.logicalSize.height, closeTo(b.height + 96, 0.01));
      final px = await decodeWi377Png(out.bytes);

      // The +4 badge: 3 px inside its right end (14 px from the card's
      // right edge), at the card's mid-height.
      final badge = _toImage(
        Offset(miradouros.rect.right - 14 - 3, miradouros.rect.center.dy),
        b,
        2,
      );
      expect(
        px.near(badge.dx, badge.dy, style.badgeFill, tolerance: 24),
        isTrue,
        reason: 'the fold badge is painted',
      );

      // Where the hidden descendants would be, there is only paper.
      var probed = 0;
      for (final text in [
        'Graça',
        'Senhora do Monte',
        'São Pedro de Alcântara',
        'Sunset kiosk',
      ]) {
        final hidden = cardOf(open, doc, text);
        expect(folded.nodes.keys, isNot(contains(hidden.key)));
        final p = _toImage(hidden.rect.center, b, 2);
        if (p.dx < 0 || p.dy < 0 || p.dx >= px.width || p.dy >= px.height) {
          continue;
        }
        final covered = folded.nodes.values.any(
          (c) => c.rect.inflate(6).contains(hidden.rect.center),
        );
        if (covered) continue;
        probed++;
        expect(
          px.near(p.dx, p.dy, style.background),
          isTrue,
          reason: '$text is not drawn',
        );
      }
      expect(probed, greaterThan(0), reason: 'at least one hidden probe');
    });

    test('the png size follows the saved folds', () async {
      final doc = lisbonDoc(ginjinha: false);
      final folded = await composeMindMapPng(
        doc: doc,
        viewState: lisbonViewState(MindMapLayoutStyle.balanced),
      );
      final open = await composeMindMapPng(
        doc: doc,
        viewState: const MindMapViewState(),
      );
      final measurer = mindMapTextMeasurer(MindMapMetrics.desktop);
      Size expected(MindMapViewState v) {
        final b = layoutMindMap(
          doc,
          v.forDocument(doc),
          MindMapMetrics.desktop,
          measurer,
        ).bounds;
        return Size(b.width + 96, b.height + 96);
      }

      final foldedSize = expected(lisbonViewState(MindMapLayoutStyle.balanced));
      final openSize = expected(const MindMapViewState());
      expect(foldedSize, isNot(openSize), reason: 'fixture: folds change it');
      expect(pngIhdrSize(folded.bytes), wi377PixelSize(foldedSize));
      expect(pngIhdrSize(open.bytes), wi377PixelSize(openSize));
    });
  });

  group('PDF (AC 6, AC 7)', () {
    test(
      'a 600 by 400 map exports one 600 by 400 pt page with one image',
      () async {
        final out = await _pdf(const ui.Size(600, 400));
        expect(out.bytes.length, greaterThan(5));
        expect(String.fromCharCodes(out.bytes.sublist(0, 5)), '%PDF-');
        expect(out.pageSize.width, closeTo(600, 0.01));
        expect(out.pageSize.height, closeTo(400, 0.01));
        final pdf = Wi377Pdf.parse(out.bytes);
        expect(pdf.pageCount, 1, reason: 'exactly one page');
        final boxes = pdf.mediaBoxes;
        expect(boxes, isNotEmpty, reason: 'a MediaBox');
        for (final box in boxes) {
          expect(box.width, closeTo(600, 0.01));
          expect(box.height, closeTo(400, 0.01));
        }
        expect(pdf.drawnObjects, 1, reason: 'the page draws one image');
        expect(pdf.imageObjects, greaterThanOrEqualTo(1));
        // The page holds the 2x PNG rendering ...
        expect(pdf.imageSizes, contains((1200, 800)));
        // ... filling the page.
        expect(
          pdf.scaleMatrices.any(
            (m) => (m.$1 - 600).abs() < 0.01 && (m.$2 - 400).abs() < 0.01,
          ),
          isTrue,
          reason: 'the image is drawn 600 x 400 pt',
        );
      },
    );

    test('a 20000 by 5000 map exports a 14400 by 3600 pt page', () async {
      final out = await _pdf(const ui.Size(20000, 5000));
      expect(out.pageSize.width, closeTo(14400, 0.01));
      expect(out.pageSize.height, closeTo(3600, 0.01));
      final pdf = Wi377Pdf.parse(out.bytes);
      expect(pdf.pageCount, 1);
      final boxes = pdf.mediaBoxes;
      expect(boxes, isNotEmpty);
      for (final box in boxes) {
        expect(box.width, closeTo(14400, 0.5));
        expect(box.height, closeTo(3600, 0.5));
      }
      expect(pdf.drawnObjects, 1);
      // The image fills the page: drawn 14400 x 3600 pt, not at the unscaled
      // 20000 x 5000 (which would crop the map).
      expect(
        pdf.scaleMatrices.any(
          (m) => (m.$1 - 14400).abs() < 0.5 && (m.$2 - 3600).abs() < 0.5,
        ),
        isTrue,
        reason: 'the image is drawn 14400 x 3600 pt',
      );
      // 20000 x 5000 logical -> ratio 16384 / 20000.
      expect(pdf.imageSizes, contains((16384, 4096)));
    }, timeout: _slow);

    test('a map exactly 14400 pt wide is not scaled', () async {
      final out = await _pdf(const ui.Size(14400, 1000));
      expect(out.pageSize.width, closeTo(14400, 0.01));
      expect(out.pageSize.height, closeTo(1000, 0.01));
      final boxes = Wi377Pdf.parse(out.bytes).mediaBoxes;
      expect(boxes, isNotEmpty);
      for (final box in boxes) {
        expect(box.width, closeTo(14400, 0.5));
        expect(box.height, closeTo(1000, 0.5));
      }
    }, timeout: _slow);

    test('a tall map scales the page by its height', () async {
      // 3000 x 18000 -> 2400 x 14400 (scale 0.8).
      final out = await _pdf(const ui.Size(3000, 18000));
      expect(out.pageSize.width, closeTo(2400, 0.01));
      expect(out.pageSize.height, closeTo(14400, 0.01));
      final pdf = Wi377Pdf.parse(out.bytes);
      expect(
        pdf.scaleMatrices.any(
          (m) => (m.$1 - 2400).abs() < 0.5 && (m.$2 - 14400).abs() < 0.5,
        ),
        isTrue,
        reason: 'the image is drawn 2400 x 14400 pt',
      );
    }, timeout: _slow);

    test('the pdf image holds the same pixels as the png export', () async {
      final doc = lisbonDoc(ginjinha: false);
      final view = lisbonViewState(MindMapLayoutStyle.balanced);
      final png = await composeMindMapPng(doc: doc, viewState: view);
      final pdf = await composeMindMapPdf(doc: doc, viewState: view);
      final px = await decodeWi377Png(png.bytes);
      final streams = Wi377Pdf.imageStreams(pdf.bytes);
      expect(streams, hasLength(1), reason: 'one image XObject');
      expect(Wi377Pdf.parse(pdf.bytes).imageSizes, [(px.width, px.height)]);
      // Opaque paper: packed RGB, 3 bytes a pixel, the png's pixels.
      final rgb = streams.single;
      expect(rgb.length, px.width * px.height * 3);
      var differing = 0;
      for (var i = 0; i < px.width * px.height; i++) {
        if (rgb[3 * i] != px.rgba[4 * i] ||
            rgb[3 * i + 1] != px.rgba[4 * i + 1] ||
            rgb[3 * i + 2] != px.rgba[4 * i + 2]) {
          differing++;
        }
      }
      expect(differing, 0, reason: 'pixels that differ from the png export');
      // A probe in the paper margin and one in a card are not the same colour.
      expect(px.at(10, 10), 0x07090B);
      expect(
        (rgb[0] << 16) | (rgb[1] << 8) | rgb[2],
        0x07090B,
        reason: 'the first pixel is the paper colour',
      );
    }, timeout: _slow);
  });

  group('file name (AC 8)', () {
    test('the export file name is the title plus the extension', () {
      expect(
        mindMapExportFileName('Trip to Lisbon', MapExportFormat.png),
        'Trip to Lisbon.png',
      );
      expect(
        mindMapExportFileName('Trip to Lisbon', MapExportFormat.pdf),
        'Trip to Lisbon.pdf',
      );
    });

    test('slashes and colons in the title become hyphens', () {
      expect(
        mindMapExportFileName('Q3/Q4: plan', MapExportFormat.pdf),
        'Q3-Q4- plan.pdf',
      );
      expect(mindMapExportFileName('a:b/c', MapExportFormat.png), 'a-b-c.png');
    });

    test('an empty title exports as Mind map', () {
      expect(mindMapExportFileName('', MapExportFormat.png), 'Mind map.png');
      expect(mindMapExportFileName('', MapExportFormat.pdf), 'Mind map.pdf');
    });

    test(
      'a blank title exports as Mind map and a spaced title keeps its name',
      () {
        expect(
          mindMapExportFileName('  ', MapExportFormat.png),
          'Mind map.png',
        );
        expect(mindMapExportTitle(' \t'), 'Mind map');
        expect(mindMapExportTitle(' Trip '), ' Trip ');
      },
    );
  });
}
