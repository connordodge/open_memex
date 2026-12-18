// WI #372 (C2, Spec #349 R23, R50, R67, TD14; rulings D10, D11): a note whose
// role is `mind-map` opens on the phone as its map (Key `mind-map-view`) from
// every path; the nav bar holds back, the `Map | Text` toggle and (once #374
// wires the menu slot) `⋯`; Text view shows the editor slot in place without
// loading the note again; back leaves Text view before it pops; the map's
// undo history lives while its stack entry does.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/note/note_screen.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_pump.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _readView = Key('mobile-read-view');
const _modeMap = Key('mobile-map-mode-map');
const _modeText = Key('mobile-map-mode-text');
const _more = Key('mobile-map-more');

/// The editor slot's stand-in: records the note id it was built for.
class _Wi372EditorStandIn extends StatelessWidget {
  _Wi372EditorStandIn({required this.noteId, required this.onDone})
    : super(key: ValueKey('wi372-editor-$noteId'));

  final String noteId;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) =>
      SizedBox.expand(child: Text('Text view stand-in $noteId'));
}

/// Fills the editor slot with [_Wi372EditorStandIn], recording each build's
/// note id in [built] and its `onDone` in [done].
Override _wi372EditorSlot(List<String> built, List<VoidCallback> done) =>
    mobileEditorSlotProvider.overrideWithValue((noteId, onDone) {
      built.add(noteId);
      done.add(onDone);
      return _Wi372EditorStandIn(noteId: noteId, onDone: onDone);
    });

/// Expects the map shown in Map view, and no read view or editor.
void _expectMapView(MobileMapRig rig) {
  expect(rig.view.hitTestable(), findsOneWidget, reason: 'mind-map-view');
  expect(mapNode('c'), findsOneWidget, reason: 'the central node is drawn');
  expect(find.byKey(_readView), findsNothing, reason: 'no read view');
  expect(
    find.byKey(const Key('mobile-editor-field')),
    findsNothing,
    reason: 'not Text view',
  );
}

bool _selected(WidgetTester tester, Key key) =>
    semanticsSelected(tester, find.byKey(key));

