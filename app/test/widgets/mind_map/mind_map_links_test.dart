// WI #362 (A8, Spec #349 R14, R30, R44, L25, TD13; D13): links on the
// desktop map. While a node is edited, typing `[[` shows the editor's own
// `[[` list (`wikilink-popover`) under the field and choosing a note writes
// `[[Title]]` into the field. ⌘L (through A6's key map extension point) and
// the node menu's `Link…` open the note picker (`mind-map-link-picker`)
// prefilled with the node text; choosing note T runs A2's `Link`, one undo
// step and one save. Neither works on the central node, and ⌘L and `Link…`
// do nothing on text holding `[` or `]` (A2 no-op, shown disabled). Seams:
// `wi362_links_rig.dart`. Invented note text only.
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/mind_map_support.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/editor_access_doubles.dart';
import '../../support/fake_memex_cli.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/footer_cli_fakes.dart';
import '../../support/mind_map_keyboard_rig.dart';
import '../../support/mind_map_pump.dart';
import '../../support/wi362_links_rig.dart';

const _l = LogicalKeyboardKey.keyL;
const _z = LogicalKeyboardKey.keyZ;
const _enter = LogicalKeyboardKey.enter;
const _escape = LogicalKeyboardKey.escape;
const _down = LogicalKeyboardKey.arrowDown;

/// Keys: c, 0 Where to stay, 0.0 lisbon stays, 0.1 where we sleep, 0.2 Room
/// [2] by the window, 1 Eat & drink, 1.0 Ginjinha in Rossio.
const _body =
    '- Where to stay\n'
    '  - lisbon stays\n'
    '  - where we sleep\n'
    '  - Room [2] by the window\n'
    '- Eat & drink\n'
    '  - Ginjinha in Rossio\n';

String _with(String line, String replacement) {
  expect(_body, contains(line));
  return _body.replaceFirst(line, replacement);
}

/// The picker's create row.
Finder _createRow(MindMapHarness h) => h.byKey('mind-map-link-picker-create');

/// Opens the picker on node [key] and types [query] into it.
Future<void> _typeInPicker(MindMapHarness h, String key, String query) async {
  await h.select(key);
  await h.press(_l, wi360Meta);
  expect(h.linkPicker, findsOneWidget);
  await h.tester.enterText(_pickerEditable(h), query);
  await h.settle();
}

/// The EditableText of the picker's query field.
Finder _pickerEditable(MindMapHarness h) => find.descendant(
  of: h.pickerField,
  matching: find.byType(EditableText),
  matchRoot: true,
);

