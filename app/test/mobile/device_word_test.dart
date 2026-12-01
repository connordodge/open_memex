// WI #249 (A0, ruling C3): `deviceWordProvider` names the device ("iPhone"
// or "iPad") by its display's shortest side in logical points, never by the
// window, so an iPad in Split View still reads "iPad". Tests can override
// it. The display is flutter_test's `tester.view.display`.
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/device_word.dart';

import '../support/font_fetch_hold.dart';

/// The device word for a display of [physical] pixels at [dpr], with the
/// app window [window] (physical pixels, same ratio; the display size when
/// null).
String _wi249WordFor(
  WidgetTester tester, {
  required Size physical,
  required double dpr,
  Size? window,
}) {
  tester.view.display.devicePixelRatio = dpr;
  tester.view.display.size = physical;
  tester.view.devicePixelRatio = dpr;
  tester.view.physicalSize = window ?? physical;
  final container = ProviderContainer();
  addTearDown(container.dispose);
  return container.read(deviceWordProvider);
}

void main() {
  holdFontFetches();

  testWidgets(
    'deviceWordProvider reads iPhone for a display shorter than 600 points and iPad otherwise',
    (tester) async {
      addTearDown(tester.view.reset);
      addTearDown(tester.view.display.reset);

      final cases = <(String, Size, double, String)>[
        ('iPhone 15 portrait', const Size(1179, 2556), 3, 'iPhone'),
        ('iPhone 15 landscape', const Size(2556, 1179), 3, 'iPhone'),
        ('iPhone SE', const Size(750, 1334), 2, 'iPhone'),
        ('iPad Air portrait', const Size(1640, 2360), 2, 'iPad'),
        ('iPad Air landscape', const Size(2360, 1640), 2, 'iPad'),
        ('iPad mini', const Size(1488, 2266), 2, 'iPad'),
        ('599 points', const Size(1198, 1800), 2, 'iPhone'),
        ('600 points', const Size(1200, 1800), 2, 'iPad'),
      ];
      for (final (name, physical, dpr, word) in cases) {
        expect(
          _wi249WordFor(tester, physical: physical, dpr: dpr),
          word,
          reason: name,
        );
      }
    },
  );

  testWidgets(
    'deviceWordProvider follows the display not the window so a 590 by 820 Split View window on an iPad reads iPad',
    (tester) async {
      addTearDown(tester.view.reset);
      addTearDown(tester.view.display.reset);

      expect(
        _wi249WordFor(
          tester,
          physical: const Size(2360, 1640),
          dpr: 2,
          window: const Size(1180, 1640),
        ),
        'iPad',
        reason: 'a 590x820 pt window on a 1180x820 pt iPad display',
      );
      expect(
        _wi249WordFor(
          tester,
          physical: const Size(1180, 820),
          dpr: 1,
          window: const Size(590, 820),
        ),
        'iPad',
      );
      expect(
        _wi249WordFor(
          tester,
          physical: const Size(1179, 2556),
          dpr: 3,
          window: const Size(2400, 2556),
        ),
        'iPhone',
        reason: 'a wide window never makes an iPhone an iPad',
      );
    },
  );

  testWidgets('deviceWordProvider can be overridden by a test', (tester) async {
    addTearDown(tester.view.reset);
    addTearDown(tester.view.display.reset);
    tester.view.display.devicePixelRatio = 3;
    tester.view.display.size = const Size(1179, 2556);

    final container = ProviderContainer(
      overrides: [deviceWordProvider.overrideWithValue('iPad')],
    );
    addTearDown(container.dispose);
    expect(container.read(deviceWordProvider), 'iPad');

    final plain = ProviderContainer();
    addTearDown(plain.dispose);
    expect(plain.read(deviceWordProvider), 'iPhone');
  });
}
