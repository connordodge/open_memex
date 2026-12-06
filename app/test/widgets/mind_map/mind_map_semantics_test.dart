// WI #359 (A5, Spec #349 R89, desktop; ruling D14): each node box reads
// `<text>, level <N>`, with `, folded, <N> hidden` when folded and the task
// state when it is a task; the central node reads `<title>, central idea`.
// State is never shown by colour alone.
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mind_map_pump.dart';

void main() {
  holdFontFetches();

  /// The label of node [key]'s box.
  String labelOf(WidgetTester tester, MindMapHarness h, String key) =>
      tester.getSemantics(h.node(key)).label;

  testWidgets(
    'node boxes read their text and level, folded nodes their hidden count and the central node central idea',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final h = await pumpMindMap(tester);
      expect(h.view, findsOneWidget);
      expect(labelOf(tester, h, '2'), 'Eat & drink, level 1');
      expect(
        labelOf(tester, h, '3.2'),
        'Miradouros, level 2, folded, 4 hidden',
      );
      expect(labelOf(tester, h, 'c'), 'Trip to Lisbon, central idea');
      expect(labelOf(tester, h, '2.0.0'), 'Manteigaria, level 3');
      semantics.dispose();
    },
  );

  testWidgets('task nodes read their task state', (tester) async {
    final semantics = tester.ensureSemantics();
    final h = await pumpMindMap(tester);
    expect(h.view, findsOneWidget);
    expect(labelOf(tester, h, '0.0'), 'Flights booked, level 2, task, done');
    expect(
      labelOf(tester, h, '1.1'),
      'Book by Friday, level 2, task, not done',
    );
    semantics.dispose();
  });

  testWidgets('folding and unfolding updates the folded words', (tester) async {
    final semantics = tester.ensureSemantics();
    final h = await pumpMindMap(tester);
    expect(h.view, findsOneWidget);
    h.map.run(const ToggleFold([3, 2]));
    await h.settle();
    expect(labelOf(tester, h, '3.2'), 'Miradouros, level 2');
    h.map.run(const ToggleFold([4]));
    await h.settle();
    expect(labelOf(tester, h, '4'), 'Day trips, level 1, folded, 3 hidden');
    semantics.dispose();
  });

  testWidgets('each node box is one leaf node that a screen reader can tap', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final h = await pumpMindMap(tester);
    expect(h.view, findsOneWidget);
    for (final key in ['c', '2', '3.2', '0.0']) {
      final node = tester.getSemantics(h.node(key));
      expect(node.childrenCount, 0, reason: '$key is a leaf');
      expect(
        node.getSemanticsData().hasAction(SemanticsAction.tap),
        isTrue,
        reason: key,
      );
    }
    // A screen reader tap selects, as a click does.
    tester.semantics.tap(find.semantics.byLabel('Eat & drink, level 1'));
    await h.settle();
    expect(h.ms.selection, [2]);
    semantics.dispose();
  });

  testWidgets(
    'each node box is a button and only the selected one reads selected',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final h = await pumpMindMap(tester);
      expect(h.view, findsOneWidget);
      Matcher box(String label, {required bool selected}) => isSemantics(
        label: label,
        isButton: true,
        hasTapAction: true,
        hasSelectedState: true,
        isSelected: selected,
      );
      expect(
        tester.getSemantics(h.node('2')),
        box('Eat & drink, level 1', selected: false),
      );
      expect(
        tester.getSemantics(h.node('c')),
        box('Trip to Lisbon, central idea', selected: false),
      );

      await h.tapNode('2');
      expect(h.ms.selection, [2]);
      expect(
        tester.getSemantics(h.node('2')),
        box('Eat & drink, level 1', selected: true),
      );
      expect(
        tester.getSemantics(h.node('c')),
        box('Trip to Lisbon, central idea', selected: false),
        reason: 'only the selection reads selected',
      );
      expect(
        tester.getSemantics(h.node('3.2')),
        box('Miradouros, level 2, folded, 4 hidden', selected: false),
      );

      // The selection moves: the first one no longer reads selected.
      await h.tapNode('3.2');
      expect(
        tester.getSemantics(h.node('3.2')),
        box('Miradouros, level 2, folded, 4 hidden', selected: true),
      );
      expect(
        tester.getSemantics(h.node('2')),
        box('Eat & drink, level 1', selected: false),
      );

      // Clearing the selection clears it for readers too.
      await h.tapEmpty();
      expect(h.ms.selection, isNull);
      expect(
        tester.getSemantics(h.node('3.2')),
        box('Miradouros, level 2, folded, 4 hidden', selected: false),
      );
      semantics.dispose();
    },
  );
}
