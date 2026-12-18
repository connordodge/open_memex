// WI #360 (A6, Spec #349 R30; board D4; pack 360 "Node menu"): right-clicking
// a node selects it and opens the node menu (Key `mind-map-node-menu` on the
// 232 x 270 popover): Add child ⇥, Add sibling ⏎, Edit ⌘⏎ | Fold ⌥., Task
// ⇧⌘T, Link… ⌘L, Turn into note | Delete ⌫, rows 30 high at y6, 36, 66,
// 105, 135, 165, 195 and 234. Its top-left is the pointer + (0, 5); near the
// window's right edge it flips left (its right edge at the pointer). #362
// wires Link… and Turn into note (its tests: mind_map_links_test.dart,
// mind_map_turn_into_note_test.dart).
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:open_memex_app/src/widgets/mind_map/mind_map_node_menu.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mind_map_keyboard_rig.dart';
import '../../support/mind_map_pump.dart';

const _labels = [
  'Add child',
  'Add sibling',
  'Edit',
  'Fold',
  'Task',
  'Link…',
  'Turn into note',
  'Delete',
];

const _shortcuts = ['⇥', '⏎', '⌘⏎', '⌥.', '⇧⌘T', '⌘L', '⌫'];

/// Each row's centre below the popover's top (pack: row tops + 15).
const _rowCentres = [21.0, 51, 81, 120, 150, 180, 210, 249];

final _d1Body = lisbonBody(ginjinha: false);

/// The menu row label [label] (Text or RichText).
Finder _row(MindMapHarness h, String label) => find.descendant(
  of: h.nodeMenu,
  matching: find.text(label, findRichText: true),
);

/// The colour [label] is drawn in.
Color? _colorOf(MindMapHarness h, String label) => h.tester
    .widget<RichText>(
      find.descendant(
        of: _row(h, label),
        matching: find.byType(RichText),
        matchRoot: true,
      ),
    )
    .text
    .style
    ?.color;

/// Taps menu row [label].
Future<void> _tapRow(MindMapHarness h, String label) async {
  expect(_row(h, label), findsOneWidget, reason: 'row $label');
  await h.tester.tap(_row(h, label), kind: PointerDeviceKind.mouse);
  await h.settle();
}

