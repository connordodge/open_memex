// WI #360 (A6, Spec #349 R30; board D4; pack 360 "Node menu"): right-clicking
// a node selects it and opens the node menu (Key `mind-map-node-menu` on the
// 232 x 270 popover): Add child ⇥, Add sibling ⏎, Edit ⌘⏎ | Fold ⌥., Task
// ⇧⌘T, Link… ⌘L, Turn into note | Delete ⌫, rows 30 high at y6, 36, 66,
// 105, 135, 165, 195 and 234. Its top-left is the pointer + (0, 5); near the
// window's right edge it flips left (its right edge at the pointer). Link…
// and Turn into note stay disabled until #362 wires their hooks.
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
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

    testWidgets(
      'Link and Turn into note are disabled until their hooks are wired',
      (tester) async {
        final h = await pumpMindMap(tester);
        await h.rightClick('0.1');
        expect(h.nodeMenu, findsOneWidget);

        expect(_colorOf(h, 'Link…'), OmColors.fg3);
        expect(_colorOf(h, 'Turn into note'), OmColors.fg3);
        for (final label in ['Link…', 'Turn into note']) {
          if (h.nodeMenu.evaluate().isEmpty) await h.rightClick('0.1');
          await _tapRow(h, label);
        }
        expect(h.body, _d1Body);
        expect(h.ms.editing, isNull);
      },
    );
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
}
