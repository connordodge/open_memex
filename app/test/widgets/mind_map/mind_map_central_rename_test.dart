// WI #360 (A6, Spec #349 R14, L14; board D3-02; ruling D15): renaming the
// note through the central node. Committing (Return, Esc or Tab) a changed
// central title calls `renameOpenNote`: the pending body save first, then
// one title-only update with the stored body and link renaming on. A
// refusal shows inline under the central node (Key `mind-map-rename-error`)
// and the node stays in edit mode; Esc while it shows restores the title.
// An empty title restores the old one and sends nothing. No `[[`
// suggestions on the central node. The pump's fake `memex update` stores
// the body, title and version.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/mind_map_support.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/widgets/wikilink_autocomplete.dart';

import '../../support/editor_mind_map_rig.dart';
import '../../support/fake_memex_cli.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mind_map_keyboard_rig.dart';
import '../../support/mind_map_pump.dart';

const _enter = LogicalKeyboardKey.enter;
const _escape = LogicalKeyboardKey.escape;
const _tab = LogicalKeyboardKey.tab;

const _forbidden =
    'title invalid: title contains a forbidden character (|, ~, ], or '
    'newline): Lisbon | trip';

/// Routes `update` through the pump's store, refusing a rename to `Lisbon`
/// (another note has that title) and to any title holding `|` as memex
/// does.
void _refuseTitles(MindMapHarness h) {
  final store = FakeMemexCli()..onWi366UpdateWrites(h.db);
  h.cli.on('update', (call) {
    final title = call.flag('title');
    if (title == 'Lisbon') {
      return FakeMemexCli.error(
        'title_conflict',
        'title conflicts with existing note $mindMapPumpOtherMapId: Lisbon',
        {'existing_id': mindMapPumpOtherMapId, 'attempted_title': 'Lisbon'},
      );
    }
    if (title != null && title.contains('|')) {
      return FakeMemexCli.error('internal', _forbidden);
    }
    return store.run(call.args, stdinBody: call.stdinBody);
  });
}

/// Starts editing the central node with Command Return.
Future<void> _editCentral(MindMapHarness h) async {
  await h.select('c');
  await h.press(_enter, wi360Meta);
  expect(h.editField, findsOneWidget, reason: 'the central node is edited');
  expect(h.fieldText, lisbonTitle);
}

