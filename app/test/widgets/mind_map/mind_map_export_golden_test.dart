// WI #377 AC 21 (Spec #349; design pack design/348-mind-maps/packs/377.md):
// goldens of the Export menu (board D3 cell 20) and of an exported PNG of
// the D1 fixture map at 2x, in the fonts and Lucide icons the app ships.
//
// The implementer writes the goldens with `flutter test --update-goldens
// test/widgets/mind_map/mind_map_export_golden_test.dart` (the comparator
// allows 0.5% for antialiasing across machines). The menu is also compared
// with the board crop (D3-20 at 100%: the menu box is x251-543, y91-197 of
// the 600x340 cell): a pixel differs when a channel differs by more than
// 24/255 (pack 357). The menu's text is the app's Text widgets (no measurer
// to inject board widths into), so this is the real-font check, bound 6%
// (L-C2-Q2 / A3 AC23 precedent), plus the ink box inside the menu within
// 3 px of the board's (layout, which text antialiasing does not move).
// Each check prints a `WI377 mismatch` / `WI377 ink` line for the PR body.
//
// No board draws the export itself (pack 377: derived from R56/R57), so the
// exported D1 PNG is pinned by its golden and its TD11 size.
//
// This file does not call holdFontFetches(): flutter_test_config.dart
// preloads the bundled fonts.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_export.dart';
import 'package:open_memex_app/src/mind_map/mind_map_layout.dart';
import 'package:open_memex_app/src/mind_map/mind_map_paint.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';
import 'package:open_memex_app/src/state/mind_map_export_sink.dart';

import '../../mind_map/mind_map_layout_fixtures.dart' show lisbonDoc;
import '../../support/mind_map_pump.dart';
import '../../support/wi377_export_fakes.dart';

const _packDir = '../design/348-mind-maps/packs/377';
const _board = 'D3-20-export-menu';

/// The menu box in the D3-20 crop.
const _boardMenu = Rect.fromLTWH(251, 91, 292, 106);

const _button = Key('mind-map-export-button');
const _menu = Key('mind-map-export-menu');

/// Real-font bound for the menu crop (percent of pixels).
const _menuBound = 6.0;

/// How far (px) the ink inside the menu may lie from the board's.
const _inkBound = 3.0;

class _Wi377TolerantComparator extends LocalFileComparator {
  _Wi377TolerantComparator(super.testFile, this.tolerance);

  final double tolerance;

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final result = await GoldenFileComparator.compareLists(
      imageBytes,
      await getGoldenBytes(golden),
    );
    if (result.passed || result.diffPercent <= tolerance) {
      result.dispose();
      return true;
    }
    final error = await generateFailureOutput(result, golden, basedir);
    result.dispose();
    throw FlutterError(error);
  }
}

/// The rendered frame's [rect] (global) as an image.
Future<ui.Image> _capture(WidgetTester tester, Rect rect) async {
  final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
  final image = await tester.runAsync(() => layer.toImage(rect));
  return image!;
}

Future<Uint8List> _rgba(WidgetTester tester, ui.Image image) async {
  final data = await tester.runAsync(
    () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
  );
  return data!.buffer.asUint8List();
}

/// The RGBA pixels of [rect] of the board PNG.
Future<Uint8List> _boardPixels(WidgetTester tester, Rect rect) async {
  final file = File('$_packDir/$_board.png');
  expect(file.existsSync(), isTrue, reason: _board);
  final bytes = await tester.runAsync(() async {
    final codec = await ui.instantiateImageCodec(file.readAsBytesSync());
    final frame = await codec.getNextFrame();
    final recorder = ui.PictureRecorder();
    Canvas(recorder)
        .drawImageRect(frame.image, rect, Offset.zero & rect.size, Paint());
    final picture = recorder.endRecording();
    final image = await picture.toImage(
      rect.width.round(),
      rect.height.round(),
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    picture.dispose();
    frame.image.dispose();
    codec.dispose();
    return data!.buffer.asUint8List();
  });
  return bytes!;
}

double _mismatchPercent(Uint8List mine, Uint8List theirs, Size size) {
  expect(mine.length, theirs.length, reason: 'region sizes');
  var differing = 0;
  for (var i = 0; i < mine.length; i += 4) {
    for (var k = 0; k < 3; k++) {
      if ((mine[i + k] - theirs[i + k]).abs() > 24) {
        differing++;
        break;
      }
    }
  }
  return 100 * differing / (size.width * size.height);
}

/// The box of the pixels in [rgba] (a [size] region) that differ from its
/// most common colour, ignoring [inset] px at every edge (the menu's own
/// border).
Rect _inkBounds(Uint8List rgba, Size size, {int inset = 4}) {
  final w = size.width.round();
  final h = size.height.round();
  int at(int x, int y) {
    final i = 4 * (y * w + x);
    return (rgba[i] << 16) | (rgba[i + 1] << 8) | rgba[i + 2];
  }

  final counts = <int, int>{};
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      counts.update(at(x, y), (n) => n + 1, ifAbsent: () => 1);
    }
  }
  final bg = counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  bool differs(int c) {
    for (final shift in [16, 8, 0]) {
      if ((((c >> shift) & 0xff) - ((bg >> shift) & 0xff)).abs() > 24) {
        return true;
      }
    }
    return false;
  }

  var left = w, top = h, right = -1, bottom = -1;
  for (var y = inset; y < h - inset; y++) {
    for (var x = inset; x < w - inset; x++) {
      if (!differs(at(x, y))) continue;
      left = math.min(left, x);
      top = math.min(top, y);
      right = math.max(right, x + 1);
      bottom = math.max(bottom, y + 1);
    }
  }
  return Rect.fromLTRB(
    left.toDouble(),
    top.toDouble(),
    right.toDouble(),
    bottom.toDouble(),
  );
}

