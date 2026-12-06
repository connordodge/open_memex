// WI #360 (A6, Spec #349 R7, R26, R27, R28, L10, L21; boards D2, FA3, FA4):
// the edit field (Key `mind-map-edit-field`), a single-line field over the
// edited node's card. Editing starts with a double-click, Command Return or
// a printable character on the selected node; Return and Esc end it and
// keep the text, Tab ends it and adds a child; while editing the key map is
// off. Board D1's map through A5's pump (see mind_map_key_map_test.dart).
import 'package:flutter/gestures.dart';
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

  group('AC6 which clicks make a double-click (D14, review r1)', () {
    Future<void> twoClicks(
      MindMapHarness h,
      String first,
      String second,
      Duration between,
    ) async {
      await h.tester.tapAt(
        h.tester.getCenter(h.node(first)),
        kind: PointerDeviceKind.mouse,
      );
      await h.tester.pump(between);
      await h.tester.tapAt(
        h.tester.getCenter(h.node(second)),
        kind: PointerDeviceKind.mouse,
      );
      await h.settle();
    }

    testWidgets(
      'two clicks on a node within the double-click time open the edit field',
      (tester) async {
        final h = await pumpMindMap(tester);
        await twoClicks(h, '3.0', '3.0', const Duration(milliseconds: 200));
        expect(h.editingKey, '3.0');
      },
    );

    testWidgets('two slow clicks on a node only select it', (tester) async {
      final h = await pumpMindMap(tester);
      await twoClicks(h, '3.0', '3.0', const Duration(milliseconds: 600));
      expect(h.editField, findsNothing);
      expect(h.ms.editing, isNull);
      expect(h.selectedKey, '3.0');
    });

    testWidgets('two quick clicks on two nodes only select the second', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await twoClicks(h, '3.0', '3.1', const Duration(milliseconds: 100));
      expect(h.editField, findsNothing);
      expect(h.selectedKey, '3.1');
    });
  });

  group(
    'AC6 a click on another node ends the edit and selects it (R17, review r2)',
    () {
      testWidgets(
        'clicking the second of two siblings with the same text while a new empty sibling is edited selects that one',
        (tester) async {
          final h = await pumpMindMap(
            tester,
            body: '- Buy\n- Buy\n  - Detail\n- Other\n',
          );
          await h.select('0');
          await h.press(_enter);
          expect(h.editingKey, '1');
          expect(h.textOf('2.0'), 'Detail');

          await h.tapNode('2');

          expect(h.ms.editing, isNull);
          expect(h.selectedKey, '1', reason: 'the second Buy, not the first');
          expect(h.textOf('1.0'), 'Detail');
          expect(h.nodeCount, 4, reason: 'the empty node is gone');
        },
      );

      testWidgets(
        'clicking a node below a new empty parent while it is edited selects that node moved up',
        (tester) async {
          final h = await pumpMindMap(tester, body: '- A\n  - B\n- C\n');
          await h.select('0.0');
          await h.press(_tab, wi360Alt);
          expect(h.editingKey, '0.0');

          await h.tapNode('0.0.0');

          expect(h.ms.editing, isNull);
          expect(h.selectedKey, '0.0');
          expect(h.textOf('0.0'), 'B');
        },
      );
    },
  );

  group('AC10 held keys in the field (D13, review r1)', () {
    testWidgets(
      'a held Backspace in the edit field removes a character per repeat and changes nothing on the map',
      (tester) async {
        final h = await pumpMindMap(tester);
        final count = h.nodeCount;
        await h.select('3.0');
        await h.press(_enter, wi360Meta);
        expect(h.fieldText, 'Tram 28');

        await h.hold(LogicalKeyboardKey.backspace, repeats: 2);

        expect(h.fieldText, 'Tram', reason: 'the press and 2 repeats');
        expect(h.editingKey, '3.0');
        expect(h.nodeCount, count, reason: 'no branch deleted');
        expect(h.textOf('3.0'), 'Tram');
      },
    );

    testWidgets(
      'Delete and the arrows in the edit field move the text and never the selection',
      (tester) async {
        final h = await pumpMindMap(tester);
        final count = h.nodeCount;
        await h.select('3.0');
        await h.press(_enter, wi360Meta);

        await h.press(LogicalKeyboardKey.arrowLeft);
        await h.press(LogicalKeyboardKey.delete);
        expect(h.fieldText, 'Tram 2');
        for (final k in [
          LogicalKeyboardKey.arrowRight,
          LogicalKeyboardKey.arrowUp,
          LogicalKeyboardKey.arrowDown,
        ]) {
          await h.press(k);
        }
        expect(h.editingKey, '3.0');
        expect(h.selectedKey, '3.0');
        expect(h.nodeCount, count);
        await h.press(LogicalKeyboardKey.period, wi360Alt);
        await h.press(LogicalKeyboardKey.keyT, wi360MetaShift);
        expect(h.editingKey, '3.0', reason: 'map keys are off while editing');
      },
    );
  });
}
