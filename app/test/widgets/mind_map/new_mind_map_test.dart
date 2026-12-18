// WI #361 (A7, Spec #349 R19-R22, R54, R55, TD7; boards D3-01, D3-02, FA1,
// FA2; pack 361 "New map state", "Duplicate title"): New mind map and the
// virtual new-map tab on desktop.
//
// - `+ new` in the Mind maps header, the empty state's `+ New mind map` and
//   the Command palette's `New mind map` each show the Map view of a new,
//   virtual map: its central node in edit mode (placeholder `Central idea`),
//   nothing created yet.
// - The first commit of a non-empty title (Return, Tab, leaving the tab)
//   creates the note: one `addNote(title, contentMd: '', role: 'mind-map')`;
//   every history entry of the virtual tab becomes the new note. Edits made
//   while the create is in flight are saved on the new note in one update.
// - A duplicate title, an older CLI and an unreachable server each leave the
//   node in edit mode and create nothing; Esc after a duplicate discards the
//   map. Two commits in one frame create one note.
//
// Seams: `mind_map_entry_rig.dart` over A5's pump (recording notes domain,
// fake `memex add` / `memex update`, FakeClock, in-memory tabs store).
// Invented note text only.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart'
    show MindMapLayoutStyle;
import 'package:open_memex_app/src/state/mind_map_support.dart';
import 'package:open_memex_app/src/state/new_mind_map.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';

import '../../support/editor_access_doubles.dart';
import '../../support/editor_mind_map_rig.dart' show wi366ForeignWrite;
import '../../support/font_fetch_hold.dart';
import '../../support/mind_map_entry_rig.dart';

const _enter = LogicalKeyboardKey.enter;
const _escape = LogicalKeyboardKey.escape;
const _tab = LogicalKeyboardKey.tab;

const _textTab = NoteTab(mindMapPumpTextId);
const _newTab = NoteTab(wi361NewId);

/// The pack's hint under the new map's central node (D3-01).
const _hint = 'type the idea · return saves · tab adds the first branch';

/// The `addNote` the first commit of [wi361Title] sends.
const _created = 'addNote:$wi361Title:mind-map';

/// Text [text] in the app (RichText included).
Finder _text(String text) => find.textContaining(text, findRichText: true);

/// Expects the active tab to show the new map, untitled, with its central
/// node in edit mode and nothing created.
void _expectNewMap(MindMapHarness h) {
  expect(h.view, findsOneWidget, reason: 'the Map view shows');
  expect(h.onVirtualMap, isTrue, reason: 'the tab shows the virtual map');
  expect(h.node('c'), findsOneWidget, reason: 'the central node is drawn');
  expect(h.editField, findsOneWidget, reason: 'the central node is edited');
  expect(h.fieldText, isEmpty);
  expect(h.fieldFocused, isTrue, reason: 'typing goes to the central node');
  final field = h.tester.getRect(h.editField);
  final central = h.rectOf('c');
  expect(field.center.dx, closeTo(central.center.dx, 2));
  expect(field.center.dy, closeTo(central.center.dy, 2));
  expect(h.shows('Central idea'), isTrue, reason: 'the placeholder');
  expect(h.adds, isEmpty, reason: 'nothing is created yet');
  expect(h.addNotes, isEmpty);
}

