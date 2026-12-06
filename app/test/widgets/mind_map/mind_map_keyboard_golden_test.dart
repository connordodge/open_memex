// WI #360 (A6, Spec #349 R30, R32; design pack
// design/348-mind-maps/packs/360.md): goldens of the node menu (board D4)
// and the key-hint strip (board D1), in the fonts and Lucide icons the app
// ships, each compared with the board PNG.
//
// Each test pins the app's rendering with `matchesGoldenFile` (the
// implementer writes the goldens with `flutter test --update-goldens
// test/widgets/mind_map/mind_map_keyboard_golden_test.dart`; the comparator
// allows 0.5% for antialiasing across machines) and compares the same
// region with the board: a pixel differs when a channel differs by more
// than 24/255, as A5's golden test counts, and prints a `WI360 mismatch`
// line for the PR body. Pack 360 names no tolerance; these are text-heavy
// crops, so they take A5's accepted text-crop bounds (lead ruling on #389:
// 15% for a text crop, 20% for small bordered chips), and the ink box
// inside each crop (rows, caps and labels, which antialiasing does not
// move) must lie within 3 px of the board's. Board rects at 100%: D4's menu
// 1059,444 232 x 270 (pack: pointer 1290,439, flipped left); D1's strip
// 289,822 522 x 35 (map area left + 20, status bar top - 52).
//
// This file does not call holdFontFetches(): flutter_test_config.dart
// preloads the bundled fonts.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/mind_map_keyboard_rig.dart';
import '../../support/mind_map_pump.dart';

const _packDir = '../design/348-mind-maps/packs/360';
const _d4 = 'D4-right-click-node-menu-add-handle';
const _d1 = 'D1-balanced-layout-node-selected';
const _d4Menu = Rect.fromLTWH(1059, 444, 232, 270);
const _d1Strip = Rect.fromLTWH(289, 822, 522, 35);

class _Wi360TolerantComparator extends LocalFileComparator {
  _Wi360TolerantComparator(super.testFile, this.tolerance);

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

/// The RGBA pixels of [rect] of board [board].
Future<Uint8List> _wi360BoardPixels(
  WidgetTester tester,
  String board,
  Rect rect,
) async {
  final file = File('$_packDir/$board.png');
  expect(file.existsSync(), isTrue, reason: board);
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

/// The percentage of pixels of the app region at [appTopLeft] and the
/// board's [boardRect] (same size) that differ by more than 24/255.
Future<double> _wi360Mismatch(
  WidgetTester tester,
  MindMapHarness h,
  String board,
  Offset appTopLeft,
  Rect boardRect,
) async {
  final size = boardRect.size;
  final mine = await h.pixels(appTopLeft & size);
  final theirs = await _wi360BoardPixels(tester, board, boardRect);
  expect(mine.length, theirs.length, reason: '$board region sizes');
  var differing = 0;
  for (var i = 0; i < mine.length; i += 4) {
    for (var k = 0; k < 3; k++) {
      if ((mine[i + k] - theirs[i + k]).abs() > 24) {
        differing++;
        break;
      }
    }
  }
  final percent = 100 * differing / (size.width * size.height);
  // ignore: avoid_print
  print('WI360 mismatch $board: ${percent.toStringAsFixed(2)}%');
  return percent;
}

/// The box of the pixels of [rgba] ([size], RGBA) that are not the most
/// common colour, ignoring [inset] px at each edge.
Rect _wi360Ink(Uint8List rgba, Size size, {int inset = 4}) {
  final w = size.width.round();
  final hgt = size.height.round();
  final counts = <int, int>{};
  int at(int x, int y) {
    final i = 4 * (y * w + x);
    return (rgba[i] << 16) | (rgba[i + 1] << 8) | rgba[i + 2];
  }

  for (var y = 0; y < hgt; y++) {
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

  var left = w, top = hgt, right = -1, bottom = -1;
  for (var y = inset; y < hgt - inset; y++) {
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

/// The largest edge difference (px) between the ink boxes of the app region
/// at [appTopLeft] and the board's [boardRect].
Future<double> _wi360InkOffset(
  WidgetTester tester,
  MindMapHarness h,
  String board,
  Offset appTopLeft,
  Rect boardRect,
) async {
  final size = boardRect.size;
  final mine = _wi360Ink(await h.pixels(appTopLeft & size), size);
  final theirs = _wi360Ink(
    await _wi360BoardPixels(tester, board, boardRect),
    size,
  );
  final offset = [
    (mine.left - theirs.left).abs(),
    (mine.top - theirs.top).abs(),
    (mine.right - theirs.right).abs(),
    (mine.bottom - theirs.bottom).abs(),
  ].reduce(math.max);
  // ignore: avoid_print
  print('WI360 ink $board: app $mine board $theirs offset $offset px');
  return offset;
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
    goldenFileComparator = _Wi360TolerantComparator(
      Uri.parse('${local.basedir}mind_map_keyboard_golden_test.dart'),
      0.005,
    );
  });
  tearDownAll(() => goldenFileComparator = previous!);

  testWidgets(
    'the D4 node menu matches its golden and board D4 within tolerance',
    (tester) async {
      final h = await pumpMindMap(
        tester,
        workspace: false,
        realFonts: true,
        surfaceSize: const Size(1440, 900),
      );
      final at = Offset(tester.view.physicalSize.width - 150, 439);
      await h.panSoThat(h.rectOf('2.0').center, at);
      await h.rightClick('2.0', at: at);
      expect(h.nodeMenu, findsOneWidget);
      // The pointer leaves the menu alone, as on the board.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: at);
      await h.settle();
      final menu = tester.getRect(h.nodeMenu);

      await expectLater(
        h.nodeMenu,
        matchesGoldenFile('goldens/mind_map_360_d4_menu.png'),
      );
      final percent = await _wi360Mismatch(
        tester,
        h,
        _d4,
        menu.topLeft,
        _d4Menu,
      );
      expect(percent, lessThanOrEqualTo(15.0), reason: 'D4 menu mismatch');
      expect(
        await _wi360InkOffset(tester, h, _d4, menu.topLeft, _d4Menu),
        lessThanOrEqualTo(3.0),
      );
    },
  );

  testWidgets(
    'the D1 key hint strip matches its golden and board D1 within tolerance',
    (tester) async {
      final h = await pumpMindMap(
        tester,
        workspace: false,
        realFonts: true,
        surfaceSize: const Size(1440, 900),
      );
      expect(h.keyHints, findsOneWidget);
      final strip = tester.getRect(h.keyHints);

      await expectLater(
        h.keyHints,
        matchesGoldenFile('goldens/mind_map_360_d1_hints.png'),
      );
      expect(strip.width, closeTo(_d1Strip.width, 3), reason: 'pack 522.31');
      expect(strip.height, closeTo(_d1Strip.height, 1), reason: 'pack 35');
      final percent = await _wi360Mismatch(
        tester,
        h,
        _d1,
        strip.topLeft,
        _d1Strip,
      );
      expect(percent, lessThanOrEqualTo(20.0), reason: 'D1 strip mismatch');
      expect(
        await _wi360InkOffset(tester, h, _d1, strip.topLeft, _d1Strip),
        lessThanOrEqualTo(3.0),
      );
    },
  );
}
