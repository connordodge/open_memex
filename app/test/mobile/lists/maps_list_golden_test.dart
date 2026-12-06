// WI #371 AC20 (pack 371, boards P1 and P1b; tolerance per 357.md): the
// Maps tab with board P1's four maps, and its empty state, rendered at the
// iPhone size in the fonts and Lucide icons the app ships, compared with the
// board PNGs in design/348-mind-maps/packs/371/.
//
// The app draws under the board's status area (54) and over its home
// indicator area (34): the view's padding is the iPhone's. The compared
// region skips the device chrome (status bar, rounded corners, the 3 px
// bezel and the home indicator): x 3–387, y 54–810. A pixel differs when
// any channel differs by more than 24/255; each board passes at <= 3 %
// differing pixels. Ruling L36 drops P1's `N nodes ·` meta prefix, so P1's
// four meta lines (x 50–387, row top + 30 to + 50) are left out of P1's
// count and reported separately; the implementer reports both percentages
// and the dropped node count as a deviation in the PR body. The vault chip
// reads the rig's vault (`notes`) where the boards read `home`.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mobile/mobile_app.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_maps_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const Map<int, String> _g371Weights = {
  400: 'Regular',
  500: 'Medium',
  600: 'SemiBold',
  700: 'Bold',
};

/// Loads the bundled [family] under the names google_fonts asks for.
Future<void> _g371LoadFamily(String family) async {
  for (final MapEntry(key: weight, value: word) in _g371Weights.entries) {
    final file = File('assets/google_fonts/$family-$word.ttf');
    if (!file.existsSync()) continue;
    final name = weight == 400 ? '${family}_regular' : '${family}_$weight';
    final loader = FontLoader(name)
      ..addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
    await loader.load();
  }
}

/// The compared region of a 390×844 board.
const _g371Region = Rect.fromLTRB(3, 54, 387, 810);

/// P1's rows start at y198 and are 65 high; each meta line sits at
/// row top + 36 (pack 371).
final _g371MetaBands = [
  for (var i = 0; i < 4; i++)
    Rect.fromLTRB(50, 198 + 65.0 * i + 30, 387, 198 + 65.0 * i + 50),
];

/// The share (percent) of differing pixels of [region] outside [masks],
/// and inside them, between the app as drawn now and [board].
Future<(double, double)> _g371Mismatch(
  WidgetTester tester,
  String board, {
  List<Rect> masks = const [],
}) async {
  final file = File('../design/348-mind-maps/packs/371/$board.png');
  expect(file.existsSync(), isTrue, reason: board);
  final (mine, theirs) = (await tester.runAsync(() async {
    final image = await captureImage(find.byType(MobileApp).evaluate().single);
    final a = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final width = image.width;
    image.dispose();
    expect(width, 390, reason: 'captured at the iPhone width');
    final codec = await ui.instantiateImageCodec(file.readAsBytesSync());
    final frame = await codec.getNextFrame();
    final b = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
    expect(frame.image.width, 390);
    frame.image.dispose();
    codec.dispose();
    return (a!.buffer.asUint8List(), b!.buffer.asUint8List());
  }))!;
  var outside = 0;
  var outsideDiff = 0;
  var inside = 0;
  var insideDiff = 0;
  for (var y = _g371Region.top.toInt(); y < _g371Region.bottom; y++) {
    for (var x = _g371Region.left.toInt(); x < _g371Region.right; x++) {
      final i = 4 * (y * 390 + x);
      var differs = false;
      for (var k = 0; k < 3; k++) {
        if ((mine[i + k] - theirs[i + k]).abs() > 24) {
          differs = true;
          break;
        }
      }
      final masked = masks.any(
        (m) => m.contains(Offset(x.toDouble(), y.toDouble())),
      );
      if (masked) {
        inside++;
        if (differs) insideDiff++;
      } else {
        outside++;
        if (differs) outsideDiff++;
      }
    }
  }
  return (
    100 * outsideDiff / outside,
    inside == 0 ? 0.0 : 100 * insideDiff / inside,
  );
}

void main() {
  holdFontFetches();

  setUpAll(() async {
    await _g371LoadFamily('InterTight');
    await _g371LoadFamily('JetBrainsMono');
    await _g371LoadFamily('Newsreader');
    final lucide = FontLoader('packages/lucide_icons_flutter/Lucide')
      ..addFont(
        rootBundle.load('packages/lucide_icons_flutter/assets/lucide.ttf'),
      );
    await lucide.load();
  });

  /// The iPhone's safe area: the status area and the home indicator.
  void iPhoneInsets(WidgetTester tester) {
    tester.view.padding = const FakeViewPadding(top: 54, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 54, bottom: 34);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
  }

  testWidgets('the Maps tab with four maps matches board P1 within 3 percent', (
    tester,
  ) async {
    iPhoneInsets(tester);
    await pumpMapsShell(tester, onNewMindMap: (_) {});
    expect(find.byKey(mapsRowKey(mapsLisbon)), findsOneWidget);

    final (percent, meta) = await _g371Mismatch(
      tester,
      'P1-maps-tab',
      masks: _g371MetaBands,
    );
    // ignore: avoid_print
    print(
      'WI371 mismatch P1: ${percent.toStringAsFixed(2)}% '
      '(meta lines, node count dropped: ${meta.toStringAsFixed(2)}%)',
    );
    expect(percent, lessThanOrEqualTo(3), reason: 'P1 mismatch');
  }, variant: _ios);

  testWidgets('the empty Maps tab matches board P1b within 3 percent', (
    tester,
  ) async {
    iPhoneInsets(tester);
    await pumpMapsShell(tester, maps: const [], onNewMindMap: (_) {});
    expect(find.byKey(mapsEmptyKey), findsOneWidget);

    final (percent, _) = await _g371Mismatch(tester, 'P1b-maps-tab-empty');
    // ignore: avoid_print
    print('WI371 mismatch P1b: ${percent.toStringAsFixed(2)}%');
    expect(percent, lessThanOrEqualTo(3), reason: 'P1b mismatch');
  }, variant: _ios);
}
