// WI #372 AC24 (Spec #349; design pack design/348-mind-maps/packs/372.md):
// goldens of the phone map at the iPhone size (390×844, the board's safe
// area: 54 top, 34 bottom) in the fonts and Lucide icons the app ships:
//
// - P2: Pastéis de nata selected, the one-row sheet up, the tab bar hidden.
//   Drawn at 100% with the card's slot where the board draws it (168, 321;
//   the selected card lifts 2 px to y319). The board's font is not on a test
//   machine, so the golden and the 3% board check lay the cards out with the
//   board's text widths through mobileMapMeasurerOverrideProvider (ruling
//   L-C2-Q2, A3 AC23's precedent); a second test with the real Inter Tight
//   bounds the same gap at 6%.
// - P8's base state: nothing selected, the tab bar shown (the board's menu
//   overlay is #374's, so P8 is compared for the report only).
//
// Each pins the app's rendering with `matchesGoldenFile` (the implementer
// writes the goldens with `flutter test --update-goldens
// test/mobile/mind_map/mobile_map_golden_test.dart`; the comparator allows
// 0.5% for antialiasing across machines) and prints a `WI372 mismatch` line
// for the PR body: the percentage of pixels whose channels differ from the
// board PNG by more than 24/255 (pack 357's rule). P2's map region (y98 to
// the sheet's top at y749) must stay within pack 357's 3%.
//
// This file does not call holdFontFetches(): flutter_test_config.dart
// preloads the bundled fonts.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/shell/mobile_tab_bar.dart';
import 'package:open_memex_app/src/mind_map/mind_map_layout.dart';
import 'package:open_memex_app/src/mind_map/mind_map_paint.dart';
import 'package:open_memex_app/src/mobile/mind_map/mobile_map_view.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart';

import '../../mind_map/mind_map_layout_fixtures.dart';
import '../../support/mobile_map_pump.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _packDir = '../design/348-mind-maps/packs/372';

class _Wi372TolerantComparator extends LocalFileComparator {
  _Wi372TolerantComparator(super.testFile, this.tolerance);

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
  print('WI372 mismatch $board $region: ${percent.toStringAsFixed(2)}%');
  return percent;
}

/// P2's map region: under the nav bar (y98) down to the sheet's top (y749).
const _p2Map = Rect.fromLTWH(0, 98, 390, 651);

/// The whole screen under the status bar.
const _screen = Rect.fromLTWH(0, 54, 390, 790);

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
    goldenFileComparator = _Wi372TolerantComparator(
      Uri.parse('${local.basedir}mobile_map_golden_test.dart'),
      0.005,
    );
  });
  tearDownAll(() => goldenFileComparator = previous!);

  /// Opens the map, selects Pastéis de nata and puts its slot where board P2
  /// draws it, at 100%. With [boardWidths] the cards take the board's text
  /// widths (the design was drawn in a font a test machine does not have)
  /// and the real measurer's heights, as A3 AC23 does; otherwise the whole
  /// pipeline is real.
  Future<MobileMapRig> openP2(
    WidgetTester tester, {
    required bool boardWidths,
  }) async {
    final widths = boardTextWidths();
    final rig = await pumpMobileMap(
      tester,
      realFonts: true,
      overrides: [
        if (boardWidths)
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
    expect(rig.view, findsOneWidget);
    await rig.selectNode('2.0');
    expect(rig.ms().selection, [2, 0]);
    expect(rig.sheet.hitTestable(), findsOneWidget);
    expect(find.byType(MobileTabBar).hitTestable(), findsNothing);

    final now = rig.viewport()!;
    expect(now.zoom, 1.0);
    final shift = const Offset(168, 321) - rig.rectOf('2.0').topLeft;
    rig.viewportApi().set(MindMapViewport(offset: now.offset + shift, zoom: 1));
    await rig.settle();
    expect(rig.rectOf('2.0').left, closeTo(168, 0.5));
    expect(tester.getRect(rig.sheet).top, closeTo(749, 1), reason: 'y749');
    return rig;
  }

  testWidgets(
    'the P2 selected node state matches its golden and board P2 within tolerance',
    (tester) async {
      final rig = await openP2(tester, boardWidths: true);
      expect(rig.rectOf('2.0').width, closeTo(135.3, 3), reason: 'pack P2');

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/mobile_map_p2.png'),
      );
      await _mismatch(tester, rig, 'P2-selected-node-one-row-sheet', _screen);
      final map = await _mismatch(
        tester,
        rig,
        'P2-selected-node-one-row-sheet',
        _p2Map,
      );
      expect(map, lessThanOrEqualTo(3.0), reason: 'pack 357 tolerance');
    },
    variant: _ios,
  );

  testWidgets(
    'the P2 state with the real fonts stays within 6 percent of board P2',
    (tester) async {
      final rig = await openP2(tester, boardWidths: false);

      final map = await _mismatch(
        tester,
        rig,
        'P2-selected-node-one-row-sheet',
        _p2Map,
      );
      // The real Inter Tight is narrower than the board's font (A3 bounds the
      // same gap at 4% on desktop); 6% still fails a wrong layout.
      expect(map, lessThanOrEqualTo(6.0), reason: 'real-font bound (L-C2-Q2)');
    },
    variant: _ios,
  );

  testWidgets('the P8 base state matches its golden', (tester) async {
    final rig = await pumpMobileMap(tester, realFonts: true);
    expect(rig.view, findsOneWidget);
    expect(rig.ms().selection, isNull);
    expect(rig.sheet, findsNothing);
    expect(find.byType(MobileTabBar).hitTestable(), findsOneWidget);

    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/mobile_map_p8.png'),
    );
    // Reported only: the board draws #374's menu and its scrim over the map.
    await _mismatch(tester, rig, 'P8-map-menu-undo-export', _screen);
  }, variant: _ios);
}
