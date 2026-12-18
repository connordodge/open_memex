// WI #360 (A6, Spec #349 R32; boards D1, D2; pack 360 "Key-hint strip"): the
// key-hint strip (Key `mind-map-key-hints`) bottom-left of the map area, 20
// from its left and 17 above the status bar: key caps and labels `Tab`
// child, `Return` sibling, `⌘Return` edit, `⌫` delete, `⌥.` fold, `⌘/`
// hide. It hides for good once Tab and Return have each added a node 3
// times in mind maps (counted from the key map and the edit field); ⌘/
// toggles it. The two counts and the hidden flag persist in AppSettings.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mind_map_keyboard_rig.dart';
import '../../support/mind_map_pump.dart';
import '../../support/token_store_fakes.dart';

const _enter = LogicalKeyboardKey.enter;
const _tab = LogicalKeyboardKey.tab;
const _hints = 'Tabchild Returnsibling ⌘Returnedit ⌫delete ⌥.fold ⌘/hide';

/// The strip's text in paint order, whitespace and separator dots removed.
String _stripText(MindMapHarness h) =>
    h.textUnder(h.keyHints).replaceAll('·', '');

AppSettings _settings(MindMapHarness h) => h.read(settingsProvider);

void main() {
  holdFontFetches();

  group('AC21 the key-hint strip (R32)', () {
    testWidgets(
      'the key hint strip shows the six hints at the bottom left of the map',
      (tester) async {
        final h = await pumpMindMap(tester);

        expect(h.keyHints, findsOneWidget);
        expect(_stripText(h), _hints.replaceAll(' ', ''));
        final strip = tester.getRect(h.keyHints);
        final status = tester.getRect(h.statusBar);
        expect(strip.left, closeTo(h.canvasRect.left + 20, 1));
        expect(strip.bottom, closeTo(status.top - 17, 1));
      },
    );

    testWidgets(
      'after three node adding Tabs and three node adding Returns the strip is gone and stays gone after a relaunch',
      (tester) async {
        final h = await pumpMindMap(tester);
        expect(h.keyHints, findsOneWidget);

        // Return on the central node adds nothing, so it does not count.
        await h.select('c');
        for (var i = 0; i < 3; i++) {
          await h.press(_enter);
        }
        expect(_settings(h).mindMapHintReturns, 0);

        // Tab from the key map, then twice from the edit field.
        await h.select('0.1');
        await h.press(_tab);
        await h.type('Beach');
        await h.press(_tab);
        await h.type('Food');
        await h.press(_tab);
        await h.type('Tram');
        expect(_settings(h).mindMapHintTabs, 3);
        // Return in the field ends the edit and adds nothing: not counted.
        await h.press(_enter);
        expect(_settings(h).mindMapHintReturns, 0);
        expect(h.keyHints, findsOneWidget, reason: 'no Return counted yet');

        await h.press(_enter);
        await h.type('Ferry');
        await h.press(_enter);
        await h.press(_enter);
        await h.type('Castle');
        await h.press(_enter);
        expect(_settings(h).mindMapHintReturns, 2);
        expect(
          h.keyHints,
          findsOneWidget,
          reason: '3 Tabs but only 2 Returns: still shown',
        );

        await h.press(_enter);
        expect(_settings(h).mindMapHintReturns, 3);
        expect(h.keyHints, findsNothing, reason: 'gone for good');
        expect(_settings(h).mindMapKeyHintsHidden, isTrue);

        final relaunched = await relaunchSettings();
        expect(relaunched.state.mindMapKeyHintsHidden, isTrue);
        expect(relaunched.state.mindMapHintTabs, 3);
        expect(relaunched.state.mindMapHintReturns, 3);
      },
    );

    testWidgets('three Tabs alone leave the strip shown', (tester) async {
      final h = await pumpMindMap(tester);
      await h.select('2.1');
      for (var i = 0; i < 3; i++) {
        await h.press(_tab);
        await h.type('Stop $i');
      }
      await h.press(_enter);
      expect(_settings(h).mindMapHintTabs, 3);
      expect(h.keyHints, findsOneWidget);
      expect(_settings(h).mindMapKeyHintsHidden, isFalse);
    });

    testWidgets('Command slash hides and shows the strip', (tester) async {
      final h = await pumpMindMap(tester);
      expect(h.keyHints, findsOneWidget);
      await h.select('3.0');

      await h.press(LogicalKeyboardKey.slash, wi360Meta);
      expect(h.keyHints, findsNothing);
      expect(h.selectedKey, '3.0');

      await h.press(LogicalKeyboardKey.slash, wi360Meta);
      expect(h.keyHints, findsOneWidget);
      expect(h.body, lisbonBody(ginjinha: false));
    });

    testWidgets('the strip stays hidden while the stored flag is set', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      expect(h.keyHints, findsOneWidget);

      await h.read(settingsProvider.notifier).setMindMapKeyHintsHidden(true);
      await h.settle();

      expect(h.keyHints, findsNothing);
    });

    test('the mind map hint counts and hidden flag start unset and persist across a relaunch', () async {
      SharedPreferences.setMockInitialValues({});
      final settings = await loadSettingsKeepingPickedBinary();
      expect(settings.state.mindMapHintTabs, 0);
      expect(settings.state.mindMapHintReturns, 0);
      expect(settings.state.mindMapKeyHintsHidden, isFalse);

      await settings.setMindMapHintTabs(2);
      await settings.setMindMapHintReturns(1);
      await settings.setMindMapKeyHintsHidden(true);
      expect(settings.state.mindMapHintTabs, 2);
      expect(settings.state.mindMapHintReturns, 1);
      expect(settings.state.mindMapKeyHintsHidden, isTrue);

      final reloaded = await relaunchSettings();
      expect(reloaded.state.mindMapHintTabs, 2);
      expect(reloaded.state.mindMapHintReturns, 1);
      expect(reloaded.state.mindMapKeyHintsHidden, isTrue);
      expect(reloaded.state.tableBarNudgeShown, isFalse);
    });
  });
}
