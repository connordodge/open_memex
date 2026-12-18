// WI #374 (C4, Spec #349 R44, R68): the phone Link… picker, opened from the
// node menu's `Link…` (and by ⌘L on an iPad's hardware keyboard for the
// selected node). A field prefilled with the node text over matching rows
// built from `wikilinkMatches` and the phone's `SuggestionPanel` /
// `SuggestionRow`. Choosing note T makes the node `[[T]]` when its text
// equals T ignoring case, else `[[T|<node text>]]` (A2's Link, one undo
// step).
//
// The map: "Where to stay" with the plain node `lisbon stays` (0.0); the
// vault also holds the notes `Lisbon stays` and `Lisbon trip`. Invented note
// text only.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/editor/link_suggestions.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_pump.dart';
import '../../support/wi374_map_menus.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _tripId = '01M7C4TRIP0000000000000374';
const _body =
    '- Where to stay\n'
    '  - lisbon stays\n'
    '  - Book by Friday\n'
    '- Eat & drink\n'
    '  - Time Out Market\n';

/// Pumps the map above with the `Lisbon trip` note stored and every title
/// loaded.
Future<MobileMapRig> _pump(
  WidgetTester tester, {
  MobileSize size = MobileSize.iPhone,
}) async {
  final rig = await pumpMobileMap(tester, body: _body, size: size, open: false);
  rig.notes.seed(
    id: _tripId,
    title: 'Lisbon trip',
    body: 'Tram, tiles and custard tarts.\n',
  );
  rig.container.read(vaultRevisionProvider.notifier).state++;
  await rig.settle();
  await rig.openMap();
  final titles = rig.read(noteTitlesAsyncProvider).value?.value ?? const [];
  expect(
    titles.map((t) => t.title),
    containsAll(['Lisbon stays', 'Lisbon trip']),
    reason: 'precondition: the titles are loaded',
  );
  return rig;
}

/// The picker's field (the one EditableText under the shown panel).
Finder get _field => find.byType(EditableText).hitTestable();

/// The picker row whose title reads [title].
Finder _row(String title) => find.ancestor(
  of: find.text(title, findRichText: true),
  matching: find.byType(SuggestionRow),
);

Future<void> _openPicker(MobileMapRig rig) async {
  await wi374OpenNodeMenu(rig, '0.0');
  await rig.tapKey('mobile-map-node-link');
  expect(rig.byKey(wi374NodeMenu), findsNothing, reason: 'menu gives way');
}

void _expectPickerFor(WidgetTester tester, String text) {
  expect(_field, findsOneWidget, reason: 'the picker field shows');
  expect(
    tester.widget<EditableText>(_field).controller.text,
    text,
    reason: 'prefilled with the node text',
  );
  expect(find.byType(SuggestionPanel), findsOneWidget);
  expect(_row('Lisbon stays'), findsOneWidget);
}

void main() {
  holdFontFetches();

  group('AC13 Link picker', () {
    testWidgets(
      'Link on lisbon stays opens the picker prefilled with the node text',
      (tester) async {
        final rig = await _pump(tester);
        await _openPicker(rig);
        _expectPickerFor(tester, 'lisbon stays');
      },
      variant: _ios,
    );

    testWidgets(
      'choosing Lisbon stays makes the node a plain link in one undo step',
      (tester) async {
        final rig = await _pump(tester);
        await _openPicker(rig);
        await tester.tap(_row('Lisbon stays'));
        await rig.settle();

        expect(find.byType(SuggestionPanel), findsNothing, reason: 'closed');
        expect(
          rig.ms().doc.central.children[0].children[0].text,
          '[[Lisbon stays]]',
        );
        await rig.fireDebounce();
        expect(
          rig.patches().single['content_md'],
          _body.replaceFirst('  - lisbon stays\n', '  - [[Lisbon stays]]\n'),
        );
        expect(rig.ms().undoLabel, 'Link “lisbon stays”');
        rig.map().undo();
        await rig.settle();
        expect(rig.ms().canUndo, isFalse, reason: 'one step');
        expect(
          rig.ms().doc.central.children[0].children[0].text,
          'lisbon stays',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'choosing Lisbon trip makes the node an aliased link keeping its text',
      (tester) async {
        final rig = await _pump(tester);
        await _openPicker(rig);
        await tester.enterText(_field, 'Lisbon tr');
        await rig.settle();
        expect(_row('Lisbon trip'), findsOneWidget);
        await tester.tap(_row('Lisbon trip'));
        await rig.settle();

        expect(
          rig.ms().doc.central.children[0].children[0].text,
          '[[Lisbon trip|lisbon stays]]',
        );
        await rig.fireDebounce();
        expect(rig.patches(), hasLength(1));
      },
      variant: _ios,
    );

    testWidgets('closing the picker without a choice changes nothing', (
      tester,
    ) async {
      final rig = await _pump(tester);
      await _openPicker(rig);
      await tester.tapAt(const Offset(20, 120));
      await rig.settle();
      await rig.fireDebounce();
      expect(rig.patches(), isEmpty);
      expect(rig.ms().canUndo, isFalse);
    }, variant: _ios);

    testWidgets(
      'on an iPad hardware keyboard Cmd L with lisbon stays selected opens the same picker',
      (tester) async {
        final rig = await _pump(tester, size: MobileSize.iPad);
        await rig.selectNode('0.0');
        expect(rig.ms().selection, [0, 0]);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await rig.settle();

        _expectPickerFor(tester, 'lisbon stays');
        await tester.tap(_row('Lisbon stays'));
        await rig.settle();
        expect(
          rig.ms().doc.central.children[0].children[0].text,
          '[[Lisbon stays]]',
        );
      },
      variant: _ios,
    );
  });
}