void main() {
  holdFontFetches();

  group('AC1 every phone path opens a map in Map view', () {
    testWidgets(
      'a mind map note opened from the Notes list shows the map in Map view',
      (tester) async {
        final rig = await pumpMobileMap(tester, open: false);
        unawaited(rig.selection.selectTab(MobileTab.notes));
        await rig.settle();
        final row = find.text(lisbonTitle).hitTestable();
        expect(row, findsOneWidget, reason: 'the Notes list lists the map');
        await tester.tap(row);
        await rig.settle();

        expect(rig.state.top?.noteId, mobileMapId);
        _expectMapView(rig);
      },
      variant: _ios,
    );

    testWidgets(
      'a mind map note opened from search shows the map in Map view',
      (tester) async {
        final rig = await pumpMobileMap(tester, open: false);
        unawaited(rig.selection.selectTab(MobileTab.notes));
        await rig.settle();
        await rig.tapKey('mobile-search-button');
        await tester.enterText(
          find.byKey(const Key('mobile-search-field')),
          'Lisbon',
        );
        await rig.settle();
        await rig.tapKey('mobile-search-title-$mobileMapId');

        expect(rig.state.top?.noteId, mobileMapId);
        _expectMapView(rig);
      },
      variant: _ios,
    );

    testWidgets(
      'a mind map note opened from a wikilink in another note shows the map in Map view',
      (tester) async {
        final rig = await pumpMobileMap(tester, open: false);
        await rig.openMap(mobileMapPackingId);
        expect(find.byKey(_readView).hitTestable(), findsOneWidget);
        await tester.tapOnText(find.textRange.ofSubstring(lisbonTitle));
        await rig.settle();

        expect(rig.state.stackOf(MobileTab.notes).map((e) => e.noteId), [
          mobileMapPackingId,
          mobileMapId,
        ]);
        _expectMapView(rig);
      },
      variant: _ios,
    );

    testWidgets(
      'a mind map note opened from the Maps tab shows the map in Map view',
      (tester) async {
        final rig = await pumpMobileMap(tester, open: false);
        // The Maps tab's list rows open a note through openFromList.
        const tab = MobileTab.maps;
        unawaited(rig.selection.selectTab(tab));
        await rig.settle();
        unawaited(rig.selection.openFromList(mobileMapId));
        await rig.settle();

        expect(rig.state.tab, tab);
        expect(rig.state.top?.noteId, mobileMapId);
        _expectMapView(rig);
      },
      variant: _ios,
    );

    testWidgets(
      'a note without the mind-map role opens the existing read view',
      (tester) async {
        final rig = await pumpMobileMap(tester, open: false);
        await rig.openMap(mobileMapPackingId);

        expect(find.byKey(_readView).hitTestable(), findsOneWidget);
        expect(rig.view, findsNothing);
        expect(find.byKey(_modeMap), findsNothing);
        expect(find.text('Edit').hitTestable(), findsOneWidget);
        // And a map still opens as a map after it (no state leaks between).
        await rig.openMap();
        _expectMapView(rig);
      },
      variant: _ios,
    );
  });

  group('AC2 the map nav bar', () {
    testWidgets(
      'the map nav bar shows back and the Map Text toggle with Map selected and no search Edit or more',
      (tester) async {
        final semantics = tester.ensureSemantics();
        // #374 fills the menu slot by default: pin it null here.
        final rig = await pumpMobileMap(
          tester,
          overrides: MobileMapSlotLog().overrides(edit: false, menu: false),
        );
        _expectMapView(rig);

        expect(
          find.byKey(const Key('mobile-nav-back')).hitTestable(),
          findsOneWidget,
        );
        expect(find.byKey(_modeMap).hitTestable(), findsOneWidget);
        expect(find.byKey(_modeText).hitTestable(), findsOneWidget);
        expect(rig.textsUnder(find.byKey(_modeMap)).join(), 'Map');
        expect(rig.textsUnder(find.byKey(_modeText)).join(), 'Text');
        expect(_selected(tester, _modeMap), isTrue, reason: 'Map selected');
        expect(_selected(tester, _modeText), isFalse);

        expect(
          find.byKey(const Key('mobile-search-button')).hitTestable(),
          findsNothing,
          reason: 'no search button on a map (L28)',
        );
        expect(find.text('Edit').hitTestable(), findsNothing, reason: 'L28');
        expect(find.byKey(_more), findsNothing, reason: 'menu slot null');
        expect(find.byKey(const Key('mobile-nav-more')), findsNothing);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'with the map menu slot set the nav bar shows mobile-map-more and a tap calls it for the map',
      (tester) async {
        final log = MobileMapSlotLog();
        final rig = await pumpMobileMap(tester, overrides: log.overrides());
        expect(find.byKey(_more).hitTestable(), findsOneWidget);

        await rig.tapKey('mobile-map-more');

        expect(log.menus, ['menu:$mobileMapId:map']);
        expect(log.edits, isEmpty);
      },
      variant: _ios,
    );

    testWidgets(
      'on iPad the top bar shows the Map Text toggle instead of Edit for a map note',
      (tester) async {
        final log = MobileMapSlotLog();
        final rig = await pumpMobileMap(
          tester,
          size: MobileSize.iPad,
          overrides: log.overrides(),
        );
        _expectMapView(rig);
        final topBar = find.byKey(const Key('mobile-top-bar'));
        expect(
          find.descendant(of: topBar, matching: find.byKey(_modeMap)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: topBar, matching: find.byKey(_modeText)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: topBar, matching: find.byKey(_more)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: topBar, matching: find.text('Edit')),
          findsNothing,
        );
        expect(find.byKey(const Key('mobile-nav-more')), findsNothing);

        await rig.tapKey('mobile-map-mode-text');
        expect(rig.view.hitTestable(), findsNothing, reason: 'Text view');
        await rig.tapKey('mobile-map-mode-map');
        _expectMapView(rig);
      },
      variant: _ios,
    );
  });

  group('AC13 Map and Text never load the note', () {
    testWidgets(
      'Map to Text to Map with a fold pending sends no loadNote and exactly one PATCH carrying the fold',
      (tester) async {
        final built = <String>[];
        final done = <VoidCallback>[];
        final rig = await pumpMobileMap(
          tester,
          overrides: [_wi372EditorSlot(built, done)],
        );
        await rig.selectNode('2.0');
        await rig.tapFold();
        expect(rig.patches(), isEmpty, reason: 'the fold is pending');
        final loads = rig.editor.loads.length;
        final gets = rig.gets();

        await rig.tapKey('mobile-map-mode-text');
        expect(rig.view.hitTestable(), findsNothing);
        expect(
          find.byKey(const ValueKey('wi372-editor-$mobileMapId')).hitTestable(),
          findsOneWidget,
          reason: 'Text view shows the editor slot in place',
        );
        expect(built.toSet(), {mobileMapId}, reason: 'for the same note');

        await rig.tapKey('mobile-map-mode-map');
        _expectMapView(rig);
        await rig.fireDebounce();

        expect(rig.editor.loads.length, loads, reason: '0 loadNote (D10)');
        expect(rig.gets(), gets, reason: 'the note is not read again');
        final patches = rig.patches();
        expect(patches, hasLength(1), reason: 'exactly 1 PATCH');
        final mindMap = patches.single['mind_map']! as Map<String, Object?>;
        expect(
          mindMap['collapsed'],
          contains(equals(['Eat & drink', 'Pastéis de nata'])),
        );
        expect(mapNode('2.0.0'), findsNothing, reason: 'still folded');
      },
      variant: _ios,
    );

    testWidgets('Done in Text view saves at once and stays in Text view', (
      tester,
    ) async {
      final built = <String>[];
      final done = <VoidCallback>[];
      final rig = await pumpMobileMap(
        tester,
        overrides: [_wi372EditorSlot(built, done)],
      );
      await rig.tapKey('mobile-map-mode-text');
      final body = rig.editorState.contentMd;
      rig.editor.onContentChanged(
        body.replaceFirst('Cascais', 'Cascais by train'),
      );
      expect(rig.patches(), isEmpty, reason: 'inside the debounce');

      done.last();
      await rig.settle();

      expect(rig.patches(), hasLength(1), reason: 'Done saves at once');
      expect(rig.patches().single['content_md'], contains('Cascais by train'));
      expect(
        find.byKey(const ValueKey('wi372-editor-$mobileMapId')).hitTestable(),
        findsOneWidget,
        reason: 'stays in Text view',
      );
      expect(rig.view.hitTestable(), findsNothing);
    }, variant: _ios);
  });

  group('AC14 back in Text view', () {
    testWidgets(
      'in Text view back returns to Map view without popping and in Map view back pops once',
      (tester) async {
        final rig = await pumpMobileMap(
          tester,
          overrides: [_wi372EditorSlot([], [])],
        );
        final depth = rig.stackLength;
        expect(depth, 1);
        await rig.tapKey('mobile-map-mode-text');
        expect(rig.view.hitTestable(), findsNothing);

        await rig.tapKey('mobile-nav-back');

        expect(rig.stackLength, depth, reason: 'not popped');
        _expectMapView(rig);

        await rig.tapKey('mobile-nav-back');

        expect(rig.stackLength, depth - 1, reason: 'popped once');
        expect(rig.view, findsNothing);
      },
      variant: _ios,
    );
  });

  group('AC14 back in Text view on iPad', () {
    testWidgets(
      'on iPad in Text view the top bar back returns to Map view without popping and in Map view it pops once',
      (tester) async {
        final rig = await pumpMobileMap(
          tester,
          size: MobileSize.iPad,
          open: false,
          overrides: [_wi372EditorSlot([], [])],
        );
        await rig.openMap(mobileMapPackingId);
        unawaited(rig.selection.open(mobileMapId));
        await rig.settle();
        expect(rig.stackLength, 2);
        _expectMapView(rig);
        await rig.tapKey('mobile-map-mode-text');
        expect(rig.view.hitTestable(), findsNothing, reason: 'Text view');
        expect(
          find.descendant(
            of: find.byKey(const Key('mobile-top-bar')),
            matching: find.byKey(const Key('mobile-nav-back')),
          ),
          findsOneWidget,
          reason: 'the top bar holds the back control',
        );

        await rig.tapKey('mobile-nav-back');

        expect(rig.stackLength, 2, reason: 'not popped');
        _expectMapView(rig);

        await rig.tapKey('mobile-nav-back');

        expect(rig.stackLength, 1, reason: 'popped once');
        expect(rig.state.top?.noteId, mobileMapPackingId);
        expect(rig.view, findsNothing);
      },
      variant: _ios,
    );

    testWidgets('on iPad back on a note that is not a map pops it', (
      tester,
    ) async {
      final rig = await pumpMobileMap(
        tester,
        size: MobileSize.iPad,
        open: false,
      );
      await rig.openMap(mobileMapPackingId);
      unawaited(rig.selection.open(mobileMapStaysId));
      await rig.settle();
      expect(rig.stackLength, 2);

      await rig.tapKey('mobile-nav-back');

      expect(rig.stackLength, 1);
      expect(rig.state.top?.noteId, mobileMapPackingId);
    }, variant: _ios);
  });

  group('AC23 undo history lives with the stack entry', () {
    testWidgets(
      'switching to another tab and back keeps the map undo history',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.selectNode('2.0');
        await rig.tapFold();
        await rig.fireDebounce();
        expect(rig.ms().canUndo, isTrue);
        final label = rig.ms().undoLabel;
        expect(label, 'Fold “Pastéis de nata”');

        unawaited(rig.selection.selectTab(MobileTab.today));
        await rig.settle();
        expect(rig.view, findsNothing, reason: 'Today shows');
        unawaited(rig.selection.selectTab(MobileTab.notes));
        await rig.settle();

        _expectMapView(rig);
        expect(rig.ms().canUndo, isTrue, reason: 'history kept');
        expect(rig.ms().undoLabel, label, reason: 'same length: same top step');
        rig.map().undo();
        await rig.settle();
        expect(mapNode('2.0.0'), findsOneWidget, reason: 'Undo unfolded');
        expect(rig.ms().canUndo, isFalse, reason: 'it was the only step');
      },
      variant: _ios,
    );

    testWidgets(
      'popping the map and opening it again starts with an empty undo history',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.selectNode('2.0');
        await rig.tapFold();
        await rig.fireDebounce();
        expect(rig.ms().canUndo, isTrue);

        await rig.tapKey('mobile-nav-back');
        expect(rig.view, findsNothing);
        await rig.openMap();

        _expectMapView(rig);
        expect(rig.ms().canUndo, isFalse, reason: 'history dropped on pop');
        expect(rig.ms().undoLabel, isNull);
      },
      variant: _ios,
    );

    testWidgets('switching Map to Text and back keeps the map undo history', (
      tester,
    ) async {
      final rig = await pumpMobileMap(
        tester,
        overrides: [_wi372EditorSlot([], [])],
      );
      await rig.selectNode('2.0');
      await rig.tapFold();
      await rig.fireDebounce();
      final label = rig.ms().undoLabel;
      expect(label, isNotNull);

      await rig.tapKey('mobile-map-mode-text');
      await rig.tapKey('mobile-map-mode-map');

      expect(rig.ms().canUndo, isTrue);
      expect(rig.ms().undoLabel, label);
    }, variant: _ios);
  });
}
