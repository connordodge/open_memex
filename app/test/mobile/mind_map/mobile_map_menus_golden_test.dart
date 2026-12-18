// WI #374 AC24 (Spec #349; design pack design/348-mind-maps/packs/374.md,
// tolerance 357.md): goldens of the phone node menu (P3), Move… (P3b), the
// undo snackbar after a delete (P7) and the map ⋯ menu (P8) at the iPhone
// size (390×844, the board's safe area: 54 top, 34 bottom) in the fonts and
// Lucide icons the app ships.
//
// Each pins the app's rendering with `matchesGoldenFile` (the implementer
// writes the goldens with `flutter test --update-goldens
// test/mobile/mind_map/mobile_map_menus_golden_test.dart`; the comparator
// allows 0.5% for antialiasing across machines) and prints a `WI374
// mismatch` line for the PR body: the percentage of pixels whose channels
// differ from the board PNG by more than 24/255 (pack 357's rule). The
// overlay each board adds (the menu sheet, the Move… sheet, the snackbar,
// the menu cards) must stay within pack 357's 3% (ruling L-C2-Q2); the
// whole screen, whose map the boards place by hand, is reported only.
//
// This file does not call holdFontFetches(): flutter_test_config.dart
// preloads the bundled fonts.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/mobile_map_pump.dart';
import '../../support/wi374_map_menus.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _packDir = '../design/348-mind-maps/packs/374';

class _Wi374TolerantComparator extends LocalFileComparator {
  _Wi374TolerantComparator(super.testFile, this.tolerance);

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
Future<Uint8List> _boardPixels(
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

/// The percentage of pixels of [region] (global, the board's coordinates)
/// that differ from board [board] by more than 24/255 in a channel.
Future<double> _mismatch(
  WidgetTester tester,
  MobileMapRig rig,
  String board,
  Rect region,
) async {
  final mine = await rig.pixels(region);
  final theirs = await _boardPixels(tester, board, region);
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
  final percent = 100 * differing / (region.width * region.height);
  // ignore: avoid_print
  print('WI374 mismatch $board $region: ${percent.toStringAsFixed(2)}%');
  return percent;
}

/// The whole screen under the status bar.
const _screen = Rect.fromLTWH(0, 54, 390, 790);

/// P3's node menu sheet (390×454 at y390) above the home indicator.
const _p3Sheet = Rect.fromLTRB(0, 390, 390, 810);

/// P3b's Move… sheet (390×354 at y490) above the home indicator.
const _p3bSheet = Rect.fromLTRB(0, 490, 390, 810);

/// P7's snackbar (366×48 at 12,692).
const _p7Snackbar = Rect.fromLTWH(12, 692, 366, 48);

/// P8's four menu cards (x120–380 from y102, 94 + 186 + 94 + 48 and three
/// 6 gaps).
const _p8Cards = Rect.fromLTRB(120, 102, 380, 542);

Future<MobileMapRig> _pump(WidgetTester tester) async {
  final rig = await pumpMobileMap(
    tester,
    realFonts: true,
    animation: wi374Animation,
  );
  expect(rig.view, findsOneWidget);
  return rig;
}

/// Folds See from the sheet, as boards P3 and P8 show (`Fold “See”`).
Future<void> _foldSee(MobileMapRig rig) async {
  await rig.selectNode('3');
  await rig.tapFold();
  await rig.fireDebounce();
  // The fold's snackbar is not on boards P3 and P8.
  await rig.advance(const Duration(seconds: 6));
  expect(rig.ms().undoLabel, 'Fold “See”');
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
    goldenFileComparator = _Wi374TolerantComparator(
      Uri.parse('${local.basedir}mobile_map_menus_golden_test.dart'),
      0.005,
    );
  });
  tearDownAll(() => goldenFileComparator = previous!);

  testWidgets(
    'the P3 node menu matches its golden and board P3 within tolerance',
    (tester) async {
      final rig = await _pump(tester);
      await _foldSee(rig);
      await wi374OpenNodeMenu(rig, '2.0');
      expect(tester.getRect(rig.byKey(wi374NodeMenu)).top, closeTo(390, 1));

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/mobile_map_menus_p3.png'),
      );
      await _mismatch(tester, rig, 'P3-node-menu', _screen);
      final sheet = await _mismatch(tester, rig, 'P3-node-menu', _p3Sheet);
      expect(sheet, lessThanOrEqualTo(3.0), reason: 'pack 357 tolerance');
    },
    variant: _ios,
  );

  testWidgets(
    'the P3b Move sheet matches its golden and board P3b within tolerance',
    (tester) async {
      final rig = await _pump(tester);
      await wi374OpenMove(rig, '2.1');

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/mobile_map_menus_p3b.png'),
      );
      const board = 'P3b-move-no-drag-voiceover-path';
      await _mismatch(tester, rig, board, _screen);
      final sheet = await _mismatch(tester, rig, board, _p3bSheet);
      expect(sheet, lessThanOrEqualTo(3.0), reason: 'pack 357 tolerance');
    },
    variant: _ios,
  );

  testWidgets(
    'the P7 delete snackbar matches its golden and board P7 within tolerance',
    (tester) async {
      final rig = await _pump(tester);
      await wi374OpenNodeMenu(rig, '2');
      await rig.tapKey('mobile-map-node-delete');
      final bar = tester.getRect(rig.byKey(wi374Snackbar));
      expect(bar.left, closeTo(_p7Snackbar.left, 0.5));
      expect(bar.top, closeTo(_p7Snackbar.top, 1));
      expect(bar.width, closeTo(_p7Snackbar.width, 0.5));
      expect(bar.height, closeTo(_p7Snackbar.height, 0.5));

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/mobile_map_menus_p7.png'),
      );
      const board = 'P7-undo-snackbar-after-delete';
      await _mismatch(tester, rig, board, _screen);
      final snack = await _mismatch(tester, rig, board, _p7Snackbar);
      expect(snack, lessThanOrEqualTo(3.0), reason: 'pack 357 tolerance');
    },
    variant: _ios,
  );

  testWidgets(
    'the P8 map menu matches its golden and board P8 within tolerance',
    (tester) async {
      final rig = await _pump(tester);
      await _foldSee(rig);
      rig.map().clearSelection();
      await rig.settle();
      await wi374OpenMapMenu(rig);

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/mobile_map_menus_p8.png'),
      );
      const board = 'P8-map-menu-undo-export';
      await _mismatch(tester, rig, board, _screen);
      final cards = await _mismatch(tester, rig, board, _p8Cards);
      expect(cards, lessThanOrEqualTo(3.0), reason: 'pack 357 tolerance');
    },
    variant: _ios,
  );
}
