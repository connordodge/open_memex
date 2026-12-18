// WI #373 AC24 (Spec #349; design pack design/348-mind-maps/packs/373.md):
// goldens of the phone editing states at the iPhone size (390×844, the
// board's safe area 54 top / 34 bottom, the boards' 291 pt keyboard as the
// view inset) in the fonts and Lucide icons the app ships:
//
// - P4: `Ginjinha in Rossio` added as a sibling below Time Out Market and
//   edited, its card where the board draws it (168, 349), the accessory bar
//   at y509-553. The map region (y98-509) lays the cards out with the
//   board's text widths through mobileMapMeasurerOverrideProvider (L-C2-Q2)
//   and stays within pack 357's 3%.
// - P6: the new-map screen from the Maps "+": the central card centred in
//   the canvas with the placeholder `Central idea` and the hint.
//
// The accessory bar (both boards) and P6's canvas hold only real-font text
// no map measurer lays out, so they are bounded at 6% with geometry asserts
// (rects, label lefts within 2 px; lead rule L-C2-Q2 / L-C4-Q1).
//
// Each pins the app's rendering with `matchesGoldenFile` (the implementer
// writes the goldens with `flutter test --update-goldens
// test/mobile/mind_map/mobile_map_edit_golden_test.dart`; the comparator
// allows 0.5% for antialiasing across machines) and prints a `WI373
// mismatch` line for the PR body: the percentage of pixels whose channels
// differ from the board PNG by more than 24/255 (pack 357's rule).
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

import '../../mind_map/mind_map_layout_fixtures.dart';
import '../../support/mobile_map_pump.dart';
import '../../support/wi373_map_edit.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _packDir = '../design/348-mind-maps/packs/373';

class _Wi373TolerantComparator extends LocalFileComparator {
  _Wi373TolerantComparator(super.testFile, this.tolerance);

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
  print('WI373 mismatch $board $region: ${percent.toStringAsFixed(2)}%');
  return percent;
}

/// The map canvas above the accessory bar (y98-509).
const _canvas = Rect.fromLTWH(0, 98, 390, 411);

/// The accessory bar (y509-553).
const _bar = Rect.fromLTWH(0, 509, 390, 44);

/// Fails unless [finder]'s rect is within 2 px of [left], [top], [width],
/// [height] (any null: not checked).
void _expectRect(
  WidgetTester tester,
  Finder finder,
  String what, {
  double? left,
  double? top,
  double? width,
  double? height,
  double? centreX,
  double tolerance = 2,
  double? topTolerance,
}) {
  expect(finder, findsOneWidget, reason: what);
  final r = tester.getRect(finder);
  if (left != null) expect(r.left, closeTo(left, tolerance), reason: what);
  if (top != null) {
    expect(r.top, closeTo(top, topTolerance ?? tolerance), reason: what);
  }
  if (width != null) expect(r.width, closeTo(width, tolerance), reason: what);
  if (height != null) {
    expect(r.height, closeTo(height, tolerance), reason: what);
  }
  if (centreX != null) {
    expect(r.center.dx, closeTo(centreX, tolerance), reason: what);
  }
}