void main() {
  holdFontFetches();

  group('AC22 renaming via the central node (R14, D15)', () {
    testWidgets(
      'renaming the central node sends the pending body save first then exactly one title update with the stored body',
      (tester) async {
        final h = await pumpMindMap(tester);
        // A node edit leaves a body save pending (the debounce has not run).
        await h.select('3.0');
        await h.press(_enter, wi360Meta);
        await h.type('Tram 28 at dawn');
        await h.press(_enter);
        expect(h.cliUpdates, isEmpty, reason: 'the save is still pending');

        await _editCentral(h);
        await h.type('Lisbon trip');
        await h.press(_enter);

        final calls = h.cliUpdates;
        expect(calls, hasLength(2), reason: 'the save, then the rename');
        expect(calls.first.body, contains('  - Tram 28 at dawn\n'));
        expect(calls.first.title, isNot('Lisbon trip'));
        final renames = [
          for (final c in calls)
            if (c.title == 'Lisbon trip') c,
        ];
        expect(renames, hasLength(1));
        expect(calls.last.title, 'Lisbon trip');
        expect(calls.last.body, calls.first.body, reason: 'the stored body');
        expect(calls.last.flag('expected-version'), '4');
        expect(calls.last.has('no-rename-links'), isFalse);

        expect(h.db.getNote(h.noteId)!.title, 'Lisbon trip');
        expect(h.editorState.title, 'Lisbon trip');
        expect(h.textOf('c'), 'Lisbon trip');
        expect(h.editField, findsNothing, reason: 'the edit ended');
        expect(h.selectedKey, 'c');
        await h.fireDebounce();
        expect(h.cliUpdates, hasLength(2), reason: 'nothing more to save');
      },
    );

    testWidgets(
      'renaming the central node keeps the folds sides and layout of the map',
      (tester) async {
        final h = await pumpMindMap(tester);
        final shown = h.nodeKeys;
        final collapsed = h.ms.viewState.collapsed;
        expect(collapsed, isNotEmpty, reason: 'Miradouros is folded');
        expect(shown, isNot(contains('3.2.0')));
        final layout = h.ms.viewState.layout;

        await _editCentral(h);
        await h.type('Lisbon trip');
        await h.press(_enter);

        expect(h.textOf('c'), 'Lisbon trip');
        expect(h.ms.viewState.collapsed, collapsed);
        expect(h.ms.viewState.layout, layout);
        expect(h.nodeKeys, shown, reason: 'Miradouros stays folded');
        await h.fireDebounce();
        expect(
          h.cliUpdates,
          hasLength(1),
          reason: 'no view-state write follows the rename',
        );
        expect(h.cliUpdates.single.has('mind-map-json'), isFalse);
      },
    );
  });

  group('AC23 refusals inline (R14, D3-02)', () {
    testWidgets(
      'a title_conflict refusal shows inline under the central node which stays in edit mode and Esc restores the title',
      (tester) async {
        final h = await pumpMindMap(tester);
        _refuseTitles(h);
        await _editCentral(h);
        await h.type('Lisbon');

        await h.press(_enter);

        expect(h.renameError, findsOneWidget);
        expect(
          h.shows(
            'A note called “Lisbon” already exists',
            under: h.renameError,
          ),
          isTrue,
        );
        expect(h.shows('esc puts back “Trip to Lisbon”'), isTrue);
        final error = tester.getRect(h.renameError);
        final central = h.rectOf('c');
        expect(error.top, greaterThan(central.bottom), reason: 'under it');
        expect(error.center.dx, closeTo(central.center.dx, 1.5));
        expect(h.editField, findsOneWidget, reason: 'still in edit mode');
        expect(h.fieldText, 'Lisbon');
        expect(h.cliUpdates, hasLength(1));

        await h.press(_escape);

        expect(h.renameError, findsNothing);
        expect(h.editField, findsNothing);
        expect(h.textOf('c'), lisbonTitle);
        expect(h.editorState.title, lisbonTitle);
        await h.fireDebounce();
        expect(h.cliUpdates, hasLength(1), reason: '0 further writes');
        expect(h.db.getNote(h.noteId)!.title, lisbonTitle);
      },
    );

    testWidgets(
      'a server title error shows the server message inline under the central node',
      (tester) async {
        final h = await pumpMindMap(tester);
        _refuseTitles(h);
        await _editCentral(h);
        await h.type('Lisbon | trip');

        await h.press(_enter);

        expect(h.renameError, findsOneWidget);
        expect(h.shows(_forbidden, under: h.renameError), isTrue);
        expect(h.shows('update failed', under: h.renameError), isFalse);
        expect(h.editField, findsOneWidget);
        expect(h.db.getNote(h.noteId)!.title, lisbonTitle);
      },
    );

    testWidgets(
      'Tab on the central node adds the first child only after the rename succeeds',
      (tester) async {
        final h = await pumpMindMap(tester);
        _refuseTitles(h);
        final count = h.nodeCount;
        await _editCentral(h);
        await h.type('Lisbon');

        await h.press(_tab);
        expect(h.renameError, findsOneWidget);
        expect(h.nodeCount, count, reason: 'no child while refused');
        expect(h.fieldText, 'Lisbon');

        await h.type('Lisbon trip');
        await h.press(_tab);
        expect(h.renameError, findsNothing);
        expect(h.textOf('c'), 'Lisbon trip');
        expect(h.nodeCount, count + 1);
        expect(h.editingKey, '5', reason: 'a new main branch in edit mode');
        expect(h.fieldText, '');
      },
    );

    testWidgets('Esc on a changed central title with no error renames', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await _editCentral(h);
      await h.type('Lisbon trip');

      await h.press(_escape);

      expect(h.cliUpdates.where((c) => c.title == 'Lisbon trip'), hasLength(1));
      expect(h.textOf('c'), 'Lisbon trip');
      expect(h.editField, findsNothing);
    });
  });

  group('AC24 empty titles and no suggestions (R14)', () {
    testWidgets(
      'committing an empty central title restores the previous title with no writes and typing two brackets opens no suggestions',
      (tester) async {
        final h = await pumpMindMap(tester);
        await _editCentral(h);

        await h.type('Lisbon [[');
        expect(
          find.byKey(const Key('wikilink-popover')),
          findsNothing,
          reason: 'no [[ suggestion popover on the central node',
        );
        expect(find.byType(WikilinkAutocomplete), findsNothing);
        expect(find.byKey(const Key('wikilink-popover-create')), findsNothing);
        expect(h.fieldText, 'Lisbon [[');

        await h.type('');
        await h.press(_enter);

        expect(h.editField, findsNothing);
        expect(h.textOf('c'), lisbonTitle);
        expect(h.editorState.title, lisbonTitle);
        await h.fireDebounce();
        expect(h.cliUpdates, isEmpty, reason: '0 writes');
      },
    );

    testWidgets('committing an unchanged central title sends nothing', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await _editCentral(h);

      await h.press(_enter);

      expect(h.editField, findsNothing);
      await h.fireDebounce();
      expect(h.cliUpdates, isEmpty);
      expect(h.textOf('c'), lisbonTitle);
    });
  });

  group('review r1 central rename leaving the field (R14, D3-02)', () {
    testWidgets(
      'a central title typed and left by Command 2 is sent as a rename',
      (tester) async {
        final h = await pumpMindMap(tester);
        await _editCentral(h);
        await h.type('Lisbon trip');
        expect(h.cliUpdates, isEmpty);

        await h.shortcut(2);
        await h.fireDebounce();

        expect(h.view, findsNothing, reason: 'the map view was left');
        final renames = [
          for (final c in h.cliUpdates)
            if (c.title == 'Lisbon trip') c,
        ];
        expect(renames, hasLength(1), reason: 'the typed title is not lost');
        expect(h.db.getNote(h.noteId)!.title, 'Lisbon trip');
      },
    );

    testWidgets(
      'a central title typed and left by switching to another note tab is sent as a rename of the map note',
      (tester) async {
        final h = await pumpMindMap(tester);
        await _editCentral(h);
        await h.type('Lisbon trip');
        expect(h.cliUpdates, isEmpty);

        await h.openTab(const NoteTab(mindMapPumpTextId));
        await h.fireDebounce();

        expect(h.view, findsNothing, reason: 'the map view was left');
        expect(h.editorState.title, 'Packing list', reason: 'another note');
        expect(
          h.cliUpdates.where((c) => c.title == 'Lisbon trip'),
          hasLength(1),
        );
        expect(h.db.getNote(h.noteId)!.title, 'Lisbon trip');
      },
    );

    testWidgets(
      'a central title typed is sent as a rename when the editor already holds the note switched to as the view goes',
      (tester) async {
        final h = await pumpMindMap(tester);
        await _editCentral(h);
        await h.type('Lisbon trip');
        expect(h.cliUpdates, isEmpty);

        // The tab switch has loaded the other note before the view goes.
        h.editor.loadNote(h.db.getNote(mindMapPumpTextId));
        await h.openTab(const NoteTab(mindMapPumpTextId));
        await h.fireDebounce();

        expect(h.view, findsNothing, reason: 'the map view was left');
        expect(h.editorState.title, 'Packing list', reason: 'another note');
        final renames = [
          for (final c in h.cliUpdates)
            if (c.title == 'Lisbon trip') c,
        ];
        expect(renames, hasLength(1), reason: 'the typed title is not lost');
        expect(h.db.getNote(h.noteId)!.title, 'Lisbon trip');
        expect(
          h.db.getNote(mindMapPumpTextId)!.title,
          'Packing list',
          reason: 'the note switched to is not renamed',
        );
      },
    );

    testWidgets('a central title left unchanged by Command 2 sends nothing', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await _editCentral(h);

      await h.shortcut(2);
      await h.fireDebounce();

      expect(h.cliUpdates, isEmpty);
      expect(h.db.getNote(h.noteId)!.title, lisbonTitle);
    });

    testWidgets(
      'clicking another node commits the central rename and that node stays selected',
      (tester) async {
        final h = await pumpMindMap(tester);
        await _editCentral(h);
        await h.type('Lisbon trip');

        await h.tapNode('3.0');

        expect(
          h.cliUpdates.where((c) => c.title == 'Lisbon trip'),
          hasLength(1),
        );
        expect(h.textOf('c'), 'Lisbon trip');
        expect(h.editField, findsNothing);
        expect(h.selectedKey, '3.0');
        expect(h.renameError, findsNothing);
      },
    );

    testWidgets(
      'a refusal after a click on another node keeps the field in edit mode and the map answers to its keys afterwards',
      (tester) async {
        final h = await pumpMindMap(tester);
        _refuseTitles(h);
        final count = h.nodeCount;
        await _editCentral(h);
        await h.type('Lisbon');

        await h.tapNode('3.0');

        expect(h.renameError, findsOneWidget);
        expect(h.shows('A note called “Lisbon” already exists'), isTrue);
        expect(h.editField, findsOneWidget, reason: 'still in edit mode');
        expect(h.fieldFocused, isTrue, reason: 'the field has the focus back');
        expect(h.fieldText, 'Lisbon');
        expect(h.nodeCount, count);

        await h.press(_escape);

        expect(h.editField, findsNothing);
        expect(h.renameError, findsNothing);
        expect(h.textOf('c'), lisbonTitle);
        expect(h.db.getNote(h.noteId)!.title, lisbonTitle);
        await h.fireDebounce();
        expect(h.cliUpdates, hasLength(1), reason: 'no further writes');

        // The map's keys work again, and a right-click opens the menu.
        await h.select('3.0');
        await h.press(_tab);
        expect(h.editingKey, '3.0.0');
        await h.press(_escape);
        await h.rightClick('3.1');
        expect(h.nodeMenu, findsOneWidget);
        expect(h.selectedKey, '3.1');
      },
    );

    testWidgets(
      'in a read-only vault the central node cannot be renamed and a key or double click does nothing',
      (tester) async {
        final h = await pumpMindMap(tester, canWrite: false);
        await h.select('c');

        await h.press(_enter, wi360Meta);
        expect(h.editField, findsNothing);
        await h.press(LogicalKeyboardKey.keyX);
        expect(h.editField, findsNothing);
        await h.doubleClick('c');
        expect(h.editField, findsNothing);
        expect(h.ms.editing, isNull);
        expect(h.textOf('c'), lisbonTitle);
        await h.fireDebounce();
        expect(h.cliUpdates, isEmpty);
        expect(h.db.getNote(h.noteId)!.title, lisbonTitle);
      },
    );

    testWidgets(
      'on a server without mind map support the central node cannot be renamed',
      (tester) async {
        final h = await pumpMindMap(
          tester,
          overrides: [mindMapSupportProvider.overrideWithValue(false)],
        );
        await h.select('c');

        await h.press(_enter, wi360Meta);

        expect(h.editField, findsNothing);
        expect(h.ms.editing, isNull);
        await h.fireDebounce();
        expect(h.cliUpdates, isEmpty);
        expect(h.db.getNote(h.noteId)!.title, lisbonTitle);
      },
    );
  });
}
