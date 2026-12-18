// WI #375 (C5, Spec #349 R61, R65, R70; rulings D14, D16): guards of the
// phone drag, each pinned at the site that holds it: a second finger before
// the long-press elapses is a pinch (no drag), and closing the map while a
// drag is held brings the sheet and the tab bar back (the layer resets
// `mobileMapChromeHiddenProvider` after its teardown). Invented note text
// only.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/mobile/mobile_map_chrome.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_drag_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

void main() {
  holdFontFetches();

  group('AC15 phone drag guards', () {
    testWidgets(
      'phone a second finger before the long-press elapses starts no drag',
      (tester) async {
        final phone = await pumpWi375Phone(tester);
        final rig = phone.rig;
        await phone.placeP5();

        // Control: one finger held 500 ms starts the drag.
        final control = await phone.pickUp('2.1');
        expect(phone.ghost, findsOneWidget, reason: 'control');
        await control.gesture.cancel();
        await rig.settle();
        expect(phone.dragShown, isFalse);

        final first = await tester.startGesture(rig.rectOf('2.1').center);
        await tester.pump();
        final second = await tester.startGesture(
          rig.rectOf('0').center,
          pointer: 9007,
        );
        await tester.pump();
        rig.clock.advance(wi375LongPress);
        await tester.pump(wi375LongPress);
        await first.moveBy(const Offset(0, 6));
        await tester.pump();
        await first.moveBy(const Offset(0, 6));
        await tester.pump();
        expect(phone.dragShown, isFalse, reason: 'two fingers are a pinch');
        expect(rig.read(mobileMapChromeHiddenProvider), isFalse);
        await second.up();
        await first.up();
        await rig.settle();
        await rig.fireDebounce();
        expect(rig.patches(), isEmpty);
      },
      variant: _ios,
    );

    testWidgets(
      'phone closing the map while a drag is held brings the chrome back',
      (tester) async {
        final phone = await pumpWi375Phone(tester);
        final rig = phone.rig;
        await phone.placeP5();
        await phone.pickUp('2.1');
        expect(rig.read(mobileMapChromeHiddenProvider), isTrue);

        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        await tester.idle();
        expect(
          rig.read(mobileMapChromeHiddenProvider),
          isFalse,
          reason: 'the chrome flag does not stay set after the map is gone',
        );
      },
      variant: _ios,
    );
  });
}