/// The accessory bar's geometry on boards P4 and P6 (pack 373).
void _expectBarGeometry(WidgetTester tester, MobileMapRig rig) {
  _expectRect(
    tester,
    rig.barKey('child'),
    'Child key',
    left: 8,
    top: 513.5,
    width: 79.64,
    height: 36,
  );
  _expectRect(
    tester,
    rig.barKey('sibling'),
    'Sibling key',
    left: 93.6,
    top: 513.5,
    width: 89.92,
    height: 36,
  );
  _expectRect(
    tester,
    rig.barKey('link'),
    'link key',
    centreX: 222.6,
    top: 509,
    width: 44,
    height: 44,
  );
  _expectRect(
    tester,
    rig.barKey('task'),
    'task key',
    centreX: 272.6,
    top: 509,
    width: 44,
    height: 44,
  );
  _expectRect(
    tester,
    rig.barKey('done'),
    'Done target',
    left: 326,
    top: 509,
    width: 64,
    height: 44,
  );
  _expectRect(
    tester,
    find.descendant(of: rig.barKey('child'), matching: find.text('Child')),
    'Child label',
    left: 42,
  );
  _expectRect(
    tester,
    find.descendant(of: rig.barKey('sibling'), matching: find.text('Sibling')),
    'Sibling label',
    left: 93.6 + 34,
  );
  _expectRect(
    tester,
    find.descendant(of: rig.barKey('done'), matching: find.text('Done')),
    'Done label',
    left: 335.9,
  );
  final childLabel = tester.getRect(
    find.descendant(of: rig.barKey('child'), matching: find.text('Child')),
  );
  expect(childLabel.center.dy, closeTo(531.5, 2), reason: 'label baseline');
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
    goldenFileComparator = _Wi373TolerantComparator(
      Uri.parse('${local.basedir}mobile_map_edit_golden_test.dart'),
      0.005,
    );
  });
  tearDownAll(() => goldenFileComparator = previous!);

  setUp(() => EditableText.debugDeterministicCursor = true);
  tearDown(() => EditableText.debugDeterministicCursor = false);

  /// The app with the map pump's notes and the real fonts, nothing opened,
  /// on the Maps tab. With [boardWidths] the cards take the board's text
  /// widths (A3 AC23's precedent, L-C2-Q2).
  Future<MobileMapRig> pumpOnMaps(
    WidgetTester tester, {
    required bool boardWidths,
  }) async {
    final widths = boardTextWidths();
    final rig = await pumpMobileMap(
      tester,
      realFonts: true,
      open: false,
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
    await rig.showTab(MobileTab.maps);
    return rig;
  }

  testWidgets(
    'the P4 editing state with the accessory bar matches its golden and board P4 within tolerance',
    (tester) async {
      final rig = await pumpOnMaps(tester, boardWidths: true);
      unawaited(rig.selection.openFromList(mobileMapId));
      await rig.settle();
      expect(rig.view, findsOneWidget);
      await rig.selectNode('2.1');
      await rig.tapKey('mobile-map-sheet-sibling');
      expect(rig.editingKey, '2.2');
      rig.keyboardInset();
      await rig.settle();
      await rig.type('Ginjinha in Rossio');

      final now = rig.viewport()!;
      expect(now.zoom, 1.0);
      final shift = const Offset(168, 349) - rig.rectOf('2.2').topLeft;
      rig.viewportApi().set(
        MindMapViewport(offset: now.offset + shift, zoom: 1),
      );
      await rig.settle();
      expect(rig.rectOf('2.2').left, closeTo(168, 0.5));
      expect(rig.rectOf('2.2').top, closeTo(349, 0.5));
      expect(rig.rectOf('2.2').width, closeTo(157.59, 3), reason: 'pack P4');
      expect(rig.rectOf('2.2').height, closeTo(34, 1));
      final field = tester.getRect(rig.editField);
      expect(field.left, closeTo(168, 1), reason: 'the field over the card');
      expect(field.top, closeTo(349, 1), reason: 'the field over the card');
      expect(field.width, closeTo(rig.rectOf('2.2').width, 1));
      expect(rig.sheet.hitTestable(), findsNothing, reason: 'the bar shows');
      _expectBarGeometry(tester, rig);

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/mobile_map_p4.png'),
      );
      final map = await _mismatch(
        tester,
        rig,
        'P4-editing-keyboard-up',
        _canvas,
      );
      expect(map, lessThanOrEqualTo(3.0), reason: 'pack 357 tolerance');
      final bar = await _mismatch(tester, rig, 'P4-editing-keyboard-up', _bar);
      expect(bar, lessThanOrEqualTo(6.0), reason: 'real-font bar (L-C4-Q1)');
    },
    variant: _ios,
  );

  testWidgets(
    'the P6 new map state matches its golden and board P6 within tolerance',
    (tester) async {
      final rig = await pumpOnMaps(tester, boardWidths: false);
      await rig.tapKey('mobile-maps-new');
      rig.keyboardInset();
      await rig.settle();
      expect(rig.newHint, findsOneWidget);

      // The central card centred in the canvas (pack P6), the hint under it.
      _expectRect(
        tester,
        rig.editField,
        'central card',
        left: 104.6,
        top: 273,
        width: 180.8,
        height: 54,
        tolerance: 3,
        // The board draws the card 3.5 px above the canvas centre (L-C3-Q1).
        topTolerance: 4,
      );
      final hint = tester.getRect(rig.newHint);
      expect(hint.center.dx, closeTo(195, 2), reason: 'hint centred');
      expect(hint.top, closeTo(440, 4), reason: 'hint at y440 (L-C3-Q1)');
      _expectBarGeometry(tester, rig);

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/mobile_map_p6.png'),
      );
      final canvas = await _mismatch(tester, rig, 'P6-new-mind-map', _canvas);
      expect(canvas, lessThanOrEqualTo(6.0), reason: 'real-font canvas');
      final bar = await _mismatch(tester, rig, 'P6-new-mind-map', _bar);
      expect(bar, lessThanOrEqualTo(6.0), reason: 'real-font bar (L-C4-Q1)');
    },
    variant: _ios,
  );
}
