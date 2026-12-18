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
// the menu cards) is held to 6% (ruling L-C4-Q1: no measurer injects widths
// for these real-font labels), guarded against a hidden layout bug by exact
// geometry and colour checks (within 2 px: `_expectBoxes`, `_expectLabel`).
// The map under the scrim (the screen outside the overlay) is laid out with
// the boards' text widths and panned to the board's anchor card, as #372's
// goldens do, and held to 3% (L-C4-Q1) on P7 and P8. On P3 and P3b it is
// held to 6% (ruling L-C4-Q4): the boards place the other cards by hand,
// 2-3 px off A3's layout, so it measures 5.64% and 4.44%.
//
// This file does not call holdFontFetches(): flutter_test_config.dart
// preloads the bundled fonts.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_layout.dart';
import 'package:open_memex_app/src/mind_map/mind_map_paint.dart';
import 'package:open_memex_app/src/mobile/mind_map/mobile_map_view.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../mind_map/mind_map_layout_fixtures.dart';
import '../../support/mobile_map_pump.dart';
import '../../support/wi373_map_edit.dart';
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

/// The percentage of the pixels of [_screen] outside [overlay] that differ
/// from board [board] by more than 24/255 in a channel: the map under the
/// scrim, which ruling L-C4-Q1 holds to 3%.
Future<double> _mismatchOutside(
  WidgetTester tester,
  MobileMapRig rig,
  String board,
  Rect overlay,
) async {
  final mine = await rig.pixels(_screen);
  final theirs = await _boardPixels(tester, board, _screen);
  expect(mine.length, theirs.length, reason: '$board region sizes');
  final width = _screen.width.round();
  var differing = 0;
  var counted = 0;
  for (var i = 0; i < mine.length; i += 4) {
    final at = Offset(
      (i ~/ 4) % width + _screen.left + 0.5,
      (i ~/ 4) ~/ width + _screen.top + 0.5,
    );
    if (overlay.contains(at)) continue;
    counted++;
    for (var k = 0; k < 3; k++) {
      if ((mine[i + k] - theirs[i + k]).abs() > 24) {
        differing++;
        break;
      }
    }
  }
  final percent = 100 * differing / counted;
  // ignore: avoid_print
  print(
    'WI374 mismatch outside $overlay of $board: ${percent.toStringAsFixed(2)}%',
  );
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

/// L-C4-Q1's overlay bound (percent): the overlays' real-font labels are not
/// measured, so their region may differ from the board by up to 6%.
const _overlayBound = 6.0;

/// L-C4-Q1's bound for the map under the scrim (percent).
const _mapBound = 3.0;

/// Ruling L-C4-Q4's bound for the map under the P3 and P3b scrims (percent):
/// the boards place the other cards by hand, 2-3 px off A3's layout, so the
/// map there measures 5.64% (P3) and 4.44% (P3b).
const _scrimMapBound = 6.0;

/// L-C4-Q1's geometry guard: every box and label edge is within 2 px of the
/// board.
const _guard = 2.0;

/// Fails unless each widget with a Key of [boxes] is within [_guard] of its
/// board rect (sketch-spec of the board).
void _expectBoxes(
  WidgetTester tester,
  MobileMapRig rig,
  Map<String, Rect> boxes,
) {
  boxes.forEach((key, board) {
    final at = rig.byKey(key);
    expect(at, findsOneWidget, reason: '$key is shown');
    final r = tester.getRect(at);
    expect(r.left, closeTo(board.left, _guard), reason: '$key left');
    expect(r.top, closeTo(board.top, _guard), reason: '$key top');
    expect(r.right, closeTo(board.right, _guard), reason: '$key right');
    expect(r.bottom, closeTo(board.bottom, _guard), reason: '$key bottom');
  });
}

/// Fails unless the first text under [key] starts [left] from the screen's
/// left edge (within [_guard]) in [color].
void _expectLabel(
  WidgetTester tester,
  MobileMapRig rig,
  String key, {
  required double left,
  required Color color,
}) {
  final label = find
      .descendant(of: rig.byKey(key), matching: find.byType(Text))
      .first;
  expect(tester.getRect(label).left, closeTo(left, _guard), reason: key);
  expect(
    tester.widget<Text>(label).style?.color,
    color,
    reason: '$key label colour',
  );
}

/// Fails unless the last text under [key] (the row's detail) is `fg2`.
void _expectDetail(WidgetTester tester, MobileMapRig rig, String key) {
  final detail = find
      .descendant(of: rig.byKey(key), matching: find.byType(Text))
      .last;
  expect(
    tester.widget<Text>(detail).style?.color,
    OmColors.fg2,
    reason: '$key detail colour',
  );
}

/// Board rects of a column of [keys] at [x1]..[x2], [height] high, from
/// [tops].
Map<String, Rect> _rows(
  List<String> keys,
  List<double> tops,
  double x1,
  double x2,
  double height,
) => {
  for (var i = 0; i < keys.length; i++)
    keys[i]: Rect.fromLTRB(x1, tops[i], x2, tops[i] + height),
};

/// The app on the Maps tab with the map note opened (the boards come from
/// there: the nav bar's back reads `Maps`) in the real fonts. The cards take
/// the boards' text widths (the design was drawn in a font a test machine
/// does not have) and the real measurer's heights, as #372's goldens do
/// (L-C2-Q2), so the map under the scrim is laid out as on the boards.
Future<MobileMapRig> _pump(WidgetTester tester) async {
  final widths = boardTextWidths();
  final rig = await pumpMobileMap(
    tester,
    realFonts: true,
    animation: wi374Animation,
    open: false,
    overrides: [
      mobileMapMeasurerOverrideProvider.overrideWithValue((scaler) {
        final real = mindMapTextMeasurer(
          MindMapMetrics.phone,
          textScaler: scaler,
        );
        return MindMapMeasurer((text, role) {
          final size = real.measure(text, role);
          return Size(widths[text] ?? size.width, size.height);
        });
      }),
    ],
  );
  await rig.showTab(MobileTab.maps);
  unawaited(rig.selection.openFromList(mobileMapId));
  await rig.settle();
  expect(rig.view, findsOneWidget);
  return rig;
}

/// Pans the map at [zoom] so card [path] has its top left at [topLeft], as
/// the board draws it.
Future<void> _place(
  MobileMapRig rig,
  String path,
  Offset topLeft, {
  double zoom = 1,
}) async {
  final api = rig.viewportApi();
  api.set(MindMapViewport(offset: rig.viewport()!.offset, zoom: zoom));
  await rig.settle();
  final shift = topLeft - rig.rectOf(path).topLeft;
  api.set(MindMapViewport(offset: rig.viewport()!.offset + shift, zoom: zoom));
  await rig.settle();
  expect(rig.rectOf(path).left, closeTo(topLeft.dx, 0.5), reason: 'board x');
  expect(rig.rectOf(path).top, closeTo(topLeft.dy, 0.5), reason: 'board y');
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
    'the P3 node menu matches its golden and board P3 within 6 percent',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final rig = await _pump(tester);
      await _foldSee(rig);
      await rig.selectNode('2.0');
      await _place(rig, '2.0', const Offset(168, 189));
      await wi374OpenNodeMenu(rig, '2.0');
      expect(tester.getRect(rig.byKey(wi374NodeMenu)).top, closeTo(390, 1));
      _expectBoxes(tester, rig, {
        wi374NodeMenu: const Rect.fromLTRB(0, 390, 390, 844),
        ..._rows(
          wi374NodeRows,
          [453, 501, 549, 597, 655, 703, 761],
          13,
          377,
          48,
        ),
      });
      for (final key in wi374NodeRows) {
        _expectLabel(
          tester,
          rig,
          key,
          left: 57,
          color: key == 'mobile-map-node-delete'
              ? OmColors.danger
              : wi374Enabled(tester, key)
              ? OmColors.fg0
              : OmColors.fg3,
        );
      }
      _expectDetail(tester, rig, 'mobile-map-node-delete');

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/mobile_map_menus_p3.png'),
      );
      await _mismatch(tester, rig, 'P3-node-menu', _screen);
      final map = await _mismatchOutside(tester, rig, 'P3-node-menu', _p3Sheet);
      expect(
        map,
        lessThanOrEqualTo(_scrimMapBound),
        reason: 'L-C4-Q4 map under the scrim',
      );
      final sheet = await _mismatch(tester, rig, 'P3-node-menu', _p3Sheet);
      expect(sheet, lessThanOrEqualTo(_overlayBound), reason: 'L-C4-Q1');
      semantics.dispose();
    },
    variant: _ios,
  );

  testWidgets(
    'the P3b Move sheet matches its golden and board P3b within 6 percent',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final rig = await _pump(tester);
      await rig.selectNode('2.1');
      await _place(rig, '2.1', const Offset(168, 255));
      await wi374OpenMove(rig, '2.1');
      _expectBoxes(
        tester,
        rig,
        _rows(wi374MoveRows, [569, 617, 665, 713, 761], 13, 377, 48),
      );
      for (final key in wi374MoveRows) {
        _expectLabel(
          tester,
          rig,
          key,
          left: 57,
          color: wi374Enabled(tester, key) ? OmColors.fg0 : OmColors.fg3,
        );
        _expectDetail(tester, rig, key);
      }

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/mobile_map_menus_p3b.png'),
      );
      const board = 'P3b-move-no-drag-voiceover-path';
      await _mismatch(tester, rig, board, _screen);
      final map = await _mismatchOutside(tester, rig, board, _p3bSheet);
      expect(
        map,
        lessThanOrEqualTo(_scrimMapBound),
        reason: 'L-C4-Q4 map under the scrim',
      );
      final sheet = await _mismatch(tester, rig, board, _p3bSheet);
      expect(sheet, lessThanOrEqualTo(_overlayBound), reason: 'L-C4-Q1');
      semantics.dispose();
    },
    variant: _ios,
  );

  testWidgets(
    'the P7 delete snackbar matches its golden and board P7 within 6 percent',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final rig = await _pump(tester);
      await wi374OpenNodeMenu(rig, '2');
      await rig.tapKey('mobile-map-node-delete');
      await _place(rig, 'c', const Offset(96.73, 309.7), zoom: 0.7);
      final bar = tester.getRect(rig.byKey(wi374Snackbar));
      expect(bar.left, closeTo(_p7Snackbar.left, 0.5));
      expect(bar.top, closeTo(_p7Snackbar.top, 1));
      expect(bar.width, closeTo(_p7Snackbar.width, 0.5));
      expect(bar.height, closeTo(_p7Snackbar.height, 0.5));
      _expectBoxes(tester, rig, {
        wi374SnackbarUndo: const Rect.fromLTRB(302, 692, 378, 740),
      });

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/mobile_map_menus_p7.png'),
      );
      const board = 'P7-undo-snackbar-after-delete';
      await _mismatch(tester, rig, board, _screen);
      final map = await _mismatchOutside(tester, rig, board, _p7Snackbar);
      expect(
        map,
        lessThanOrEqualTo(_mapBound),
        reason: 'L-C4-Q1 map under the scrim',
      );
      final snack = await _mismatch(tester, rig, board, _p7Snackbar);
      expect(snack, lessThanOrEqualTo(_overlayBound), reason: 'L-C4-Q1');
      semantics.dispose();
    },
    variant: _ios,
  );

  testWidgets(
    'the P8 map menu matches its golden and board P8 within 6 percent',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final rig = await _pump(tester);
      await _foldSee(rig);
      await rig.selectNode('2.0');
      await _place(rig, '2.0', const Offset(168, 321));
      rig.map().clearSelection();
      await rig.settle();
      await wi374OpenMapMenu(rig);
      _expectBoxes(tester, rig, {
        wi374MapMenu: const Rect.fromLTRB(120, 102, 380, 542),
        ..._rows(
          wi374MapRows,
          [103, 149, 203, 249, 295, 341, 395, 441, 495],
          121,
          379,
          46,
        ),
      });
      for (final key in wi374MapRows) {
        _expectLabel(
          tester,
          rig,
          key,
          left: 165,
          color: key == 'mobile-map-menu-delete'
              ? OmColors.danger
              : wi374Enabled(tester, key)
              ? OmColors.fg0
              : OmColors.fg3,
        );
      }

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/mobile_map_menus_p8.png'),
      );
      const board = 'P8-map-menu-undo-export';
      await _mismatch(tester, rig, board, _screen);
      final map = await _mismatchOutside(tester, rig, board, _p8Cards);
      expect(
        map,
        lessThanOrEqualTo(_mapBound),
        reason: 'L-C4-Q1 map under the scrim',
      );
      final cards = await _mismatch(tester, rig, board, _p8Cards);
      expect(cards, lessThanOrEqualTo(_overlayBound), reason: 'L-C4-Q1');
      semantics.dispose();
    },
    variant: _ios,
  );
}
