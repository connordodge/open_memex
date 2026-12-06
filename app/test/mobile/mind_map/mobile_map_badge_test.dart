// WI #372 (C2, Spec #349 R10; pack 372 "Text badge"): the Text badge (Key
// `mobile-map-text-badge`) in a map note's nav bar. It shows in Map view
// while the map's body has text outside its lists, is a 44 pt target that
// reads as one leaf button, switches to Text view on a tap, and is gone in
// Text view.
//
// This file does not call holdFontFetches(): the badge's 58 pt chip is
// sized for the bundled mono font, and the held fallback font is far wider.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/mobile_map_pump.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _badge = Key('mobile-map-text-badge');
const _modeText = Key('mobile-map-mode-text');

/// A map body with a paragraph above its list.
const _offList = 'Notes from the trip\n\n- Plans\n  - Book soon\n';

void main() {
  group('AC2 the Text badge (pack 372, R10)', () {
    testWidgets('a map whose body is all list has no Text badge', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester, realFonts: true);
      expect(rig.view.hitTestable(), findsOneWidget);
      expect(find.byKey(_badge), findsNothing);
    }, variant: _ios);

    testWidgets(
      'a map with text outside its lists shows the Text badge in Map view and a tap switches to Text view where it is gone',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(
          tester,
          body: _offList,
          realFonts: true,
        );
        expect(rig.view.hitTestable(), findsOneWidget);
        expect(find.byKey(_badge).hitTestable(), findsOneWidget);
        final node = tester.getSemantics(find.byKey(_badge));
        expect(
          node,
          matchesSemantics(
            label: 'Note has text outside the list. Show in Text view',
            isButton: true,
            hasTapAction: true,
          ),
        );
        expect(node.childrenCount, 0, reason: 'one leaf node');
        final target = tester.getSize(find.byKey(_badge));
        expect(target.width, 64);
        expect(target.height, 44, reason: 'a 44 pt target');
        final chip = tester.getSize(
          find
              .descendant(
                of: find.byKey(_badge),
                matching: find.byType(DecoratedBox),
              )
              .first,
        );
        expect(chip.height, closeTo(22, 0.01), reason: 'pack 372: 22 tall');
        expect(chip.width, closeTo(58.41, 1), reason: 'pack 372: 58.41 wide');
        final loads = rig.editor.loads.length;

        await tester.tap(find.byKey(_badge));
        await rig.settle();

        expect(rig.view.hitTestable(), findsNothing, reason: 'Text view');
        expect(find.byKey(_badge), findsNothing, reason: 'gone in Text view');
        expect(
          semanticsSelected(tester, find.byKey(_modeText)),
          isTrue,
          reason: 'the toggle shows Text',
        );
        expect(rig.editor.loads.length, loads, reason: '0 loadNote (D10)');

        await rig.tapKey('mobile-map-mode-map');
        expect(rig.view.hitTestable(), findsOneWidget);
        expect(find.byKey(_badge).hitTestable(), findsOneWidget);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets('the Text badge appears and goes with the map text', (
      tester,
    ) async {
      final rig = await pumpMobileMap(
        tester,
        body: '- Plans\n  - Book soon\n',
        realFonts: true,
      );
      expect(find.byKey(_badge), findsNothing);

      // Another device adds a paragraph outside the list: the live map
      // shows the badge, and takes it away again.
      rig.notes.foreignWrite(
        mobileMapId,
        body: '- Plans\n  - Book soon\n\nA closing remark\n',
      );
      await rig.poll();
      expect(find.byKey(_badge).hitTestable(), findsOneWidget);

      rig.notes.foreignWrite(mobileMapId, body: '- Plans\n  - Book soon\n');
      await rig.poll();
      expect(find.byKey(_badge), findsNothing);
    }, variant: _ios);

    testWidgets('on iPad the Text badge sits in the top bar of a map note', (
      tester,
    ) async {
      final rig = await pumpMobileMap(
        tester,
        size: MobileSize.iPad,
        body: _offList,
        realFonts: true,
      );
      expect(rig.view.hitTestable(), findsOneWidget);
      final topBar = find.byKey(const Key('mobile-top-bar'));
      expect(
        find.descendant(of: topBar, matching: find.byKey(_badge)),
        findsOneWidget,
      );

      await tester.tap(find.byKey(_badge));
      await rig.settle();

      expect(rig.view.hitTestable(), findsNothing, reason: 'Text view');
      expect(find.byKey(_badge), findsNothing);
    }, variant: _ios);
  });
}