void main() {
  holdFontFetches();

  group('AC18 the node menu (R30)', () {
    testWidgets(
      'right-clicking 0.1 selects it and opens the menu with eight rows and their shortcuts in three groups',
      (tester) async {
        final h = await pumpMindMap(tester);
        expect(h.selectedKey, isNull);

        await h.rightClick('0.1');

        expect(h.selectedKey, '0.1');
        expect(h.nodeMenu, findsOneWidget);
        final menu = tester.getRect(h.nodeMenu);
        expect(menu.width, closeTo(232, 1));
        expect(menu.height, closeTo(270, 1));
        for (var i = 0; i < _labels.length; i++) {
          final label = _labels[i];
          expect(_row(h, label), findsOneWidget, reason: label);
          expect(
            tester.getCenter(_row(h, label)).dy - menu.top,
            closeTo(_rowCentres[i], 1.5),
            reason: '$label row (groups at y100 and y229)',
          );
        }
        for (final s in _shortcuts) {
          expect(
            find.descendant(
              of: h.nodeMenu,
              matching: find.text(s, findRichText: true),
            ),
            findsOneWidget,
            reason: 'shortcut $s',
          );
        }
        expect(_colorOf(h, 'Delete'), OmColors.danger, reason: 'destructive');
        expect(_colorOf(h, 'Add child'), OmColors.fg0);

        await h.press(LogicalKeyboardKey.escape);
        expect(h.nodeMenu, findsNothing, reason: 'Esc closes the menu');
        expect(h.body, _d1Body);
      },
    );

    testWidgets('each enabled menu row runs its command', (tester) async {
      final h = await pumpMindMap(tester);
      final count = h.nodeCount;
      Future<void> open() => h.rightClick('2.0');

      await open();
      await _tapRow(h, 'Add child');
      expect(h.nodeMenu, findsNothing, reason: 'a row closes the menu');
      expect(h.editingKey, '2.0.2');
      expect(h.fieldText, '');
      await h.press(LogicalKeyboardKey.escape);
      expect(h.nodeCount, count);

      await open();
      await _tapRow(h, 'Add sibling');
      expect(h.editingKey, '2.1');
      expect(h.textOf('2.2'), 'Time Out Market');
      await h.press(LogicalKeyboardKey.escape);
      expect(h.nodeCount, count);

      await open();
      await _tapRow(h, 'Edit');
      expect(h.editingKey, '2.0');
      expect(h.fieldText, 'Pastéis de nata');
      await h.press(LogicalKeyboardKey.escape);
      expect(h.body, _d1Body);

      await open();
      await _tapRow(h, 'Fold');
      expect(h.nodeKeys, isNot(contains('2.0.0')), reason: 'folded');
      await h.press(LogicalKeyboardKey.keyZ, wi360Meta);
      expect(h.nodeKeys, contains('2.0.0'));

      await open();
      await _tapRow(h, 'Task');
      expect(h.body, contains('  - [ ] Pastéis de nata\n'));
      await h.press(LogicalKeyboardKey.keyZ, wi360Meta);
      expect(h.body, _d1Body);

      await open();
      await _tapRow(h, 'Delete');
      expect(h.textOf('2.0'), 'Time Out Market');
      expect(h.body, isNot(contains('Manteigaria')));
      expect(h.nodeCount, count - 3);
    });

    testWidgets('Link and Turn into note are enabled on a plain node', (
      tester,
    ) async {
      // #362 wired both hooks (was: disabled until wired).
      final h = await pumpMindMap(tester);
      await h.rightClick('0.1');
      expect(h.nodeMenu, findsOneWidget);

      expect(_colorOf(h, 'Link…'), OmColors.fg0);
      expect(_colorOf(h, 'Turn into note'), OmColors.fg0);
    });
  });

  group('AC19 placement and the central node (R30, D4)', () {
    testWidgets(
      'right-clicking a node within the menu width of the window right edge opens the menu to the left of the pointer',
      (tester) async {
        // The host alone fills the 1440 wide window.
        final h = await pumpMindMap(tester, workspace: false);
        final width = tester.view.physicalSize.width;
        expect(width, 1440);

        // Room for the menu: it opens right of the pointer.
        final roomy = Offset(width - 232 - 20, 400);
        await h.panSoThat(h.rectOf('0.1').center, roomy);
        expect(h.rectOf('0.1').contains(roomy), isTrue);
        await h.rightClick('0.1', at: roomy);
        expect(h.nodeMenu, findsOneWidget);
        var menu = tester.getRect(h.nodeMenu);
        expect(menu.left, closeTo(roomy.dx, 1.5));
        expect(menu.top, closeTo(roomy.dy + 5, 1.5));
        await h.press(LogicalKeyboardKey.escape);

        // Within the menu's width of the edge: it flips left.
        final tight = Offset(width - 232 + 20, 400);
        await h.panSoThat(h.rectOf('0.1').center, tight);
        expect(h.rectOf('0.1').contains(tight), isTrue);
        await h.rightClick('0.1', at: tight);
        expect(h.nodeMenu, findsOneWidget);
        menu = tester.getRect(h.nodeMenu);
        expect(menu.right, closeTo(tight.dx, 1.5), reason: 'flipped left');
        expect(menu.top, closeTo(tight.dy + 5, 1.5));
        expect(menu.width, closeTo(232, 1));
        expect(h.selectedKey, '0.1');
      },
    );

    testWidgets('near the window bottom the menu stays inside the window', (
      tester,
    ) async {
      final h = await pumpMindMap(tester, workspace: false);
      final height = tester.view.physicalSize.height;
      final low = Offset(600, height - 60);
      await h.panSoThat(h.rectOf('3.1').center, low);

      expect(h.rectOf('3.1').contains(low), isTrue);
      await h.rightClick('3.1', at: low);

      expect(h.nodeMenu, findsOneWidget);
      final menu = tester.getRect(h.nodeMenu);
      expect(menu.bottom, lessThanOrEqualTo(height));
      expect(menu.bottom, lessThanOrEqualTo(low.dy + 1), reason: 'flips up');
    });

    testWidgets(
      'on the central node Add sibling Task Link Turn into note and Delete are disabled',
      (tester) async {
        final h = await pumpMindMap(tester);
        final count = h.nodeCount;
        await h.rightClick('c');
        expect(h.selectedKey, 'c');
        expect(h.nodeMenu, findsOneWidget);

        for (final label in ['Add child', 'Edit', 'Fold']) {
          expect(_colorOf(h, label), OmColors.fg0, reason: '$label enabled');
        }
        const disabled = [
          'Add sibling',
          'Task',
          'Link…',
          'Turn into note',
          'Delete',
        ];
        for (final label in disabled) {
          expect(_colorOf(h, label), OmColors.fg3, reason: '$label disabled');
        }
        for (final label in disabled) {
          if (h.nodeMenu.evaluate().isEmpty) await h.rightClick('c');
          await _tapRow(h, label);
        }
        expect(h.nodeCount, count);
        expect(h.body, _d1Body);
        expect(h.textOf('c'), lisbonTitle);
        expect(h.ms.editing, isNull);
      },
    );
  });
  group('AC19 menu origin arithmetic (R30)', () {
    const window = Size(1000, 800);

    test('the menu opens at the pointer plus five below it', () {
      expect(
        mindMapNodeMenuOrigin(const Offset(100, 200), window),
        const Offset(100, 205),
      );
    });

    test('the menu flips left only when it would cross the right edge', () {
      final fits = window.width - kMindMapNodeMenuSize.width;
      expect(
        mindMapNodeMenuOrigin(Offset(fits, 100), window).dx,
        fits,
        reason: 'its right edge exactly at the window edge still fits',
      );
      expect(
        mindMapNodeMenuOrigin(Offset(fits + 1, 100), window).dx,
        fits + 1 - kMindMapNodeMenuSize.width,
        reason: 'one pixel over flips left of the pointer',
      );
    });

    test('the menu flips up only when it would cross the bottom edge', () {
      final fits = window.height - kMindMapNodeMenuSize.height - 5;
      expect(
        mindMapNodeMenuOrigin(Offset(100, fits), window).dy,
        fits + 5,
        reason: 'its bottom exactly at the window edge still fits',
      );
      expect(
        mindMapNodeMenuOrigin(Offset(100, fits + 1), window).dy,
        fits + 1 - kMindMapNodeMenuSize.height,
        reason: 'one pixel over flips above the pointer',
      );
    });

    test('the menu never starts left of or above the window', () {
      // A window narrower than the menu: flipping would go negative.
      final narrow = mindMapNodeMenuOrigin(
        const Offset(100, 10),
        const Size(150, 100),
      );
      expect(narrow.dx, 0, reason: 'clamped at the left edge');
      expect(narrow.dy, 0, reason: 'clamped at the top edge');
    });
  });

  group('AC18 the menu follows the node and the keys (R30, review r1)', () {
    testWidgets(
      'right-clicking a node while a new empty node is edited opens the menu on that node and Delete removes it',
      (tester) async {
        final h = await pumpMindMap(tester);
        final count = h.nodeCount;
        await h.select('0.0');
        await h.press(LogicalKeyboardKey.enter);
        expect(h.editingKey, '0.1', reason: 'a new empty sibling');
        expect(h.textOf('0.2'), 'Metro from airport', reason: 'moved down');

        // The empty node goes when the click ends its edit: every node
        // after it moves back up.
        await h.rightClick('0.2');

        expect(h.ms.editing, isNull);
        expect(h.nodeCount, count, reason: 'the empty node is gone');
        expect(h.selectedKey, '0.1');
        expect(h.textOf('0.1'), 'Metro from airport');
        expect(h.nodeMenu, findsOneWidget);

        await _tapRow(h, 'Delete');
        expect(h.nodeCount, count - 1);
        expect(h.textOf('0.0'), 'Flights booked', reason: 'kept');
        expect(h.nodeAt('0.1'), isNull, reason: 'Metro from airport went');
        expect(h.body, isNot(contains('Metro from airport')));
        expect(h.body, contains('Flights booked'));
      },
    );

    testWidgets(
      'right-clicking a node while a node is edited keeps the typed text and acts on the node clicked',
      (tester) async {
        final h = await pumpMindMap(tester);
        await h.select('3.0');
        await h.press(LogicalKeyboardKey.enter, wi360Meta);
        await h.type('Tram 28 at dawn');

        await h.rightClick('3.1');

        expect(h.ms.editing, isNull);
        expect(h.textOf('3.0'), 'Tram 28 at dawn');
        expect(h.selectedKey, '3.1');
        await _tapRow(h, 'Task');
        expect(h.body, contains('  - [ ] Belém Tower\n'));
        expect(h.body, contains('  - Tram 28 at dawn\n'));
      },
    );

    testWidgets(
      'with the menu open a map key acts on the selected node and closes the menu',
      (tester) async {
        final h = await pumpMindMap(tester);
        await h.rightClick('0.1');
        expect(h.nodeMenu, findsOneWidget);

        await h.press(LogicalKeyboardKey.tab);

        expect(h.nodeMenu, findsNothing, reason: 'a key closes the menu');
        expect(h.editingKey, '0.1.0');
        expect(h.ms.editing!.isNew, isTrue);
      },
    );

    testWidgets(
      'Esc closes the menu and keeps the node selected and Esc with no menu changes nothing',
      (tester) async {
        final h = await pumpMindMap(tester);
        await h.rightClick('0.1');
        expect(h.nodeMenu, findsOneWidget);

        await h.press(LogicalKeyboardKey.escape);

        expect(h.nodeMenu, findsNothing);
        expect(h.selectedKey, '0.1');
        expect(h.ms.editing, isNull);

        await h.press(LogicalKeyboardKey.escape);
        expect(h.selectedKey, '0.1');
        expect(h.body, _d1Body);
        await h.fireDebounce();
        expect(h.updates, isEmpty);
      },
    );

    testWidgets(
      'the menu rows act on the node selected now after the node moves under the open menu',
      (tester) async {
        final h = await pumpMindMap(tester);
        await h.rightClick('2.1');
        expect(h.selectedKey, '2.1');
        expect(h.textOf('2.1'), 'Time Out Market');

        h.map.run(const MoveUp([2, 1]));
        await h.settle();
        expect(h.nodeMenu, findsOneWidget);
        expect(h.textOf('2.0'), 'Time Out Market', reason: 'moved up');
        expect(h.selectedKey, '2.0', reason: 'the selection follows it');

        await _tapRow(h, 'Delete');

        expect(h.body, isNot(contains('Time Out Market')));
        expect(h.body, contains('Pastéis de nata'), reason: 'not that one');
      },
    );
  });

  group('AC18 the clicked node is carried through an empty node removal (R17, review r2)', () {
    const duplicates = '- Buy\n- Buy\n  - Detail\n- Other\n';

    testWidgets(
      'right-clicking the second of two siblings with the same text while a new empty sibling is edited opens the menu on that one and Delete removes it',
      (tester) async {
        final h = await pumpMindMap(tester, body: duplicates);
        await h.select('0');
        await h.press(LogicalKeyboardKey.enter);
        expect(h.editingKey, '1', reason: 'a new empty sibling below Buy');
        expect(h.textOf('2'), 'Buy', reason: 'the second Buy moved down');
        expect(h.textOf('2.0'), 'Detail');

        await h.rightClick('2');

        expect(h.ms.editing, isNull);
        expect(h.selectedKey, '1', reason: 'the second Buy, not the first');
        expect(h.textOf('1.0'), 'Detail');
        expect(h.nodeMenu, findsOneWidget);

        await _tapRow(h, 'Delete');
        expect(h.body, '- Buy\n- Other\n', reason: 'the second Buy went');
        expect(h.selectedKey, '0');
      },
    );

    testWidgets(
      'right-clicking a descendant of a new empty parent ends the edit and opens the menu on that node moved up',
      (tester) async {
        final h = await pumpMindMap(tester, body: '- A\n  - B\n- C\n');
        await h.select('0.0');
        await h.press(LogicalKeyboardKey.tab, wi360Alt);
        expect(h.editingKey, '0.0', reason: 'a new parent');
        expect(h.ms.editing!.isNew, isTrue);
        expect(h.textOf('0.0.0'), 'B', reason: 'B is its child now');

        await h.rightClick('0.0.0');

        expect(h.ms.editing, isNull);
        expect(h.selectedKey, '0.0', reason: 'B took the empty parent place');
        expect(h.textOf('0.0'), 'B');
        expect(h.nodeAt('0.0.0'), isNull);
        expect(h.nodeMenu, findsOneWidget);
        expect(h.body, '- A\n  - B\n- C\n');
      },
    );
  });

  group('AC18 a change from elsewhere during an edit (R53, review r2)', () {
    testWidgets(
      'right-clicking a node while a new empty node is edited and a change from elsewhere lands at the end finds that node by its text',
      (tester) async {
        final h = await pumpMindMap(tester, body: '- A\n- B\n');
        await h.select('0');
        await h.press(LogicalKeyboardKey.enter);
        expect(h.editingKey, '1');
        expect(h.textOf('2'), 'B');

        // Another device puts Z first: held until the edit ends.
        await h.fireDebounce();
        await h.externalChange(body: '- Z\n- A\n- \n- B\n');
        expect(h.editingKey, '1', reason: 'the edit goes on');

        await h.rightClick('2');

        expect(h.ms.editing, isNull);
        expect(h.textOf('2'), 'B', reason: 'Z came in first');
        expect(h.selectedKey, '2', reason: 'B where it is now');
        expect(h.nodeMenu, findsOneWidget);
      },
    );
  });

  group('AC18 a read-only vault disables the editing rows (R54)', () {
    testWidgets(
      'in a read-only vault every row of the menu is disabled and a tap writes nothing',
      (tester) async {
        final h = await pumpMindMap(tester, canWrite: false);

        await h.rightClick('2.0');

        expect(h.nodeMenu, findsOneWidget, reason: 'the map stays viewable');
        expect(h.selectedKey, '2.0');
        for (final label in _labels) {
          expect(_colorOf(h, label), OmColors.fg3, reason: '$label disabled');
        }
        for (final label in _labels) {
          if (h.nodeMenu.evaluate().isEmpty) await h.rightClick('2.0');
          await _tapRow(h, label);
        }
        expect(h.ms.editing, isNull);
        expect(h.body, _d1Body);
        await h.fireDebounce();
        expect(h.updates, isEmpty);
      },
    );

    testWidgets(
      'in a read-only vault a selected node shows no add handle and no key hints and Tab and typing edit nothing',
      (tester) async {
        final h = await pumpMindMap(tester, canWrite: false);
        await h.select('3.0');

        expect(h.selectedKey, '3.0');
        expect(h.addHandle, findsNothing);
        expect(h.keyHints, findsNothing);

        await h.press(LogicalKeyboardKey.tab);
        await h.press(LogicalKeyboardKey.keyX);
        await h.press(LogicalKeyboardKey.backspace);
        await h.press(LogicalKeyboardKey.enter, wi360Meta);

        expect(h.ms.editing, isNull);
        expect(h.editField, findsNothing);
        expect(h.body, _d1Body);
        await h.fireDebounce();
        expect(h.updates, isEmpty);
      },
    );
  });

  group('the menu hover highlight', () {
    Future<void> pumpMenu(WidgetTester tester) => tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: MindMapNodeMenu(
              groups: mindMapNodeMenuGroups(
                onAddChild: () {},
                onAddSibling: () {},
                onEdit: () {},
                onFold: () {},
                onTask: () {},
                onLink: () {},
                onTurnIntoNote: () {},
                onDelete: () {},
              ),
            ),
          ),
        ),
      ),
    );

    /// The fill behind the row [label] (null when it has none).
    Color? fillOf(WidgetTester tester, String label) {
      final box = find
          .ancestor(
            of: find.text(label, findRichText: true),
            matching: find.byType(DecoratedBox),
          )
          .first;
      return ((tester.widget<DecoratedBox>(box)).decoration as BoxDecoration)
          .color;
    }

    testWidgets(
      'the hovered row fills and the first row takes the fill back when the pointer leaves',
      (tester) async {
        await pumpMenu(tester);
        // Nothing hovered: the first row is the highlighted one.
        expect(fillOf(tester, 'Add child'), OmColors.surface4);
        expect(fillOf(tester, 'Edit'), isNull);

        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(mouse.removePointer);
        await mouse.addPointer(location: const Offset(-50, -50));
        await tester.pump();

        await mouse.moveTo(tester.getCenter(find.text('Edit')));
        await tester.pump();
        expect(fillOf(tester, 'Edit'), OmColors.surface4);
        expect(fillOf(tester, 'Add child'), isNull);

        // Straight on to another row: only that row is filled.
        await mouse.moveTo(tester.getCenter(find.text('Fold')));
        await tester.pump();
        expect(fillOf(tester, 'Fold'), OmColors.surface4);
        expect(fillOf(tester, 'Edit'), isNull);
        expect(fillOf(tester, 'Add child'), isNull);

        // Out of the menu: the hover is gone, so the first row fills again.
        await mouse.moveTo(const Offset(700, 500));
        await tester.pump();
        expect(fillOf(tester, 'Fold'), isNull);
        expect(fillOf(tester, 'Add child'), OmColors.surface4);
      },
    );
  });
}
