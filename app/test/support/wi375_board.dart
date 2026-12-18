// WI #375 (C5, AC20; packs 357 and 375): board comparison helpers for the
// drag goldens. A pixel differs when any channel differs from the board PNG
// by more than 24/255 (pack 357); the mismatch is the share of differing
// pixels over the compared region, masked rects left out. Masks cover only
// what the boards draw freely: the board's pointer arrow and, where the
// board's pointer is not over the target it names (the outcome follows the
// pointer), the ghost, touch point and pill at both their board place and
// the app's place. Each comparison prints a `WI375 mismatch` line for the PR.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The design pack's board PNGs for this WI, from `app/`.
const wi375PackDir = '../design/348-mind-maps/packs/375';

/// Loads the Lucide icon font the app ships (the pill glyphs).
Future<void> wi375LoadLucide() async {
  final lucide = FontLoader('packages/lucide_icons_flutter/Lucide')
    ..addFont(
      rootBundle.load('packages/lucide_icons_flutter/assets/lucide.ttf'),
    );
  await lucide.load();
}

/// A comparator that passes within [tolerance] (a fraction) of the golden,
/// for antialiasing across machines.
class Wi375TolerantComparator extends LocalFileComparator {
  Wi375TolerantComparator(super.testFile, this.tolerance);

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

/// Installs [Wi375TolerantComparator] for the golden file [testFile] (its
/// name under the test's directory) until the file's tests end.
void wi375UseTolerantGoldens(String testFile) {
  GoldenFileComparator? previous;
  setUpAll(() async {
    await wi375LoadLucide();
    previous = goldenFileComparator;
    final local = goldenFileComparator as LocalFileComparator;
    goldenFileComparator = Wi375TolerantComparator(
      Uri.parse('${local.basedir}$testFile'),
      0.005,
    );
  });
  tearDownAll(() => goldenFileComparator = previous!);
}

/// The RGBA pixels of [rect] of board PNG [board] (no extension).
Future<Uint8List> wi375BoardPixels(
  WidgetTester tester,
  String board,
  Rect rect,
) async {
  final file = File('$wi375PackDir/$board.png');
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

/// The percentage of pixels of the app's global rect [app] that differ from
/// the same-size rect [region] of board [board] by more than 24/255 in a
/// channel, leaving out [masks] (in the board region's coordinates, its
/// top-left at 0,0). Prints `WI375 mismatch <label>`.
Future<double> wi375Mismatch(
  WidgetTester tester, {
  required String label,
  required String board,
  required Rect region,
  required Rect app,
  required Future<Uint8List> Function(Rect global) pixels,
  List<Rect> masks = const [],
}) async {
  expect(app.size, region.size, reason: '$label region sizes');
  final mine = await pixels(app);
  final theirs = await wi375BoardPixels(tester, board, region);
  expect(mine.length, theirs.length, reason: '$label pixel counts');
  final width = region.width.round();
  var differing = 0;
  var counted = 0;
  for (var i = 0; i < mine.length; i += 4) {
    final px = i ~/ 4;
    final p = Offset((px % width) + 0.5, (px ~/ width) + 0.5);
    if (masks.any((m) => m.contains(p))) continue;
    counted++;
    for (var k = 0; k < 3; k++) {
      if ((mine[i + k] - theirs[i + k]).abs() > 24) {
        differing++;
        break;
      }
    }
  }
  final percent = counted == 0 ? 0.0 : 100 * differing / counted;
  // ignore: avoid_print
  print(
    'WI375 mismatch $label ($board $region, ${masks.length} masks): '
    '${percent.toStringAsFixed(2)}%',
  );
  return percent;
}
