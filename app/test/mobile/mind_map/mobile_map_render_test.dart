// WI #372 (C2, Spec #349 R39, R89, R91; rulings D3, D14, D14b; pack 357
// "Phone metrics"): the phone map lays out with `MindMapMetrics.phone` (node
// cards 34 high with a 10 gap, so siblings sit at least 44 apart at 100%;
// main branches 40, the central node 54), measures text at the person's text
// scale and keeps the 44 minimum pitch with no overlap at 200%, and gives
// each node one semantics node labelled as the desktop does
// (`mindMapNodeLabel`), selected when selected.
import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_pump.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// Consecutive sibling pairs of the Lisbon map that are leaf cards, and the
/// node each pair is centred on to measure it at 100%.
const _siblingPairs = [
  ('0', '0.0', '0.1'),
  ('1', '1.0', '1.1'),
  ('2.0', '2.0.0', '2.0.1'),
  ('3', '3.1', '3.2'),
];

/// Expects consecutive siblings [a] and [b] at least 44 apart, centre to
/// centre (map shown at 100%).
void _expectPitch(MobileMapRig rig, String a, String b) {
  final pitch = (rig.rectOf(b).center.dy - rig.rectOf(a).center.dy).abs();
  expect(pitch, greaterThanOrEqualTo(44 - 0.01), reason: '$a to $b pitch');
}

void main() {
  holdFontFetches();

  group('AC3 phone cards and pitch', () {
    testWidgets(
      'node cards carry index path keys and at 100 percent cards are 34 pt tall with sibling pitch of at least 44',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        expect(rig.view, findsOneWidget);
        // Every visible node, keyed by index path (`c` is the central node);
        // Miradouros' four descendants are folded away.
        expect(rig.nodeKeys, [
          '0',
          '0.0',
          '0.1',
          '1',
          '1.0',
          '1.1',
          '2',
          '2.0',
          '2.0.0',
          '2.0.1',
          '2.1',
          '3',
          '3.0',
          '3.1',
          '3.2',
          '4',
          '4.0',
          '4.0.0',
          '4.1',
          'c',
        ]);

        for (final (centre, a, b) in _siblingPairs) {
          await rig.actualSizeOn(centre);
          expect(rig.viewport()!.zoom, closeTo(1, 1e-9));
          expect(rig.rectOf(a).height, closeTo(34, 0.5), reason: a);
          expect(rig.rectOf(b).height, closeTo(34, 0.5), reason: b);
          _expectPitch(rig, a, b);
        }
        await rig.actualSizeOn('0');
        expect(rig.rectOf('0').height, closeTo(40, 0.5), reason: 'main');
        await rig.actualSizeOn('c');
        expect(rig.rectOf('c').height, closeTo(54, 0.5), reason: 'central');
      },
      variant: _ios,
    );
  });

  group('AC4 text scale', () {
    testWidgets(
      'with text scale 2 node cards grow sibling pitch stays at least 44 and no two cards overlap',
      (tester) async {
        final rig = await pumpMobileMap(tester, textScale: 2.0);
        expect(rig.view, findsOneWidget);
        final keys = rig.nodeKeys;
        expect(keys, contains('2.0.1'));
        final rects = {for (final k in keys) k: rig.rectOf(k)};
        for (final a in keys) {
          for (final b in keys) {
            if (a.compareTo(b) >= 0) continue;
            final overlap = rects[a]!.intersect(rects[b]!);
            expect(
              overlap.width > 0.01 && overlap.height > 0.01,
              isFalse,
              reason: '$a and $b overlap',
            );
          }
        }

        for (final (centre, a, b) in _siblingPairs) {
          await rig.actualSizeOn(centre);
          expect(
            rig.rectOf(a).height,
            greaterThan(34 + 4),
            reason: '$a grows with the text',
          );
          _expectPitch(rig, a, b);
        }
      },
      variant: _ios,
    );

    testWidgets('a text scale change while the map shows reflows the cards', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      await rig.actualSizeOn('0');
      final small = rig.rectOf('0.1').height;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await rig.settle();
      await rig.actualSizeOn('0');
      expect(rig.rectOf('0.1').height, greaterThan(small + 4));
      _expectPitch(rig, '0.0', '0.1');
    }, variant: _ios);
  });

  group('AC5 node semantics', () {
    testWidgets(
      'map nodes read their text and level folded nodes their hidden count tasks their state and the central node central idea',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        expect(rig.view, findsOneWidget);
        expect(rig.labelOf('2'), 'Eat & drink, level 1');
        expect(rig.labelOf('2.0.0'), 'Manteigaria, level 3');
        expect(rig.labelOf('3.2'), 'Miradouros, level 2, folded, 4 hidden');
        expect(rig.labelOf('0.0'), 'Flights booked, level 2, task, done');
        expect(rig.labelOf('1.1'), 'Book by Friday, level 2, task, not done');
        expect(rig.labelOf('c'), 'Trip to Lisbon, central idea');
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets('the selected node has the selected flag and others do not', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final rig = await pumpMobileMap(tester);
      bool selected(String path) => semanticsSelected(tester, mapNode(path));
      expect(selected('2'), isFalse, reason: 'nothing selected yet');

      await rig.selectNode('2');

      expect(rig.ms().selection, [2]);
      expect(selected('2'), isTrue);
      expect(selected('2.0'), isFalse);
      expect(selected('c'), isFalse);
      semantics.dispose();
    }, variant: _ios);

    testWidgets(
      'each map node is one leaf semantics node a screen reader can tap',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        for (final path in ['c', '2', '3.2', '0.0', '1.0']) {
          final node = tester.getSemantics(mapNode(path));
          expect(node.childrenCount, 0, reason: '$path is a leaf');
          expect(node.label, isNotEmpty, reason: path);
          expect(
            node.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
            reason: path,
          );
        }
        // A screen reader tap selects, as a touch does.
        tester.semantics.tap(find.semantics.byLabel('Eat & drink, level 1'));
        await rig.settle();
        expect(rig.ms().selection, [2]);
        semantics.dispose();
      },
      variant: _ios,
    );
  });
}
