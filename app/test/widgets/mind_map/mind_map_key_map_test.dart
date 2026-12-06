// WI #360 (A6, Spec #349 R28, R29, R36, R43, R47, R48, TD13, L25; rulings
// D11, D13): the map key map, platform-neutral Shortcuts/Actions in the
// map's focus scope, active while a node is selected and not edited.
//
// Board D1's map through A5's pump: Getting there 0 (Flights booked 0.0,
// Metro from airport 0.1), Where to stay 1 (Lisbon stays 1.0, [ ] Book by
// Friday 1.1), Eat & drink 2 (Pastéis de nata 2.0 with 2.0.0 and 2.0.1,
// Time Out Market 2.1) on the right; See 3 (Tram 28 3.0, Belém Tower 3.1,
// Miradouros 3.2 folded) and Day trips 4 (Sintra 4.0 with 4.0.0, Cascais
// 4.1) on the left. Keys go in as hardware key events.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mind_map_keyboard_rig.dart';
import '../../support/mind_map_pump.dart';

const _enter = LogicalKeyboardKey.enter;
const _tab = LogicalKeyboardKey.tab;
const _backspace = LogicalKeyboardKey.backspace;
const _delete = LogicalKeyboardKey.delete;
const _escape = LogicalKeyboardKey.escape;
const _period = LogicalKeyboardKey.period;
const _up = LogicalKeyboardKey.arrowUp;
const _down = LogicalKeyboardKey.arrowDown;
const _left = LogicalKeyboardKey.arrowLeft;
const _right = LogicalKeyboardKey.arrowRight;

final _d1Body = lisbonBody(ginjinha: false);

/// The stored `collapsed` paths of the last `mind_map` sent.
List<List<String>> _sentCollapsed(MindMapHarness h) {
  final sent = h.notes.updateMindMaps.last;
  expect(sent, isNotNull, reason: 'the update carries mind_map');
  final raw = (sent!['collapsed'] as List?) ?? const [];
  return [
    for (final p in raw) [for (final s in p as List) s as String],
  ];
}

/// Whether node [key] is drawn (has a box).
bool _shown(MindMapHarness h, String key) => h.nodeKeys.contains(key);

/// Asserts that a new empty node [key] is being edited in a focused, empty
/// edit field.
void _expectNewEditing(MindMapHarness h, String key) {
  expect(h.editingKey, key, reason: 'the new node is edited');
  expect(h.ms.editing!.isNew, isTrue);
  expect(h.textOf(key), '');
  expect(h.editField, findsOneWidget);
  expect(h.fieldText, '');
  expect(h.fieldFocused, isTrue, reason: 'the edit field has focus');
}