void main() {
  holdFontFetches();

  group('AC6 the three entry points open the new map (R19, R20)', () {
    for (final (name, open)
        in <(String, Future<void> Function(MindMapHarness))>[
          (
            'the mind maps header new action opens the new map with the central node in edit mode and creates nothing',
            (h) => h.tapNew(),
          ),
          (
            'the empty state New mind map opens the new map with the central node in edit mode and creates nothing',
            (h) async {
              await h.dropMaps();
              expect(h.emptyNew, findsOneWidget);
              await h.tester.tap(h.emptyNew);
              await h.settle();
            },
          ),
          (
            'the palette New mind map command opens the new map with the central node in edit mode and creates nothing',
            (h) => h.newFromPalette(),
          ),
        ]) {
      testWidgets(name, (tester) async {
        final (h, _) = await pumpWi361(tester);
        await h.openTab(_textTab);

        await open(h);

        _expectNewMap(h);
        expect(h.shows(_hint), isTrue, reason: 'the D3-01 hint');
        expect(
          h.shows('New mind map', under: h.activeChip),
          isTrue,
          reason: 'the chip reads New mind map while the map is virtual',
        );
        expect(h.tabState.tabs, hasLength(1), reason: 'the active tab');
      });
    }
  });

  group('AC7 Return creates the note (R20, R21, TD7)', () {
    testWidgets(
      'typing Trip to Lisbon then Return creates exactly one mind map note and the tab history holds only the new note',
      (tester) async {
        final (h, _) = await pumpWi361(tester);
        await h.openTab(_textTab);
        await h.tapNew();
        await h.typeTitle(wi361Title);
        expect(h.adds, isEmpty, reason: 'typing alone creates nothing');

        await h.press(_enter);

        expect(h.addNotes, [_created]);
        final add = h.adds.single;
        expect(add.flag('title'), wi361Title);
        expect(add.flag('role'), 'mind-map');
        expect(add.stdinBody, '', reason: 'an empty body (R21, D5)');
        expect(add.args, isNot(contains('--tags')));
        expect(h.db.getNote(wi361NewId)!.title, wi361Title);

        expect(h.tabState.activeTab, _newTab);
        expect(h.tabState.activeTab, isNot(isA<VirtualMindMapTab>()));
        expect(h.anyVirtualTab, isFalse);
        expect(h.editor.activeNoteId, wi361NewId, reason: 'the note loads');

        final map = h.of(wi361NewId);
        expect(h.view, findsOneWidget, reason: 'still the Map view');
        expect(h.editField, findsNothing, reason: 'not editing');
        expect(map.ms.selection, isEmpty, reason: 'the central node selected');
        expect(map.ms.editing, isNull);
        expect(map.ms.doc.central.text, wi361Title);

        // Every entry of the tab's history: Back, then Forward lands on the
        // new note, never on the virtual map.
        h.tabs.back();
        await h.settle();
        expect(h.tabState.activeTab, _textTab);
        h.tabs.forward();
        await h.settle();
        expect(h.tabState.activeTab, _newTab);
        expect(h.tabState.activeTab, isNot(isA<VirtualMindMapTab>()));
        expect(h.addNotes, [_created], reason: 'still one create');
      },
    );
  });

  group('AC8 edits while the create is in flight (TD7)', () {
    testWidgets(
      'Tab on the new title creates the note and the first branch typed while the create is in flight is saved in one update on the new note',
      (tester) async {
        final (h, add) = await pumpWi361(tester);
        await h.tapNew();
        await h.typeTitle(wi361Title);
        add.holdAll();

        await h.press(_tab);

        expect(h.adds, hasLength(1), reason: 'the create is sent');
        expect(h.addNotes, [_created]);
        expect(h.editField, findsOneWidget, reason: 'the first branch edits');
        expect(h.fieldText, isEmpty);
        expect(h.node('0'), findsOneWidget, reason: 'the first branch shows');

        await h.type('Beach');
        await h.fireDebounce();
        expect(h.updates, isEmpty, reason: 'held while the create runs');

        add.release();
        await h.settle();
        await h.fireDebounce();

        expect(h.updates, hasLength(1), reason: 'one update');
        expect(h.updates.single, startsWith('updateNote:$wi361NewId@'));
        expect(h.updateBodiesOf(wi361NewId), ['- Beach\n']);
        expect(h.db.getNote(wi361NewId)!.contentMd, '- Beach\n');
        expect(h.adds, hasLength(1), reason: 'still one create');
        expect(h.tabState.activeTab, _newTab);
      },
    );
  });

  group('AC9 leaving the tab commits the title (R21, TD7)', () {
    testWidgets(
      'typing a title and switching to another tab without committing creates the note',
      (tester) async {
        final (h, _) = await pumpWi361(tester);
        await h.openTab(_textTab);
        await h.openTab(const NoteTab(mindMapPumpOtherMapId));
        await h.tapNew();
        expect(h.tabState.activeIndex, 1);
        await h.typeTitle(wi361Title);

        await tester.tap(h.byKey('tab-${_textTab.tabId}'));
        await h.settle();

        expect(h.tabState.activeTab, _textTab);
        expect(h.addNotes, [_created]);
        expect(h.db.getNote(wi361NewId)!.title, wi361Title);
        expect(h.tabState.tabs[1], _newTab, reason: 'the left tab holds it');
        expect(h.anyVirtualTab, isFalse);
      },
    );
  });

  group('AC10 leaving before a title creates nothing (R21)', () {
    testWidgets(
      'opening the new map and leaving without typing creates nothing and ui_state never holds the virtual tab',
      (tester) async {
        final (h, _) = await pumpWi361(tester);
        await h.openTab(_textTab);
        await h.tapNew();
        final virtualId = h.tabState.activeTab!.id;
        expect(h.onVirtualMap, isTrue);
        expect(
          [for (final t in h.persistedTabs) t.id],
          isNot(contains(virtualId)),
          reason: 'the virtual tab is never written',
        );
        // Lead Q3: the tab navigated in place onto the untitled new map is
        // left out of ui_state, as the virtual Today tab is (R21, TD7).
        expect([for (final t in h.persistedTabs) t.id], isEmpty);

        h.tabs.back();
        await h.settle();
        await h.fireDebounce();

        expect(h.tabState.activeTab, _textTab);
        expect(h.adds, isEmpty);
        expect(h.addNotes, isEmpty);
        expect([
          for (final t in h.persistedTabs) t.id,
        ], isNot(contains(virtualId)));
      },
    );

    testWidgets(
      'switching to another tab from an untitled new map creates nothing and persists no virtual tab',
      (tester) async {
        final (h, _) = await pumpWi361(tester);
        await h.openTab(_textTab);
        await h.openTab(const NoteTab(mindMapPumpOtherMapId));
        await h.tapNew();
        final virtualId = h.tabState.activeTab!.id;
        expect(h.persistedTabs, hasLength(1), reason: 'only Packing list');

        await tester.tap(h.byKey('tab-${_textTab.tabId}'));
        await h.settle();
        await h.fireDebounce();

        expect(h.tabState.activeTab, _textTab);
        expect(h.adds, isEmpty);
        expect([
          for (final t in h.persistedTabs) t.id,
        ], isNot(contains(virtualId)));
        expect(h.persistedTabs.first.id, mindMapPumpTextId);
        expect(h.tabs.store.read().activeTabIndex, 0);
      },
    );
  });

  group('AC11 a duplicate first title (R22, D3-02)', () {
    testWidgets(
      'a duplicate first title shows the inline error under the central node keeps editing and creates nothing then Esc goes back',
      (tester) async {
        final (h, _) = await pumpWi361(tester, mapTitle: wi361Title);
        await h.openTab(_textTab);
        await h.tapNew();
        await h.typeTitle(wi361Title);

        await h.press(_enter);

        final error = _text('A note called “$wi361Title” already exists');
        expect(error, findsOneWidget);
        final at = tester.getRect(error);
        final central = h.rectOf('c');
        expect(at.top, greaterThan(central.bottom), reason: 'under the node');
        expect(at.center.dx, closeTo(central.center.dx, 20));
        expect(h.editField, findsOneWidget, reason: 'still in edit mode');
        expect(h.fieldText, wi361Title);
        expect(h.onVirtualMap, isTrue);
        expect(h.adds, hasLength(1));
        expect(h.db.getNote(wi361NewId), isNull, reason: 'nothing created');
        expect(_text('esc puts back'), findsNothing, reason: 'no esc line');

        await h.press(_escape);

        expect(h.tabState.activeTab, _textTab, reason: 'Back to Packing list');
        expect(h.anyVirtualTab, isFalse, reason: 'no tab shows it');
        expect(h.tabState.canGoForward, isFalse, reason: 'its entry is gone');
        expect(error, findsNothing);
        await h.fireDebounce();
        expect(h.adds, hasLength(1), reason: 'Esc creates nothing');
        expect(h.updates, isEmpty);
      },
    );

    testWidgets(
      'Esc after a duplicate first title closes a tab that holds only the new map',
      (tester) async {
        final (h, _) = await pumpWi361(tester, mapTitle: wi361Title);
        expect(h.tabState.tabs, isEmpty);
        await h.tapNew();
        expect(h.tabState.tabs, hasLength(1));
        await h.typeTitle(wi361Title);
        await h.press(_enter);
        expect(
          _text('A note called “$wi361Title” already exists'),
          findsOneWidget,
        );

        await h.press(_escape);

        expect(h.tabState.tabs, isEmpty, reason: 'the tab closes');
        expect(h.adds, hasLength(1));
        expect(h.db.getNote(wi361NewId), isNull);
      },
    );
  });

  group('AC10 an empty title ends nothing (R21, verify)', () {
    for (final (name, key) in <(String, LogicalKeyboardKey)>[
      (
        'Return on an empty new map title keeps the central node editing and creates nothing',
        _enter,
      ),
      (
        'Tab on an empty new map title keeps the central node editing and creates nothing',
        _tab,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final (h, _) = await pumpWi361(tester);
        await h.openTab(_textTab);
        await h.tapNew();

        await h.press(key);

        _expectNewMap(h);
        expect(h.editField, findsOneWidget, reason: 'still editing');
        expect(h.fieldFocused, isTrue);
        expect(h.node('c'), findsOneWidget, reason: 'no first branch started');
        expect(h.adds, isEmpty);
        expect(h.updates, isEmpty);
      });
    }

    testWidgets(
      'Esc on an empty new map title closes the edit and creates nothing',
      (tester) async {
        final (h, _) = await pumpWi361(tester);
        await h.openTab(_textTab);
        await h.tapNew();

        await h.press(_escape);

        expect(h.editField, findsNothing, reason: 'the edit closed');
        expect(h.adds, isEmpty);
        expect(h.updates, isEmpty);
        expect(h.onVirtualMap, isTrue, reason: 'the map stays virtual');
      },
    );
  });

  group('AC12 a vault without mind map support (R55, TD16)', () {
    for (final (name, start)
        in <(String, Future<void> Function(MindMapHarness))>[
          (
            'without mind map support the header new action shows Update memex to use mind maps and opens nothing',
            (h) => h.tapNew(),
          ),
          (
            'without mind map support the palette New mind map shows Update memex to use mind maps and opens nothing',
            (h) => h.newFromPalette(),
          ),
        ]) {
      testWidgets(name, (tester) async {
        final (h, _) = await pumpWi361(
          tester,
          overrides: [mindMapSupportProvider.overrideWithValue(false)],
        );
        await h.openTab(_textTab);

        await start(h);

        expect(
          find.descendant(
            of: find.byType(SnackBar),
            matching: find.text(kUpdateMemexForMindMaps),
          ),
          findsOneWidget,
        );
        expect(h.tabState.activeTab, _textTab, reason: 'nothing opens');
        expect(h.anyVirtualTab, isFalse);
        expect(h.tabState.canGoForward, isFalse);
        expect(h.adds, isEmpty);
      });
    }
  });

  group('AC10 clicking elsewhere from the new title (R21, R22, verify)', () {
    testWidgets(
      'clicking elsewhere on an empty new map title closes the edit and creates nothing',
      (tester) async {
        final (h, _) = await pumpWi361(tester);
        await h.openTab(_textTab);
        await h.tapNew();
        expect(h.editField, findsOneWidget);

        FocusManager.instance.primaryFocus!.unfocus();
        await h.settle();

        expect(h.editField, findsNothing, reason: 'the edit closed');
        expect(h.onVirtualMap, isTrue, reason: 'the map stays virtual');
        expect(h.adds, isEmpty);
        expect(h.updates, isEmpty);
      },
    );

    testWidgets('clicking elsewhere on a typed new map title creates the map', (
      tester,
    ) async {
      final (h, _) = await pumpWi361(tester);
      await h.openTab(_textTab);
      await h.tapNew();
      await h.typeTitle(wi361Title);

      FocusManager.instance.primaryFocus!.unfocus();
      await h.settle();

      expect(h.addNotes, [_created]);
      expect(h.tabState.activeTab, _newTab);
      expect(h.anyVirtualTab, isFalse);
    });

    testWidgets(
      'clicking elsewhere after a duplicate first title leaves the error showing and the map virtual without the hint',
      (tester) async {
        final (h, _) = await pumpWi361(tester, mapTitle: wi361Title);
        await h.openTab(_textTab);
        await h.tapNew();
        expect(h.shows(_hint), isTrue, reason: 'the hint before the refusal');
        await h.typeTitle(wi361Title);
        await h.press(_enter);
        final error = _text('A note called “$wi361Title” already exists');
        expect(error, findsOneWidget);
        expect(h.shows(_hint), isFalse, reason: 'the error replaces the hint');

        FocusManager.instance.primaryFocus!.unfocus();
        await h.settle();

        expect(error, findsOneWidget, reason: 'a blur leaves the error');
        expect(h.onVirtualMap, isTrue, reason: 'and the map');
        expect(h.adds, hasLength(1), reason: 'a blur sends nothing more');
      },
    );
  });

  group('AC6 a vault that cannot be written (R19, verify)', () {
    testWidgets(
      'on a vault that cannot be written the header new action opens nothing and shows no snackbar',
      (tester) async {
        final (h, _) = await pumpWi361(tester, canWrite: false);
        await h.openTab(_textTab);

        await h.tapNew();

        expect(h.tabState.activeTab, _textTab, reason: 'nothing opens');
        expect(h.anyVirtualTab, isFalse);
        expect(find.byType(SnackBar), findsNothing);
        expect(h.adds, isEmpty);
      },
    );
  });

  group('AC13 an older local CLI (R55)', () {
    testWidgets(
      'a local CLI that refuses the mind map role shows Update memex to use mind maps at the central node and creates nothing',
      (tester) async {
        final (h, add) = await pumpWi361(tester);
        add.oldCli = true;
        await h.tapNew();
        await h.typeTitle(wi361Title);

        await h.press(_enter);

        final message = _text(kUpdateMemexForMindMaps);
        expect(message, findsOneWidget);
        expect(
          find.descendant(of: find.byType(SnackBar), matching: message),
          findsNothing,
          reason: 'inline, not a snackbar',
        );
        expect(
          tester.getRect(message).top,
          greaterThan(h.rectOf('c').bottom),
          reason: 'at the central node',
        );
        expect(h.editField, findsOneWidget);
        expect(h.fieldText, wi361Title);
        expect(h.onVirtualMap, isTrue);
        expect(h.adds, hasLength(1));
        expect(h.db.getNote(wi361NewId), isNull);
      },
    );
  });

  group('AC11 any other refusal of the first title (R22, verify)', () {
    testWidgets(
      'a refused first title shows the server message without its operation label under the central node and creates nothing',
      (tester) async {
        final (h, add) = await pumpWi361(tester);
        add.refuse = ('title_too_long', 'a title has at most 200 characters');
        await h.tapNew();
        await h.typeTitle(wi361Title);

        await h.press(_enter);

        final message = _text('a title has at most 200 characters');
        expect(message, findsOneWidget);
        expect(_text('failed:'), findsNothing, reason: 'the label is cut');
        expect(
          tester.getRect(message).top,
          greaterThan(h.rectOf('c').bottom),
          reason: 'under the central node',
        );
        expect(h.editField, findsOneWidget, reason: 'still in edit mode');
        expect(h.fieldText, wi361Title);
        expect(h.onVirtualMap, isTrue);
        expect(h.db.getNote(wi361NewId), isNull);

        // The message is the last refusal's: a retry that succeeds clears it.
        add.refuse = null;
        await h.press(_enter);

        expect(message, findsNothing);
        expect(h.onVirtualMap, isFalse, reason: 'the retry created the map');
        expect(h.tabState.activeTab, _newTab);
      },
    );
  });

  group('AC14 an unreachable vault server (R54)', () {
    testWidgets(
      'an unreachable vault server on the first commit shows the reach snackbar keeps the central node editing and creates nothing',
      (tester) async {
        final (h, _) = await pumpWi361(tester);
        await h.tapNew();
        await h.typeTitle(wi361Title);
        // What the hosted client throws when the server can't be reached.
        h.notes.writeError = unreachableNas;

        await h.press(_enter);

        expect(
          find.descendant(
            of: find.byType(SnackBar),
            matching: find.text(unreachableNasSnack),
          ),
          findsOneWidget,
        );
        expect(h.addNotes, [_created], reason: 'the one attempt');
        expect(h.editField, findsOneWidget, reason: 'still in edit mode');
        expect(h.fieldText, wi361Title);
        expect(h.onVirtualMap, isTrue);
        expect(h.db.getNote(wi361NewId), isNull);
      },
    );
  });

  group('AC15 the busy guard (risk list)', () {
    testWidgets(
      'two Returns in the same frame on the new title send exactly one addNote',
      (tester) async {
        final (h, _) = await pumpWi361(tester);
        await h.tapNew();
        await h.typeTitle(wi361Title);

        await h.returnNoPump();
        await h.returnNoPump();
        await h.settle();

        expect(h.adds, hasLength(1));
        expect(h.addNotes, [_created]);
        expect(h.tabState.activeTab, _newTab);
      },
    );

    testWidgets(
      'a second Return while the create is in flight sends no second addNote',
      (tester) async {
        final (h, add) = await pumpWi361(tester);
        await h.tapNew();
        await h.typeTitle(wi361Title);
        add.holdAll();

        await h.press(_enter);
        expect(h.adds, hasLength(1));
        await h.press(_enter);
        expect(h.adds, hasLength(1), reason: 'busy: no second create');

        add.release();
        await h.settle();

        expect(h.adds, hasLength(1));
        expect(h.tabState.activeTab, _newTab);
        expect(h.anyVirtualTab, isFalse);
      },
    );
  });

  group('AC15 the busy guard itself (review r1 F2)', () {
    testWidgets(
      'a second commit of the same new map while the first is in flight is busy and sends no addNote',
      (tester) async {
        final (h, add) = await pumpWi361(tester);
        await h.tapNew();
        final virtualId = h.tabState.activeTab!.id;
        add.holdAll();

        // Two commits with nothing awaited in between (the editing layer's
        // own renaming flag stops a second Return before it gets here).
        final first = commitNewMindMap(h.container, virtualId, wi361Title);
        NewMindMapOutcome? secondOutcome;
        unawaited(
          commitNewMindMap(
            h.container,
            virtualId,
            wi361Title,
          ).then((o) => secondOutcome = o),
        );
        await h.settle();

        expect(secondOutcome, NewMindMapOutcome.busy);
        expect(h.adds, hasLength(1), reason: 'the second sent nothing');

        add.release();
        await h.settle();

        expect(await first, NewMindMapOutcome.created);
        expect(h.adds, hasLength(1));
        expect(h.addNotes, [_created]);
        expect(h.tabState.activeTab, _newTab);

        // The guard lets go once the create ended: a later commit of
        // another map goes through.
        final again = await commitNewMindMap(
          h.container,
          'virtual-mind-map:other',
          'Weekend reading',
        );
        expect(again, isNot(NewMindMapOutcome.busy));
      },
    );

    testWidgets(
      'the central node reopened while the Tab create is in flight and ended again sends no second addNote',
      (tester) async {
        final (h, add) = await pumpWi361(tester);
        await h.tapNew();
        await h.typeTitle(wi361Title);
        add.holdAll();
        await h.press(_tab);
        expect(h.adds, hasLength(1));
        await h.press(_escape);

        // Edit the central node again (double-click) and end it.
        await h.doubleClick('c');
        expect(h.editField, findsOneWidget, reason: 'the central reopened');
        await h.type('Trip to Porto');
        await h.press(_enter);

        expect(h.adds, hasLength(1), reason: 'busy: nothing more is sent');
        expect(h.addNotes, [_created]);
        expect(h.db.getNote(wi361NewId), isNull, reason: 'still in flight');
      },
    );
  });

  group(
    'AC8 a tab that leaves the map while the create is in flight (TD7)',
    () {
      testWidgets(
        'the first branch typed during a Tab create is saved on the new note when the tab goes Back before the create lands',
        (tester) async {
          final (h, add) = await pumpWi361(tester);
          await h.openTab(_textTab);
          await h.tapNew();
          await h.typeTitle(wi361Title);
          add.holdAll();
          await h.press(_tab);
          await h.type('Beach');

          // Back, in the same tab: the virtual map is no tab's current entry
          // while its create is still in flight.
          h.tabs.back();
          await h.settle();
          expect(h.tabState.activeTab, _textTab);
          expect(h.adds, hasLength(1));

          add.release();
          await h.settle();
          await h.fireDebounce();
          h.tabs.forward();
          await h.settle();
          await h.fireDebounce();

          expect(h.tabState.activeTab, _newTab);
          expect(h.adds, hasLength(1), reason: 'still one create');
          expect(h.updateBodiesOf(wi361NewId), [
            '- Beach\n',
          ], reason: 'one save');
          expect(h.db.getNote(wi361NewId)!.contentMd, '- Beach\n');
          expect(h.of(wi361NewId).textOf('0'), 'Beach');
        },
      );
    },
  );

  group(
    'a handoff never overwrites a note written since (review r1 F1, F4)',
    () {
      testWidgets(
        'a map created by leaving its tab keeps what another device wrote before the tab is opened again',
        (tester) async {
          final (h, _) = await pumpWi361(tester);
          await h.openTab(_textTab);
          await h.openTab(const NoteTab(mindMapPumpOtherMapId));
          await h.tapNew();
          await h.typeTitle(wi361Title);
          await tester.tap(h.byKey('tab-${_textTab.tabId}'));
          await h.settle();
          expect(h.addNotes, [_created]);
          expect(h.tabState.tabs[1], _newTab, reason: 'the left tab holds it');

          // An agent fills the map while its tab is in the background.
          wi366ForeignWrite(
            h.db,
            wi361NewId,
            version: h.db.getNote(wi361NewId)!.version + 1,
            body: '- Hotels\n- Beach\n',
          );

          await tester.tap(h.byKey('tab-${_newTab.tabId}'));
          await h.settle();
          await h.fireDebounce();

          expect(h.tabState.activeTab, _newTab);
          expect(h.view, findsOneWidget);
          final map = h.of(wi361NewId);
          expect(map.textOf('0'), 'Hotels', reason: 'what the agent wrote');
          expect(map.textOf('1'), 'Beach');
          expect(h.updates, isEmpty, reason: 'the handoff saved nothing');
          expect(h.db.getNote(wi361NewId)!.contentMd, '- Hotels\n- Beach\n');
        },
      );

      testWidgets(
        'a map created by leaving its tab keeps a layout another device chose before the tab is opened again',
        (tester) async {
          final (h, _) = await pumpWi361(tester);
          await h.openTab(_textTab);
          await h.openTab(const NoteTab(mindMapPumpOtherMapId));
          await h.tapNew();
          await h.typeTitle(wi361Title);
          await tester.tap(h.byKey('tab-${_textTab.tabId}'));
          await h.settle();
          expect(h.addNotes, [_created]);

          // Another device only picked the Right layout: the body is still
          // the empty one the create made.
          wi366ForeignWrite(
            h.db,
            wi361NewId,
            version: h.db.getNote(wi361NewId)!.version + 1,
            mindMapJson: '{"layout":"right"}',
          );

          await tester.tap(h.byKey('tab-${_newTab.tabId}'));
          await h.settle();
          await h.fireDebounce();

          expect(h.tabState.activeTab, _newTab);
          expect(
            h.of(wi361NewId).ms.viewState.layout,
            MindMapLayoutStyle.right,
            reason: 'the handoff did not reset the layout',
          );
          expect(h.updates, isEmpty, reason: 'the handoff saved nothing');
        },
      );

      testWidgets(
        'a map created as its only tab closes keeps no handoff waiting and is not overwritten when opened later',
        (tester) async {
          final (h, _) = await pumpWi361(tester);
          await h.tapNew();
          await h.typeTitle(wi361Title);
          h.tabs.close(h.tabState.activeTab!);
          await h.settle();
          await h.fireDebounce();

          expect(h.addNotes, [_created]);
          expect(h.tabState.tabs, isEmpty);
          expect(
            h.container.read(mindMapHandoffsProvider),
            isEmpty,
            reason: 'no tab holds the map, so nothing waits to take it over',
          );

          wi366ForeignWrite(
            h.db,
            wi361NewId,
            version: h.db.getNote(wi361NewId)!.version + 1,
            body: '- Hotels\n',
          );
          await h.openTab(_newTab);
          await h.fireDebounce();

          expect(h.of(wi361NewId).textOf('0'), 'Hotels');
          expect(h.updates, isEmpty);
          expect(h.db.getNote(wi361NewId)!.contentMd, '- Hotels\n');
        },
      );
    },
  );
}
