// WI #360 (A6, Spec #349 R7, R26, R27, R28, L10, L21; boards D2, FA3, FA4):
// the edit field (Key `mind-map-edit-field`), a single-line field over the
// edited node's card. Editing starts with a double-click, Command Return or
// a printable character on the selected node; Return and Esc end it and
// keep the text, Tab ends it and adds a child; while editing the key map is
// off. Board D1's map through A5's pump (see mind_map_key_map_test.dart).
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mind_map_keyboard_rig.dart';
import '../../support/mind_map_pump.dart';

const _enter = LogicalKeyboardKey.enter;
const _tab = LogicalKeyboardKey.tab;
const _escape = LogicalKeyboardKey.escape;

const _hint = 'editing · return or esc ends · tab adds a child';

void main() {
  holdFontFetches();

  group('AC6 starting an edit (R26, L21)', () {
    testWidgets(
      'double-clicking a node opens the edit field holding its text',
      (tester) async {
        final h = await pumpMindMap(tester);

        await h.doubleClick('3.0');

        expect(h.editField, findsOneWidget);
        expect(h.fieldText, 'Tram 28');
        expect(h.editingKey, '3.0');
        expect(h.ms.editing!.isNew, isFalse);
        expect(h.fieldFocused, isTrue);
        expect(
          h.fieldSelection,
          const TextSelection.collapsed(offset: 7),
          reason: 'the caret at the end of the text',
        );
      },
    );

    testWidgets('Command Return opens the edit field on the selected node', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await h.select('3.1');
      expect(h.editField, findsNothing);

      await h.press(_enter, wi360Meta);

      expect(h.editField, findsOneWidget);
      expect(h.fieldText, 'Belém Tower');
      expect(h.editingKey, '3.1');
      expect(h.fieldFocused, isTrue);
      expect(h.nodeCount, 23, reason: 'no node added');
    });

    testWidgets(
      'typing x on the selected Tram 28 replaces its text and after Return one Command Z restores it',
      (tester) async {
        final h = await pumpMindMap(tester);
        await h.select('3.0');

        // A modifier chord is not typing.
        await h.press(LogicalKeyboardKey.keyX, wi360Meta);
        await h.press(LogicalKeyboardKey.keyX, const Wi360Mods(control: true));
        expect(h.ms.editing, isNull, reason: 'no edit from a chord');
        expect(h.textOf('3.0'), 'Tram 28');

        await h.press(LogicalKeyboardKey.keyX);
        expect(h.editingKey, '3.0');
        expect(h.fieldText, 'x');
        expect(h.textOf('3.0'), 'x');
        expect(h.fieldFocused, isTrue);

        await h.press(_enter);
        expect(h.ms.editing, isNull);
        expect(h.textOf('3.0'), 'x');
        expect(h.selectedKey, '3.0');

        await h.press(LogicalKeyboardKey.keyZ, wi360Meta);
        expect(h.textOf('3.0'), 'Tram 28', reason: 'one undo step');
        expect(h.body, lisbonBody(ginjinha: false));
      },
    );

    testWidgets('the edit field lies over the edited card and follows a pan', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await h.select('3.1');
      await h.press(_enter, wi360Meta);

      expect(h.editField, findsOneWidget);
      final card = h.rectOf('3.1');
      final field = tester.getRect(h.editField);
      expect(field.center.dx, closeTo(card.center.dx, 4));
      expect(field.center.dy, closeTo(card.center.dy, 4));
      expect(card.inflate(4).contains(field.topLeft), isTrue);
      expect(card.inflate(4).contains(field.bottomRight), isTrue);

      final from = card.center;
      await h.panSoThat(from, from + const Offset(40, 30));
      final moved = tester.getRect(h.editField);
      expect(moved.left - field.left, closeTo(40, 0.5));
      expect(moved.top - field.top, closeTo(30, 0.5));
      expect(h.editingKey, '3.1', reason: 'a pan keeps the edit');
    });
  });

  group('AC7 type Return Return type (R27, L10)', () {
    testWidgets(
      'type Beach Return Return type Food Return gives the sibling items Beach and Food with Food selected',
      (tester) async {
        final h = await pumpMindMap(tester);
        await h.select('0.1');
        await h.press(_tab);
        expect(h.editingKey, '0.1.0');

        await h.type('Beach');
        await h.press(_enter);
        expect(h.ms.editing, isNull, reason: 'Return ends the edit');
        expect(h.selectedKey, '0.1.0');
        await h.press(_enter);
        expect(h.editingKey, '0.1.1', reason: 'Return adds a sibling');
        await h.type('Food');
        await h.press(_enter);

        expect(h.textOf('0.1.0'), 'Beach');
        expect(h.textOf('0.1.1'), 'Food');
        expect(h.selectedKey, '0.1.1');
        expect(h.ms.editing, isNull);
        expect(h.editField, findsNothing);
        final lines = h.body.split('\n');
        final beach = lines.indexWhere((l) => l.trim() == '- Beach');
        expect(beach, greaterThan(0));
        expect(lines[beach + 1].trim(), '- Food');
        expect(
          lines[beach + 1].indexOf('-'),
          lines[beach].indexOf('-'),
          reason: 'siblings',
        );
        expect(lines[beach - 1].trim(), '- Metro from airport');
        expect(
          lines[beach].indexOf('-'),
          greaterThan(lines[beach - 1].indexOf('-')),
          reason: 'children of Metro from airport',
        );
      },
    );
  });

  group('AC8 Tab and Esc while editing (R27)', () {
    testWidgets(
      'Tab while editing ends the edit and puts a new child in edit mode',
      (tester) async {
        final h = await pumpMindMap(tester);
        await h.select('3.1');
        await h.press(_enter, wi360Meta);
        await h.type('Belém Tower at dusk');

        await h.press(_tab);

        expect(h.textOf('3.1'), 'Belém Tower at dusk');
        expect(h.editingKey, '3.1.0');
        expect(h.ms.editing!.isNew, isTrue);
        expect(h.textOf('3.1.0'), '');
        expect(h.fieldText, '');
        expect(h.fieldFocused, isTrue);
      },
    );

    testWidgets('Esc while editing keeps the typed text and the selection', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await h.select('3.1');
      await h.press(_enter, wi360Meta);
      await h.type('Belém Tower at dusk');

      await h.press(_escape);

      expect(h.ms.editing, isNull);
      expect(h.editField, findsNothing);
      expect(h.textOf('3.1'), 'Belém Tower at dusk');
      expect(h.selectedKey, '3.1');
      expect(h.body, contains('  - Belém Tower at dusk\n'));
    });

    testWidgets('Return and Esc on a new empty node remove it (R28)', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      final count = h.nodeCount;
      await h.select('3.1');

      await h.press(_tab);
      expect(h.nodeCount, count + 1);
      await h.press(_escape);
      expect(h.nodeCount, count);
      expect(h.selectedKey, '3.1');

      await h.press(_enter);
      expect(h.nodeCount, count + 1);
      await h.press(_enter);
      expect(h.nodeCount, count);
      expect(h.body, lisbonBody(ginjinha: false));
    });
  });

  group('AC9 pasted newlines (R7)', () {
    testWidgets('pasting one newline two into the field gives one two', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await h.select('3.0');
      await h.press(_enter, wi360Meta);

      await h.type('one\ntwo');

      expect(h.fieldText, 'one two');
      expect(h.ms.editing!.text, 'one two');
      await h.press(_enter);
      expect(h.textOf('3.0'), 'one two');
      expect(h.body, contains('  - one two\n'));
      expect(h.body, isNot(contains('one\ntwo')));
    });

    testWidgets('a paste with a CRLF and a trailing newline gives spaces', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await h.select('3.0');
      await h.press(_enter, wi360Meta);

      await h.type('one\r\ntwo\nthree');

      expect(h.fieldText, isNot(contains('\n')));
      expect(h.fieldText, isNot(contains('\r')));
      expect(h.fieldText, startsWith('one'));
      expect(h.fieldText.replaceAll(RegExp(' +'), ' '), 'one two three');
    });
  });

  group('AC10 keys while editing (R26, D2)', () {
    testWidgets(
      'while editing Backspace removes a character and Left moves the caret and the status bar shows the editing hint',
      (tester) async {
        final h = await pumpMindMap(tester);
        final count = h.nodeCount;
        await h.select('3.0');
        expect(h.shows(_hint, under: h.statusBar), isFalse);

        await h.press(_enter, wi360Meta);
        expect(h.fieldText, 'Tram 28');
        expect(h.shows('editing·mindmap', under: h.statusBar), isTrue);
        expect(h.shows(_hint, under: h.statusBar), isTrue);

        await h.press(LogicalKeyboardKey.backspace);
        expect(h.fieldText, 'Tram 2');
        expect(h.textOf('3.0'), 'Tram 2', reason: 'the node remains');
        expect(h.nodeCount, count);
        expect(h.editingKey, '3.0');

        await h.press(LogicalKeyboardKey.arrowLeft);
        expect(h.fieldSelection, const TextSelection.collapsed(offset: 5));
        expect(h.selectedKey, '3.0', reason: 'the arrow moved the caret');
        expect(h.editingKey, '3.0');

        await h.press(LogicalKeyboardKey.arrowUp);
        await h.press(LogicalKeyboardKey.arrowDown);
        expect(h.selectedKey, '3.0');
        expect(h.editingKey, '3.0');

        await h.press(_enter);
        expect(h.shows(_hint, under: h.statusBar), isFalse);
        expect(h.textOf('3.0'), 'Tram 2');
      },
    );
  });
}