void main() {
  GoldenFileComparator? previous;
  setUpAll(() async {
    final lucide = FontLoader('packages/lucide_icons_flutter/Lucide')
      ..addFont(
        rootBundle.load('packages/lucide_icons_flutter/assets/lucide.ttf'),
      );
    await lucide.load();
    previous = goldenFileComparator;
    final local = goldenFileComparator as LocalFileComparator;
    goldenFileComparator = _Wi377TolerantComparator(
      Uri.parse('${local.basedir}mind_map_export_golden_test.dart'),
      0.005,
    );
  });
  tearDownAll(() => goldenFileComparator = previous!);

  testWidgets('the export menu matches its golden and board D3 cell 20', (
    tester,
  ) async {
    final h = await pumpMindMap(
      tester,
      workspace: false,
      realFonts: true,
      surfaceSize: const Size(1171, 839),
      overrides: [mapExportSinkProvider.overrideWithValue(Wi377FakeSink())],
    );
    expect(find.byKey(_button), findsOneWidget, reason: 'the Export button');
    await tester.tap(find.byKey(_button), kind: PointerDeviceKind.mouse);
    await h.settle();
    expect(find.byKey(_menu), findsOneWidget, reason: 'the Export menu');
    final button = tester.getRect(find.byKey(_button));
    final menu = tester.getRect(find.byKey(_menu));

    // The golden: the open button and the menu with its shadow.
    final region = Rect.fromLTRB(
      menu.left - 24,
      button.top - 8,
      math.max(menu.right, button.right) + 24,
      menu.bottom + 48,
    );
    final golden = await _capture(tester, region);
    await expectLater(
      golden,
      matchesGoldenFile('goldens/mind_map_export_d3_20.png'),
    );

    // The board: the menu box alone.
    final size = _boardMenu.size;
    final mine = await _rgba(
      tester,
      await _capture(tester, menu.topLeft & size),
    );
    final theirs = await _boardPixels(tester, _boardMenu);
    final percent = _mismatchPercent(mine, theirs, size);
    // ignore: avoid_print
    print('WI377 mismatch $_board: ${percent.toStringAsFixed(2)}%');
    expect(percent, lessThanOrEqualTo(_menuBound));

    final inkMine = _inkBounds(mine, size);
    final inkTheirs = _inkBounds(theirs, size);
    final offset = [
      (inkMine.left - inkTheirs.left).abs(),
      (inkMine.top - inkTheirs.top).abs(),
      (inkMine.right - inkTheirs.right).abs(),
      (inkMine.bottom - inkTheirs.bottom).abs(),
    ].reduce(math.max);
    // ignore: avoid_print
    print('WI377 ink $_board: app $inkMine board $inkTheirs offset $offset px');
    expect(offset, lessThanOrEqualTo(_inkBound));
  });

  testWidgets('the exported D1 map matches its golden at 2x', (tester) async {
    final doc = lisbonDoc(ginjinha: false);
    final view = lisbonViewState(MindMapLayoutStyle.balanced);
    final out = await tester.runAsync(
      () => composeMindMapPng(doc: doc, viewState: view),
    );
    final b = layoutMindMap(
      doc,
      view.forDocument(doc),
      MindMapMetrics.desktop,
      mindMapTextMeasurer(MindMapMetrics.desktop),
    ).bounds;
    final want = wi377PixelSize(Size(b.width + 96, b.height + 96));
    expect(pngIhdrSize(out!.bytes), want, reason: 'D1 at 2x');
    final image = await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(out.bytes);
      final frame = await codec.getNextFrame();
      codec.dispose();
      return frame.image;
    });
    expect((image!.width, image.height), want);
    await expectLater(
      image,
      matchesGoldenFile('goldens/mind_map_export_d1_2x.png'),
    );
  });
}
