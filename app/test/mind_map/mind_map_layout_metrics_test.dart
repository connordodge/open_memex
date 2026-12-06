// WI #357 (Spec #349 R39, R91, TD5, TD9): MindMapMetrics.desktop/.phone and
// the measurer's call counts (the measurement cache).

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';
import 'package:open_memex_app/src/mind_map/mind_map_layout.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';

import 'mind_map_layout_fixtures.dart';

const _phoneBody = '- Alpha\n  - one\n  - two\n  - three\n- Bravo\n';

/// Unique texts, no folds: nine visible nodes with the title.
const _countBody =
    '- Alpha\n'
    '  - Alpha one\n'
    '  - Alpha two\n'
    '    - Alpha two deep\n'
    '- Bravo\n'
    '  - Bravo one\n'
    '- Charlie\n'
    '  - Charlie one\n';

const _countTitle = 'Counting';

List<String> _allTexts(MindMapDocument doc) => [
  doc.central.text,
  for (final n in doc.nodes) n.text,
];

void main() {
  group('phone metrics (R39, R91)', () {
    test('phone cards are 34 tall with a 10 gap and a pitch of at least 44 at text scale 1 and 2', () {
      const phone = MindMapMetrics.phone;
      expect(phone.node.height, 34);
      expect(phone.mainBranch.height, 40);
      expect(phone.central.height, 54);
      expect(phone.siblingGap, 10);
      expect(phone.mainBranchGap, 20);
      expect(phone.centralGap, 40);
      expect(phone.levelGap, 36);
      expect(phone.node.fontSize, 14);
      expect(phone.mainBranch.fontSize, 15);

      final doc = MindMapDocument.parse('Phone', _phoneBody);
      for (final scale in [1.0, 2.0]) {
        final layout = layoutWith(
          doc,
          metrics: phone,
          measure: FakeMeasure(scale: scale),
        );
        final one = cardOf(layout, doc, 'one').rect;
        final two = cardOf(layout, doc, 'two').rect;
        final three = cardOf(layout, doc, 'three').rect;
        final why = 'text scale $scale';
        expect(two.top - one.bottom, closeTo(10, 0.01), reason: why);
        expect(three.top - two.bottom, closeTo(10, 0.01), reason: why);
        expect(
          two.center.dy - one.center.dy,
          greaterThanOrEqualTo(44),
          reason: why,
        );
        expect(one.height, greaterThanOrEqualTo(34), reason: why);
        expect(one.height, greaterThanOrEqualTo(16 * scale), reason: why);
        if (scale == 1.0) {
          expect(one.height, closeTo(34, 0.01));
          expect(cardOf(layout, doc, 'Alpha').rect.height, closeTo(40, 0.01));
          expect(cardOf(layout, doc, 'Phone').rect.height, closeTo(54, 0.01));
          final alpha = cardOf(layout, doc, 'Alpha').rect;
          final central = cardOf(layout, doc, 'Phone').rect;
          expect(alpha.left, closeTo(central.right + 40, 0.01));
          expect(one.left, closeTo(alpha.right + 36, 0.01));
          expect(alpha.width, closeTo(13 + 5 * 7 + 13, 0.01));
        }
      }
    });
  });

  test('desktop metrics are the board numbers', () {
    const d = MindMapMetrics.desktop;
    expect(
      [d.central.height, d.mainBranch.height, d.node.height],
      [54, 38, 32],
    );
    expect([d.central.padX, d.mainBranch.padX, d.node.padX], [26.8, 13, 13]);
    expect([d.central.radius, d.mainBranch.radius, d.node.radius], [12, 9, 8]);
    expect(
      [d.central.font, d.mainBranch.font, d.node.font],
      [MindMapFont.serif, MindMapFont.sans, MindMapFont.sans],
    );
    expect(
      [d.central.fontSize, d.mainBranch.fontSize, d.node.fontSize],
      [22, 15, 14],
    );
    expect(d.siblingGap, 12);
    expect(d.mainBranchGap, 24);
    expect(d.centralGap, 48);
    expect(d.levelGap, 44);
    expect(d.elbowRadius, 10);
    expect(d.mainStroke, 2);
    expect(d.stroke, 1.5);
    expect(d.borderWidth, 1);
    expect(d.taskIconSize, 15);
    expect(d.markerIconSize, 13);
    expect(d.badgeHeight, 15);
    expect(d.badgeRadius, 7.5);
    expect(d.badgeFontSize, 10.5);
    // Phone shares the strokes and radius.
    expect(MindMapMetrics.phone.elbowRadius, 10);
    expect(MindMapMetrics.phone.stroke, 1.5);
  });

  group('measurer call counts (TD9)', () {
    test('the first layout measures each visible node once', () {
      final doc = MindMapDocument.parse(_countTitle, _countBody);
      final measure = FakeMeasure();
      layoutWith(doc, measure: measure);
      expect(measure.texts..sort(), _allTexts(doc)..sort());
      expect(measure.calls, contains('$_countTitle|central'));
      expect(measure.calls, contains('Alpha|mainBranch'));
      expect(measure.calls, contains('Alpha two deep|node'));
    });

    test('a re-layout with no change measures no node', () {
      final doc = MindMapDocument.parse(_countTitle, _countBody);
      final measure = FakeMeasure();
      final measurer = MindMapMeasurer(measure.call);
      const vs = MindMapViewState();
      layoutMindMap(doc, vs, MindMapMetrics.desktop, measurer);
      expect(measure.calls, hasLength(9));
      // The same map parsed again (new node objects), and a fold toggle.
      final again = MindMapDocument.parse(_countTitle, _countBody);
      final layout = layoutMindMap(again, vs, MindMapMetrics.desktop, measurer);
      layoutMindMap(
        again,
        const MindMapViewState(
          collapsed: [
            ['Alpha'],
          ],
        ).forDocument(again),
        MindMapMetrics.desktop,
        measurer,
      );
      expect(measure.calls, hasLength(9));
      expect(layout.nodes, hasLength(9));
    });

    test('one changed node text measures exactly that node', () {
      final doc = MindMapDocument.parse(_countTitle, _countBody);
      final measure = FakeMeasure();
      final measurer = MindMapMeasurer(measure.call);
      const vs = MindMapViewState();
      layoutMindMap(doc, vs, MindMapMetrics.desktop, measurer);
      measure.calls.clear();
      final changed = MindMapDocument.parse(
        _countTitle,
        _countBody.replaceFirst('Bravo one', 'Bravo one, renamed'),
      );
      final layout = layoutMindMap(
        changed,
        vs,
        MindMapMetrics.desktop,
        measurer,
      );
      expect(measure.calls, ['Bravo one, renamed|node']);
      expect(
        cardOf(layout, changed, 'Bravo one, renamed').rect.width,
        closeTo(13 + 18 * 7 + 13, 0.01),
      );
    });

    test('a role change measures that node again', () {
      final doc = MindMapDocument.parse(_countTitle, _countBody);
      final measure = FakeMeasure();
      final measurer = MindMapMeasurer(measure.call);
      const vs = MindMapViewState();
      layoutMindMap(doc, vs, MindMapMetrics.desktop, measurer);
      measure.calls.clear();
      // "Charlie one" outdented to a main branch.
      final moved = MindMapDocument.parse(
        _countTitle,
        _countBody.replaceFirst('  - Charlie one', '- Charlie one'),
      );
      layoutMindMap(moved, vs, MindMapMetrics.desktop, measurer);
      expect(measure.calls, ['Charlie one|mainBranch']);
    });

    test('a text scale change measures every visible node', () {
      final doc = MindMapDocument.parse(_countTitle, _countBody);
      final first = FakeMeasure();
      layoutWith(doc, measure: first);
      // The widget layer builds a new measurer for the new text scale.
      final scaled = FakeMeasure(scale: 2);
      final layout = layoutWith(doc, measure: scaled);
      expect(scaled.texts..sort(), _allTexts(doc)..sort());
      expect(
        cardOf(layout, doc, 'Alpha one').rect.width,
        closeTo(13 + 9 * 7 * 2 + 13, 0.01),
      );
    });

    test('folded away nodes are never measured', () {
      final doc = MindMapDocument.parse(_countTitle, _countBody);
      final measure = FakeMeasure();
      final measurer = MindMapMeasurer(measure.call);
      final folded = const MindMapViewState(
        collapsed: [
          ['Alpha'],
        ],
      ).forDocument(doc);
      layoutMindMap(doc, folded, MindMapMetrics.desktop, measurer);
      expect(measure.texts, isNot(contains('Alpha one')));
      expect(measure.texts, isNot(contains('Alpha two')));
      expect(measure.texts, isNot(contains('Alpha two deep')));
      expect(measure.texts, containsAll(['Alpha', 'Bravo one', 'Charlie one']));
      expect(measure.texts.where((t) => t == 'Alpha'), hasLength(1));
      // A folded central node measures only itself.
      final centralOnly = FakeMeasure();
      layoutWith(
        doc,
        viewState: const MindMapViewState(collapsed: [<String>[]]),
        measure: centralOnly,
      );
      expect(centralOnly.texts, [_countTitle]);
      // Unfolding measures the newly visible nodes, once each.
      measure.calls.clear();
      layoutMindMap(
        doc,
        const MindMapViewState(),
        MindMapMetrics.desktop,
        measurer,
      );
      expect(measure.texts..sort(), [
        'Alpha one',
        'Alpha two',
        'Alpha two deep',
      ]);
    });
  });

  test('two nodes with the same text and role are measured once and a different role again', () {
    final doc = MindMapDocument.parse(
      'Twins',
      '- same\n  - same\n  - same\n- other\n  - same\n',
    );
    final measure = FakeMeasure();
    layoutWith(doc, measure: measure);
    // Main branch "same" once; the three child "same" cards share one call.
    expect(measure.calls.where((c) => c == 'same|mainBranch'), hasLength(1));
    expect(measure.calls.where((c) => c == 'same|node'), hasLength(1));
  });
}