void main() {
  holdFontFetches();

  group('AC1 AC2 the [[ list while editing (R14, R44)', () {
    testWidgets(
      'typing [[Lis in the edit field lists Lisbon stays and choosing it writes the link',
      (tester) async {
        final h = await wi362Pump(tester, body: _body);
        final saved = h.updates.length;
        await h.doubleClick('0.1');
        expect(h.editingKey, '0.1');

        await h.type('[[Lis');

        expect(h.wikilinkPopover, findsOneWidget);
        expect(h.popoverRow('Lisbon stays'), findsOneWidget);
        // The list sits under the field.
        final field = tester.getRect(h.editField);
        final list = tester.getRect(h.wikilinkPopover);
        expect(list.top, greaterThanOrEqualTo(field.bottom - 1));

        await h.click(h.popoverRow('Lisbon stays'));

        expect(h.wikilinkPopover, findsNothing);
        expect(h.editField, findsOneWidget, reason: 'still editing');
        expect(h.editingKey, '0.1');
        expect(h.fieldText, '[[Lisbon stays]]');
        expect(h.fieldFocused, isTrue, reason: 'the field keeps the focus');
        expect(
          h.fieldSelection,
          const TextSelection.collapsed(offset: 16),
          reason: 'the caret after the link',
        );

        await h.press(_enter);
        expect(h.ms.editing, isNull);
        expect(h.textOf('0.1'), '[[Lisbon stays]]');
        expect(h.body, _with('  - where we sleep\n', '  - [[Lisbon stays]]\n'));
        await h.fireDebounce();
        expect(h.updates.length - saved, 1);
        expect(h.adds, isEmpty, reason: 'no note created');
      },
    );

    testWidgets(
      'Return in the open list chooses the highlighted note and a second Return ends the edit',
      (tester) async {
        final h = await wi362Pump(tester, body: _body);
        await h.doubleClick('1.0');
        await h.type('Ginjinha [[Casa Alf');
        expect(h.popoverRow('Casa Alfama'), findsOneWidget);

        await h.press(_enter);
        expect(h.wikilinkPopover, findsNothing);
        expect(h.editingKey, '1.0', reason: 'Return chose, it did not end');
        expect(h.fieldText, 'Ginjinha [[Casa Alfama]]');
        expect(h.fieldFocused, isTrue);

        await h.press(_enter);
        expect(h.ms.editing, isNull);
        expect(h.textOf('1.0'), 'Ginjinha [[Casa Alfama]]');
      },
    );

    testWidgets(
      'Esc in the open list closes it and keeps editing and a second Esc ends the edit',
      (tester) async {
        final h = await wi362Pump(tester, body: _body);
        await h.doubleClick('1.0');
        await h.type('[[Lis');
        expect(h.wikilinkPopover, findsOneWidget);
        await h.press(_down);
        expect(h.editingKey, '1.0', reason: 'Down moved in the list');

        await h.press(_escape);
        expect(h.wikilinkPopover, findsNothing);
        expect(h.editingKey, '1.0', reason: 'Esc closed the list only');
        expect(h.fieldText, '[[Lis');
        expect(h.fieldFocused, isTrue);

        await h.press(_escape);
        expect(h.ms.editing, isNull);
        expect(h.textOf('1.0'), '[[Lis');
      },
    );

    testWidgets(
      'typing [[ in the central node field shows no list while a node field does',
      (tester) async {
        final h = await wi362Pump(tester, body: _body);
        await h.doubleClick('c');
        expect(h.editField, findsOneWidget, reason: 'renaming the note');

        await h.type('Trip to Lisbon [[');
        expect(h.wikilinkPopover, findsNothing);
        await h.type('Trip to Lisbon [[Lis');
        expect(h.wikilinkPopover, findsNothing);
        await h.type(lisbonTitle);
        await h.press(_escape);
        expect(h.editField, findsNothing);
        expect(h.textOf('c'), lisbonTitle);

        // A node's field lists notes for the same keys.
        await h.doubleClick('0.1');
        await h.type('[[');
        expect(h.wikilinkPopover, findsOneWidget);
      },
    );
  });

  group('AC3 AC4 the link picker (R44, L25, TD13)', () {
    testWidgets(
      'Command L on lisbon stays opens the picker prefilled and choosing Lisbon stays writes one link step',
      (tester) async {
        final h = await wi362Pump(tester, body: _body);
        final saved = h.updates.length;
        await h.select('0.0');
        expect(h.linkPicker, findsNothing);

        await h.press(_l, wi360Meta);

        expect(h.linkPicker, findsOneWidget);
        expect(h.pickerText, 'lisbon stays');
        expect(h.pickerRow('Lisbon stays'), findsOneWidget);
        expect(h.body, _body, reason: 'opening writes nothing');

        await h.click(h.pickerRow('Lisbon stays'));

        expect(h.linkPicker, findsNothing);
        expect(h.textOf('0.0'), '[[Lisbon stays]]');
        expect(h.body, _with('  - lisbon stays\n', '  - [[Lisbon stays]]\n'));
        expect(h.selectedKey, '0.0');
        expect(h.ms.undoLabel, 'Link “lisbon stays”');
        await h.fireDebounce();
        expect(h.updates.length - saved, 1);
        expect(h.notes.updateBodies.last, h.body);

        // One undo step, from the keyboard on the map.
        await h.press(_z, wi360Meta);
        expect(h.body, _body);
        expect(h.ms.canUndo, isFalse, reason: 'it was one step');
      },
    );

    testWidgets(
      'Command L on where we sleep choosing Lisbon stays writes the link with the node text shown',
      (tester) async {
        final h = await wi362Pump(tester, body: _body);
        final saved = h.updates.length;
        await h.select('0.1');
        await h.press(_l, wi360Meta);
        expect(h.linkPicker, findsOneWidget);
        expect(h.pickerText, 'where we sleep');

        await tester.enterText(_pickerEditable(h), 'Lisbon');
        await h.settle();
        expect(h.pickerRow('Lisbon stays'), findsOneWidget);
        await h.click(h.pickerRow('Lisbon stays'));

        expect(h.linkPicker, findsNothing);
        expect(
          h.body,
          _with(
            '  - where we sleep\n',
            '  - [[Lisbon stays|where we sleep]]\n',
          ),
        );
        expect(h.ms.undoLabel, 'Link “where we sleep”');
        await h.fireDebounce();
        expect(h.updates.length - saved, 1);
      },
    );

    testWidgets('Return in the picker chooses the first note listed', (
      tester,
    ) async {
      final h = await wi362Pump(tester, body: _body);
      await h.select('0.0');
      await h.press(_l, wi360Meta);
      expect(h.pickerRow('Lisbon stays'), findsOneWidget);

      await h.press(_enter);

      expect(h.linkPicker, findsNothing);
      expect(h.textOf('0.0'), '[[Lisbon stays]]');
    });
  });

  group('AC5 AC6 closing the picker, the central node and the menu row', () {
    testWidgets('Esc in the picker closes it with no write', (tester) async {
      final h = await wi362Pump(tester, body: _body);
      final saved = h.updates.length;
      await h.select('0.0');
      await h.press(_l, wi360Meta);
      expect(h.linkPicker, findsOneWidget);

      await h.press(_escape);

      expect(h.linkPicker, findsNothing);
      expect(h.body, _body);
      expect(h.selectedKey, '0.0');
      expect(h.ms.canUndo, isFalse);
      await h.fireDebounce();
      expect(h.updates.length - saved, 0);
    });

    testWidgets(
      'Command L with the central node selected opens nothing and its Link row is disabled',
      (tester) async {
        final h = await wi362Pump(tester, body: _body);
        await h.select('c');
        expect(h.selectedKey, 'c');

        await h.press(_l, wi360Meta);
        expect(h.linkPicker, findsNothing);
        expect(h.body, _body);

        await h.rightClick('c');
        expect(h.menuRowColor('Link…'), OmColors.fg3);
        await tester.tap(h.menuRow('Link…'), kind: PointerDeviceKind.mouse);
        await h.settle();
        expect(h.linkPicker, findsNothing);
        expect(h.body, _body);

        // The same key on a node opens the picker.
        await h.press(_escape);
        await h.select('0.0');
        await h.press(_l, wi360Meta);
        expect(h.linkPicker, findsOneWidget);
      },
    );

    testWidgets(
      'the node menu Link row opens the same picker prefilled with the node text',
      (tester) async {
        final h = await wi362Pump(tester, body: _body);
        final saved = h.updates.length;
        await h.rightClick('0.0');
        expect(h.menuRowColor('Link…'), OmColors.fg0, reason: 'enabled');

        await tester.tap(h.menuRow('Link…'), kind: PointerDeviceKind.mouse);
        await h.settle();

        expect(h.nodeMenu, findsNothing);
        expect(h.linkPicker, findsOneWidget);
        expect(h.pickerText, 'lisbon stays');
        await h.click(h.pickerRow('Lisbon stays'));
        expect(h.body, _with('  - lisbon stays\n', '  - [[Lisbon stays]]\n'));
        await h.fireDebounce();
        expect(h.updates.length - saved, 1);
      },
    );

    testWidgets(
      'Command L and the Link row do nothing on text holding a bracket',
      (tester) async {
        final h = await wi362Pump(tester, body: _body);
        await h.select('0.2');

        await h.press(_l, wi360Meta);
        expect(h.linkPicker, findsNothing);

        await h.rightClick('0.2');
        expect(h.menuRowColor('Link…'), OmColors.fg3);
        expect(
          h.menuRowColor('Turn into note'),
          OmColors.fg3,
          reason: 'a link to [2] would not reach a note titled so',
        );
        await tester.tap(h.menuRow('Link…'), kind: PointerDeviceKind.mouse);
        await h.settle();
        expect(h.linkPicker, findsNothing);
        expect(h.body, _body);
        expect(h.ms.canUndo, isFalse, reason: 'no step');

        await h.press(_escape);
        await h.select('0.1');
        await h.press(_l, wi360Meta);
        expect(h.linkPicker, findsOneWidget, reason: 'the key works elsewhere');
      },
    );

    testWidgets('a held Command L opens one picker', (tester) async {
      final h = await wi362Pump(tester, body: _body);
      await h.select('0.0');
      await h.hold(_l, mods: wi360Meta, repeats: 3);
      expect(h.linkPicker, findsOneWidget);
      expect(h.pickerText, 'lisbon stays');
    });
  });

  group('AC3 the picker create row (R44, R46, D15)', () {
    testWidgets(
      'the picker create row adds one note with a heading body and links it in one undo step',
      (tester) async {
        final h = await wi362Pump(tester, body: _body);
        final saved = h.updates.length;
        await _typeInPicker(h, '0.1', 'Casa Nova');
        expect(h.pickerRow('Casa Nova'), findsNothing);
        expect(_createRow(h), findsOneWidget);
        expect(h.textUnder(_createRow(h)), contains('CasaNova'));

        await h.click(_createRow(h));

        expect(h.linkPicker, findsNothing);
        expect(h.adds, hasLength(1));
        final add = h.adds.single;
        expect(add.flag('title'), 'Casa Nova');
        expect(add.stdinBody, '# Casa Nova\n\n');
        expect(add.args, isNot(contains('--role')));
        expect(
          h.body,
          _with('  - where we sleep\n', '  - [[Casa Nova|where we sleep]]\n'),
        );
        expect(h.ms.undoLabel, 'Link “where we sleep”');
        await h.fireDebounce();
        expect(h.updates.length - saved, 1);
        expect(
          h.notes.writes.indexWhere((w) => w.startsWith('addNote:')),
          lessThan(
            h.notes.writes.indexWhere((w) => w.startsWith('updateNote:')),
          ),
          reason: 'the note first, then the map',
        );
        expect(h.linkChip('0.1'), findsOneWidget);

        // One undo step; the created note stays.
        await h.press(_z, wi360Meta);
        expect(h.body, _body);
        expect(h.ms.canUndo, isFalse, reason: 'it was one step');
        expect(h.deleteWrites, isEmpty);
        expect(h.db.getNote(createdPlainId)?.title, 'Casa Nova');

        // The busy flag is released: a second create works.
        h.cli.onAddCreates(h.db, plainId: '01J9TEXT0000000000000004362');
        await _typeInPicker(h, '1.0', 'Cafe Nova');
        await h.click(_createRow(h));
        expect(h.adds, hasLength(2));
        expect(
          h.body,
          _with(
            '  - Ginjinha in Rossio\n',
            '  - [[Cafe Nova|Ginjinha in Rossio]]\n',
          ),
        );
      },
    );

    testWidgets(
      'a refused picker create shows the title conflict and writes nothing then Turn into note still works',
      (tester) async {
        final h = await wi362Pump(tester, body: _body);
        h.cli.on(
          'add',
          (_) => FakeMemexCli.error(
            'title_conflict',
            'a note titled "Casa Nova" already exists',
          ),
        );
        final saved = h.updates.length;
        await _typeInPicker(h, '0.1', 'Casa Nova');

        await h.click(_createRow(h));

        expect(h.adds, hasLength(1), reason: 'the create was tried');
        expect(
          find.descendant(
            of: find.byType(SnackBar),
            matching: find.text(
              'A note called “Casa Nova” already exists',
              findRichText: true,
            ),
          ),
          findsOneWidget,
        );
        expect(h.body, _body);
        expect(h.ms.canUndo, isFalse);
        await h.fireDebounce();
        expect(h.updates.length - saved, 0);

        // The refusal released the busy flag.
        h.cli.onAddCreates(h.db);
        await h.menuAction('1.0', 'Turn into note');
        expect(h.adds, hasLength(2));
        expect(h.textOf('1.0'), '[[Ginjinha in Rossio]]');
      },
    );

    testWidgets(
      'on an unreachable vault the picker create shows the reach snackbar and leaves the body',
      (tester) async {
        final h = await wi362Pump(tester, body: _body);
        await _typeInPicker(h, '0.1', 'Casa Nova');
        h.notes.writeError = unreachableNas;

        await h.click(_createRow(h));

        expect(h.addWrites, hasLength(1), reason: 'the create was tried');
        expect(
          find.descendant(
            of: find.byType(SnackBar),
            matching: find.text(unreachableNasSnack, findRichText: true),
          ),
          findsOneWidget,
        );
        expect(h.body, _body);
        expect(h.ms.canUndo, isFalse);
      },
    );

    testWidgets(
      'a vault without mind map support creates no note from the picker',
      (tester) async {
        final h = await wi362Pump(
          tester,
          body: _body,
          overrides: [mindMapSupportProvider.overrideWithValue(false)],
        );
        await _typeInPicker(h, '0.1', 'Casa Nova');
        expect(_createRow(h), findsOneWidget);

        await h.click(_createRow(h));

        expect(h.adds, isEmpty);
        expect(h.addWrites, isEmpty);
        expect(h.body, _body);
        expect(h.ms.canUndo, isFalse);
      },
    );

    testWidgets(
      'the picker offers no create row for a typed title a link would not reach',
      (tester) async {
        final h = await wi362Pump(tester, body: _body);
        await _typeInPicker(h, '0.1', 'Casa Nova');
        expect(_createRow(h), findsOneWidget, reason: 'a plain title');

        for (final typed in [
          'Casa | Nova',
          'Casa ~ Nova',
          'Casa [Nova',
          'Casa Nova]',
        ]) {
          await h.tester.enterText(_pickerEditable(h), typed);
          await h.settle();
          expect(_createRow(h), findsNothing, reason: typed);
        }
        await h.tester.enterText(_pickerEditable(h), '   ');
        await h.settle();
        expect(_createRow(h), findsNothing, reason: 'blank');
        expect(h.adds, isEmpty);
      },
    );
  });
}