void main() {
  holdFontFetches();

  group('AC1 Return adds a sibling below (R29)', () {
    testWidgets(
      'Return on 0.1 adds a sibling below in edit mode and on the central node changes nothing',
      (tester) async {
        final h = await pumpMindMap(tester);
        final count = h.nodeCount;

        await h.select('c');
        await h.press(_enter);
        expect(h.nodeCount, count, reason: 'nothing on the central node');
        expect(h.ms.editing, isNull);
        expect(h.editField, findsNothing);
        expect(h.body, _d1Body);
        await h.fireDebounce();
        expect(h.updates, isEmpty, reason: '0 writes');

        await h.select('0.1');
        await h.press(_enter);
        expect(h.nodeCount, count + 1);
        expect(h.textOf('0.1'), 'Metro from airport');
        _expectNewEditing(h, '0.2');
      },
    );
  });

  group('AC2 the other add keys (R29)', () {
    testWidgets('Option Return adds a sibling above in edit mode', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await h.select('0.1');

      await h.press(_enter, wi360Alt);

      expect(h.textOf('0.0'), 'Flights booked');
      expect(h.textOf('0.2'), 'Metro from airport');
      _expectNewEditing(h, '0.1');
    });

    testWidgets('Shift Return adds a last main branch in edit mode', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await h.select('0.1');

      await h.press(_enter, wi360Shift);

      expect(h.ms.doc.central.children, hasLength(6));
      expect(h.textOf('4'), 'Day trips');
      _expectNewEditing(h, '5');
    });

    testWidgets(
      'Tab adds a last child in edit mode and on the central node a main branch',
      (tester) async {
        final h = await pumpMindMap(tester);
        await h.select('2.0');

        await h.press(_tab);
        expect(h.textOf('2.0.1'), 'Belém bakery');
        _expectNewEditing(h, '2.0.2');

        // Esc ends the edit; the empty node goes (R28).
        await h.press(_escape);
        expect(h.nodeAt('2.0.2'), isNull);

        await h.select('c');
        await h.press(_tab);
        expect(h.ms.doc.central.children, hasLength(6));
        _expectNewEditing(h, '5');
      },
    );
  });

  group('AC3 Option Tab adds a parent (R28, R29)', () {
    testWidgets(
      'Option Tab on 0.1 adds a new parent in edit mode and Return with it empty puts the branch back',
      (tester) async {
        final h = await pumpMindMap(tester);

        await h.select('0.1');
        await h.press(_tab, wi360Alt);
        expect(h.textOf('0.1.0'), 'Metro from airport');
        _expectNewEditing(h, '0.1');
        await h.press(_enter);
        expect(h.ms.editing, isNull);
        expect(h.textOf('0.1'), 'Metro from airport');
        expect(h.nodeAt('0.1.0'), isNull);
        expect(h.body, _d1Body, reason: 'back where it was');

        // A branch with a subtree comes back whole.
        await h.select('2.0');
        await h.press(_tab, wi360Alt);
        expect(h.textOf('2.0.0'), 'Pastéis de nata');
        expect(h.textOf('2.0.0.1'), 'Belém bakery');
        _expectNewEditing(h, '2.0');
        await h.press(_enter);
        expect(h.body, _d1Body);
        expect(h.textOf('2.0.1'), 'Belém bakery');

        await h.select('c');
        await h.press(_tab, wi360Alt);
        expect(h.ms.editing, isNull, reason: 'nothing on the central node');
        expect(h.editField, findsNothing);
        expect(h.body, _d1Body);
      },
    );
  });

  group('AC4 delete keys (R29)', () {
    testWidgets(
      'Backspace and Delete each delete the selected branch and select the sibling above',
      (tester) async {
        final h = await pumpMindMap(tester);
        final count = h.nodeCount;

        await h.select('0.1');
        await h.press(_backspace);
        expect(h.nodeAt('0.1'), isNull);
        expect(h.textOf('0.0'), 'Flights booked');
        expect(h.selectedKey, '0.0');
        expect(h.nodeCount, count - 1);

        await h.select('2.1');
        await h.press(_delete);
        expect(h.nodeAt('2.1'), isNull);
        expect(h.selectedKey, '2.0');
        expect(h.textOf('2.0.0'), 'Manteigaria', reason: 'its sibling stays');

        // A branch goes with its subtree.
        await h.select('4.0');
        await h.press(_backspace);
        expect(h.textOf('4.0'), 'Cascais');
        expect(h.body, isNot(contains('Pena Palace')));
      },
    );

    testWidgets(
      'Option Backspace keeps the children in place and the delete keys do nothing on the central node',
      (tester) async {
        final h = await pumpMindMap(tester);
        final count = h.nodeCount;

        await h.select('c');
        await h.press(_backspace);
        await h.press(_delete);
        await h.press(_backspace, wi360Alt);
        expect(h.nodeCount, count, reason: 'nothing on the central node');
        expect(h.body, _d1Body);
        expect(h.textOf('c'), lisbonTitle);

        await h.select('2.0');
        await h.press(_backspace, wi360Alt);
        expect(h.textOf('2.0'), 'Manteigaria');
        expect(h.textOf('2.1'), 'Belém bakery');
        expect(h.textOf('2.2'), 'Time Out Market');
        expect(h.body, isNot(contains('Pastéis de nata')));
        expect(h.nodeCount, count - 1);
      },
    );
  });

  group('AC5 arrow keys (R29)', () {
    testWidgets(
      'arrow keys move the selection on the D1 map and never onto a folded away node',
      (tester) async {
        final h = await pumpMindMap(tester);

        await h.select('3.2');
        await h.press(_down);
        expect(h.selectedKey, '4.0', reason: 'nearest below on the left');

        await h.select('c');
        await h.press(_right);
        expect(h.selectedKey, '0', reason: 'first right main branch');
        await h.press(_right);
        expect(h.selectedKey, '0.0', reason: 'into the first child');
        await h.press(_down);
        expect(h.selectedKey, '0.1', reason: 'next sibling');
        await h.press(_left);
        await h.press(_left);
        expect(h.selectedKey, 'c', reason: 'toward the central node');
        await h.press(_left);
        expect(h.selectedKey, '3', reason: 'first left main branch');
        await h.press(_left);
        expect(
          h.selectedKey,
          '3.0',
          reason: 'left goes into a child (mirrored)',
        );
        await h.press(_right);
        expect(
          h.selectedKey,
          '3',
          reason: 'right goes toward the central node',
        );

        await h.select('3.2');
        await h.press(_left);
        expect(h.selectedKey, '3.2', reason: 'its children are folded away');
        expect(h.ms.editing, isNull);
        expect(h.body, _d1Body, reason: 'arrows change nothing');
      },
    );
  });

  group('AC11 fold keys (R29)', () {
    testWidgets(
      'Option period folds then unfolds the selected node with one mind_map update each after the debounce',
      (tester) async {
        final h = await pumpMindMap(tester);
        await h.select('0');

        await h.press(_period, wi360Alt);
        expect(_shown(h, '0.0'), isFalse, reason: 'folded');
        await h.fireDebounce();
        expect(h.updates, hasLength(1));
        expect(_sentCollapsed(h), contains(equals(['Getting there'])));

        await h.press(_period, wi360Alt);
        expect(_shown(h, '0.0'), isTrue, reason: 'unfolded');
        await h.fireDebounce();
        expect(h.updates, hasLength(2));
        expect(_sentCollapsed(h), isNot(contains(equals(['Getting there']))));
        expect(h.body, _d1Body, reason: 'folding never changes the body');
      },
    );

    testWidgets(
      'Option period does nothing on a leaf and on the central node folds every main branch',
      (tester) async {
        final h = await pumpMindMap(tester);

        await h.select('0.0');
        await h.press(_period, wi360Alt);
        await h.fireDebounce();
        expect(h.updates, isEmpty, reason: 'a leaf does not fold');
        expect(h.nodeKeys, hasLength(20));

        await h.select('c');
        await h.press(_period, wi360Alt);
        expect(h.nodeKeys, ['c'], reason: 'every main branch folded away');
        await h.fireDebounce();
        expect(h.updates, hasLength(1));
      },
    );

    testWidgets('Option Command period folds every sibling with children', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);

      await h.select('0');
      await h.press(_period, wi360MetaAlt);
      expect(h.nodeKeys, ['0', '1', '2', '3', '4', 'c']);

      await h.select('2');
      await h.press(_period, wi360MetaAlt);
      expect(_shown(h, '2.0'), isTrue, reason: 'unfolded again');

      await h.select('2.0');
      await h.press(_period, wi360MetaAlt);
      expect(_shown(h, '2.0.0'), isFalse, reason: 'Pastéis de nata folded');
      expect(_shown(h, '2.1'), isTrue, reason: 'a leaf sibling stays');
      expect(
        h.ms.viewState.collapsed,
        contains(equals(['Eat & drink', 'Pastéis de nata'])),
      );
      expect(
        h.ms.viewState.collapsed,
        isNot(contains(equals(['Eat & drink', 'Time Out Market']))),
      );
    });
  });

  group('AC12 move keys (R29)', () {
    testWidgets(
      'Command Up and Command Down reorder among siblings and stop at the ends',
      (tester) async {
        final h = await pumpMindMap(tester);
        await h.select('0.1');

        await h.press(_up, wi360Meta);
        expect(h.textOf('0.0'), 'Metro from airport');
        expect(h.textOf('0.1'), 'Flights booked');
        expect(h.selectedKey, '0.0', reason: 'the moved node stays selected');
        final top = h.body;

        await h.press(_up, wi360Meta);
        expect(h.body, top, reason: 'stops at the first sibling');
        expect(h.selectedKey, '0.0');

        await h.press(_down, wi360Meta);
        expect(h.body, _d1Body);
        expect(h.selectedKey, '0.1');
        await h.press(_down, wi360Meta);
        expect(h.body, _d1Body, reason: 'stops at the last sibling');
        expect(h.selectedKey, '0.1');
      },
    );

    testWidgets(
      'Command Right indents and Command Left outdents a right side node and the arrows mirror on the left side',
      (tester) async {
        final h = await pumpMindMap(tester);

        await h.select('0.1');
        await h.press(_right, wi360Meta);
        expect(h.textOf('0.0.0'), 'Metro from airport');
        expect(h.nodeAt('0.1'), isNull);
        expect(h.selectedKey, '0.0.0');
        await h.press(_left, wi360Meta);
        expect(h.textOf('0.1'), 'Metro from airport');
        expect(h.selectedKey, '0.1');
        expect(h.body, _d1Body);

        await h.select('3.1');
        await h.press(_left, wi360Meta);
        expect(h.textOf('3.0.0'), 'Belém Tower', reason: 'indented (mirrored)');
        expect(h.selectedKey, '3.0.0');
        await h.press(_right, wi360Meta);
        expect(h.textOf('3.1'), 'Belém Tower', reason: 'outdented (mirrored)');
        expect(h.selectedKey, '3.1');
      },
    );
  });

  group('AC13 switching sides (R29, R36)', () {
    testWidgets(
      'Command Left on a right side main branch in Balanced switches it to the left with one update',
      (tester) async {
        final h = await pumpMindMap(tester);
        await h.select('1');

        await h.press(_left, wi360Meta);

        expect(h.textOf('1'), 'Where to stay', reason: 'not outdented');
        expect(h.rectOf('1').right, lessThan(h.rectOf('c').left));
        await h.fireDebounce();
        expect(h.updates, hasLength(1));
        expect(h.notes.updateMindMaps.single!['sides'], {
          'Where to stay': 'left',
        });
        expect(h.body, _d1Body);
      },
    );

    testWidgets(
      'Command Right on a left side main branch switches it to the right',
      (tester) async {
        final h = await pumpMindMap(tester);
        await h.select('3');

        await h.press(_right, wi360Meta);

        expect(h.textOf('3'), 'See');
        expect(h.rectOf('3').left, greaterThan(h.rectOf('c').right));
        expect(h.ms.viewState.sides['See'], MindMapSide.right);
      },
    );

    testWidgets(
      'in Right layout Command Left on a main branch does nothing while Command Right indents it',
      (tester) async {
        final h = await pumpMindMap(
          tester,
          viewState: lisbonViewState(MindMapLayoutStyle.right),
        );
        await h.select('1');

        await h.press(_left, wi360Meta);
        await h.fireDebounce();
        expect(h.updates, isEmpty, reason: 'no side switching in Right');
        expect(h.textOf('1'), 'Where to stay');

        await h.press(_right, wi360Meta);
        expect(h.textOf('0.2'), 'Where to stay', reason: 'indented');
      },
    );
  });

  group('AC14 zoom keys (R29, R43, TD13)', () {
    testWidgets(
      'zoom keys fit the map centre the selection set 100 percent and step the zoom',
      (tester) async {
        final h = await pumpMindMap(tester);
        final fit = h.viewport!;
        expect(fit.zoom, lessThan(1), reason: 'D1 opens fitted below 100%');
        void expectFit(String why) {
          final now = h.viewport!;
          expect(now.zoom, closeTo(fit.zoom, 1e-6), reason: why);
          expect(now.offset.dx, closeTo(fit.offset.dx, 0.5), reason: why);
          expect(now.offset.dy, closeTo(fit.offset.dy, 0.5), reason: why);
        }

        await h.select('4.0.0');
        await h.press(LogicalKeyboardKey.digit0, wi360Meta);
        expect(h.viewport!.zoom, closeTo(1, 1e-9), reason: 'Command 0');

        await h.press(LogicalKeyboardKey.numpadMultiply, wi360Meta);
        expectFit('Command keypad star');

        await h.press(LogicalKeyboardKey.digit0, wi360Meta);
        expect(h.viewport!.zoom, closeTo(1, 1e-9));
        await h.press(LogicalKeyboardKey.digit0, wi360MetaAlt);
        expectFit('Option Command 0');

        await h.press(LogicalKeyboardKey.digit0, wi360Meta);
        await h.press(LogicalKeyboardKey.equal, wi360Meta);
        expect(h.viewport!.zoom, closeTo(1.25, 1e-9), reason: 'Command plus');
        await h.press(LogicalKeyboardKey.minus, wi360Meta);
        expect(h.viewport!.zoom, closeTo(1, 1e-9), reason: 'Command minus');
        await h.press(LogicalKeyboardKey.minus, wi360Meta);
        expect(h.viewport!.zoom, closeTo(0.8, 1e-9));

        await h.press(LogicalKeyboardKey.digit8, wi360MetaShift);
        final card = h.rectOf('4.0.0').center;
        final area = h.canvasRect.center;
        expect(card.dx, closeTo(area.dx, 1), reason: 'centred');
        expect(card.dy, closeTo(area.dy, 1), reason: 'centred');
        expect(h.selectedKey, '4.0.0');
        expect(h.body, _d1Body);
      },
    );
  });

  group('AC15 Command K stays the palette (L25, TD13)', () {
    testWidgets(
      'Command K with a node selected opens the Command palette and changes the map not at all',
      (tester) async {
        final h = await pumpMindMap(tester);
        await h.select('3.0');

        await h.press(LogicalKeyboardKey.keyK, wi360Meta);

        expect(find.byKey(const Key('command-palette')), findsOneWidget);
        expect(h.selectedKey, '3.0');
        expect(h.ms.editing, isNull, reason: 'k did not start an edit');
        expect(h.editField, findsNothing);
        expect(h.body, _d1Body);
        await h.fireDebounce();
        expect(h.updates, isEmpty);
      },
    );

    testWidgets(
      'keys owned elsewhere change the map not at all with a node selected',
      (tester) async {
        final h = await pumpMindMap(tester);
        await h.select('3.1');
        for (final k in [
          LogicalKeyboardKey.keyL,
          LogicalKeyboardKey.keyF,
          LogicalKeyboardKey.keyG,
        ]) {
          await h.press(k, wi360Meta);
        }
        await h.press(LogicalKeyboardKey.keyG, wi360MetaShift);
        expect(h.ms.editing, isNull);
        expect(h.body, _d1Body);
        expect(h.selectedKey, '3.1');

        // The map's own keys still work afterwards.
        await h.press(_tab);
        _expectNewEditing(h, '3.1.0');
      },
    );
  });

  group('AC16 task and undo keys (R47, R48, D11)', () {
    testWidgets(
      'Shift Command T toggles the task box and Control Command T toggles done and Command Z and Shift Command Z undo and redo',
      (tester) async {
        final h = await pumpMindMap(tester);
        final keyT = LogicalKeyboardKey.keyT;
        final keyZ = LogicalKeyboardKey.keyZ;

        await h.select('3.1');
        await h.press(keyT, wi360MetaShift);
        expect(h.body, contains('  - [ ] Belém Tower\n'));
        await h.press(keyT, wi360MetaShift);
        expect(h.body, contains('  - Belém Tower\n'));
        expect(h.body, isNot(contains('[ ] Belém Tower')));

        await h.select('1.1');
        await h.press(keyT, wi360MetaControl);
        expect(h.body, contains('  - [x] Book by Friday\n'));
        await h.press(keyT, wi360MetaControl);
        expect(h.body, contains('  - [ ] Book by Friday\n'));

        await h.press(keyZ, wi360Meta);
        expect(h.body, contains('  - [x] Book by Friday\n'), reason: 'undo');
        await h.press(keyZ, wi360Meta);
        expect(h.body, contains('  - [ ] Book by Friday\n'), reason: 'undo');
        await h.press(keyZ, wi360MetaShift);
        expect(h.body, contains('  - [x] Book by Friday\n'), reason: 'redo');
      },
    );
  });

  group('AC17 held keys act once (D13)', () {
    testWidgets(
      'holding Return Tab Backspace or Option period performs the action exactly once',
      (tester) async {
        final h = await pumpMindMap(tester);
        final count = h.nodeCount;

        await h.select('0.1');
        await h.hold(_enter);
        expect(h.nodeCount, count + 1, reason: 'Return held: one sibling');
        _expectNewEditing(h, '0.2');
        await h.press(_escape);
        expect(h.nodeCount, count);

        await h.select('0.1');
        await h.hold(_tab);
        expect(h.nodeCount, count + 1, reason: 'Tab held: one child');
        _expectNewEditing(h, '0.1.0');
        await h.press(_escape);
        expect(h.nodeCount, count);

        await h.select('0.1');
        await h.hold(_backspace);
        expect(h.nodeCount, count - 1, reason: 'Backspace held: one delete');
        expect(h.textOf('0.0'), 'Flights booked');
        expect(h.selectedKey, '0.0');

        await h.select('2');
        await h.hold(_period, mods: wi360Alt);
        expect(_shown(h, '2.0'), isFalse, reason: 'folded once, not toggled');
      },
    );

    testWidgets(
      'separate presses of Backspace and Option period each act and a held arrow repeats',
      (tester) async {
        final h = await pumpMindMap(tester);
        final count = h.nodeCount;

        await h.select('0.0');
        await h.hold(_down, repeats: 1);
        expect(h.selectedKey, '1.0', reason: 'down, then its repeat');

        await h.select('1.1');
        await h.press(_backspace);
        await h.press(_backspace);
        expect(h.nodeCount, count - 2, reason: 'two presses, two deletes');
        expect(h.nodeAt('1.0'), isNull);

        await h.select('2');
        await h.press(_period, wi360Alt);
        expect(_shown(h, '2.0'), isFalse);
        await h.press(_period, wi360Alt);
        expect(_shown(h, '2.0'), isTrue, reason: 'two presses fold, unfold');
      },
    );
  });

  group('AC17 every once-only key holds once (D13, review r1)', () {
    testWidgets('holding Delete deletes one branch', (tester) async {
      final h = await pumpMindMap(tester);
      final count = h.nodeCount;
      await h.select('0.1');

      await h.hold(_delete);

      expect(h.nodeCount, count - 1);
      expect(h.selectedKey, '0.0');
      expect(h.textOf('0.0'), 'Flights booked');
    });

    testWidgets(
      'holding Option Backspace deletes one node and keeps its children',
      (tester) async {
        final h = await pumpMindMap(tester);
        final count = h.nodeCount;
        await h.select('2.0');

        await h.hold(_backspace, mods: wi360Alt);

        expect(h.nodeCount, count - 1, reason: 'one node, not the next ones');
        expect(h.textOf('2.0'), 'Manteigaria');
        expect(h.textOf('2.1'), 'Belém bakery');
        expect(h.textOf('2.2'), 'Time Out Market');
      },
    );

    testWidgets('holding Option Command period folds the siblings once', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await h.select('0');

      await h.hold(_period, mods: wi360MetaAlt);

      expect(h.nodeKeys, ['0', '1', '2', '3', '4', 'c'], reason: 'folded once');
    });

    testWidgets('holding Shift Command T and Control Command T toggles once', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await h.select('3.1');
      await h.hold(LogicalKeyboardKey.keyT, mods: wi360MetaShift);
      expect(h.body, contains('  - [ ] Belém Tower\n'));

      await h.select('1.1');
      await h.hold(LogicalKeyboardKey.keyT, mods: wi360MetaControl);
      expect(h.body, contains('  - [x] Book by Friday\n'));
    });

    testWidgets('holding Command slash hides the key hints once', (
      tester,
    ) async {
      final h = await pumpMindMap(tester);
      await h.select('3.1');
      expect(h.keyHints, findsOneWidget);

      await h.hold(LogicalKeyboardKey.slash, mods: wi360Meta);

      expect(h.keyHints, findsNothing, reason: 'toggled once, not flickered');
    });
  });

  group('AC4 keys with nothing selected (D13, review r1)', () {
    testWidgets(
      'with nothing selected Tab Return Delete typing and the arrows do nothing',
      (tester) async {
        final h = await pumpMindMap(tester);
        await h.tapEmpty();
        expect(h.selectedKey, isNull);
        final count = h.nodeCount;

        for (final k in [_tab, _enter, _backspace, _delete, _down, _right]) {
          await h.press(k);
        }
        await h.press(LogicalKeyboardKey.keyX);

        expect(h.ms.editing, isNull);
        expect(h.editField, findsNothing);
        expect(h.selectedKey, isNull);
        expect(h.nodeCount, count);
        expect(h.body, _d1Body);
        await h.fireDebounce();
        expect(h.updates, isEmpty);
      },
    );
  });
}
