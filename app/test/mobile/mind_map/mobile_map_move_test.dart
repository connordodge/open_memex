// WI #374 (C4, Spec #349 R36, R64, R89; design pack
// design/348-mind-maps/packs/374.md P3b): the phone Move… sheet (the no-drag
// path) and the VoiceOver custom actions on each node's semantics box.
//
// Move… lists five rows with the target or the reason each is disabled;
// a row runs A2's command through A4's controller (one save, one undo step),
// closes the sheet and shows the move snackbar. The same enabled rows are
// the node's custom actions, announced `<label>, <detail>` (pack P3b);
// disabled rows are not offered.
//
// The default map is boards D1/P2's (index keys in `mobile_map_pump.dart`):
// Where to stay 1, Eat & drink 2 (Pastéis de nata 2.0 with two children,
// Time Out Market 2.1, the last child), See 3. Invented note text only.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_pump.dart';
import '../../support/wi374_map_menus.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The default body with Time Out Market indented under Pastéis de nata.
String get _indentedBody => lisbonBody(ginjinha: false).replaceFirst(
  '    - Belém bakery\n  - Time Out Market\n',
  '    - Belém bakery\n    - Time Out Market\n',
);

void main() {
  holdFontFetches();

  group('AC8 Move rows', () {
    testWidgets(
      'Move on Time Out Market lists each row with its target or its disabled reason',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        await wi374OpenMove(rig, '2.1');

        expect(
          rig.textsUnder(find.byType(MaterialApp)),
          contains('Move “Time Out Market”'),
        );
        expect(wi374Texts(rig, 'mobile-map-move-up'), [
          'Move up',
          'above Pastéis de nata',
        ]);
        expect(wi374Texts(rig, 'mobile-map-move-down'), [
          'Move down',
          'already last',
        ]);
        expect(wi374Texts(rig, 'mobile-map-move-indent'), [
          'Indent',
          'into Pastéis de nata',
        ]);
        expect(wi374Texts(rig, 'mobile-map-move-outdent'), [
          'Outdent',
          'after Eat & drink',
        ]);
        expect(wi374Texts(rig, 'mobile-map-move-side'), [
          'Switch side',
          'main branches only',
        ]);
        expect(wi374Enabled(tester, 'mobile-map-move-up'), isTrue);
        expect(wi374Enabled(tester, 'mobile-map-move-down'), isFalse);
        expect(wi374Enabled(tester, 'mobile-map-move-indent'), isTrue);
        expect(wi374Enabled(tester, 'mobile-map-move-outdent'), isTrue);
        expect(wi374Enabled(tester, 'mobile-map-move-side'), isFalse);

        final tops = [for (final k in wi374MoveRows) wi374Top(tester, k)];
        for (var i = 1; i < tops.length; i++) {
          expect(tops[i] - tops[i - 1], closeTo(48, 1), reason: 'rows 48');
        }
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'Move on a first child reads already first and below its sibling and no sibling above',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        await wi374OpenMove(rig, '2.0');

        expect(wi374Texts(rig, 'mobile-map-move-up'), [
          'Move up',
          'already first',
        ]);
        expect(wi374Texts(rig, 'mobile-map-move-down'), [
          'Move down',
          'below Time Out Market',
        ]);
        expect(wi374Texts(rig, 'mobile-map-move-indent'), [
          'Indent',
          'no sibling above',
        ]);
        expect(wi374Enabled(tester, 'mobile-map-move-up'), isFalse);
        expect(wi374Enabled(tester, 'mobile-map-move-down'), isTrue);
        expect(wi374Enabled(tester, 'mobile-map-move-indent'), isFalse);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'Move on a main branch reads already a main branch for Outdent',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        await wi374OpenMove(rig, '2');
        expect(wi374Texts(rig, 'mobile-map-move-outdent'), [
          'Outdent',
          'already a main branch',
        ]);
        expect(wi374Enabled(tester, 'mobile-map-move-outdent'), isFalse);
        expect(wi374Texts(rig, 'mobile-map-move-up'), [
          'Move up',
          'above Where to stay',
        ]);
        expect(wi374Texts(rig, 'mobile-map-move-down'), [
          'Move down',
          'below See',
        ]);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets('a disabled Move row sends nothing and keeps the sheet', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      await wi374OpenMove(rig, '2.1');
      await wi374TapAnyway(tester, 'mobile-map-move-down');
      await wi374TapAnyway(tester, 'mobile-map-move-side');
      await rig.fireDebounce();
      expect(rig.patches(), isEmpty);
      expect(rig.ms().canUndo, isFalse);
      expect(rig.byKey('mobile-map-move-up'), findsOneWidget);
    }, variant: _ios);
  });

  group('AC9 Indent', () {
    testWidgets(
      'Indent makes Time Out Market the last child of Pasteis de nata in one PATCH and one undo step',
      (tester) async {
        final rig = await pumpMobileMap(tester, animation: wi374Animation);
        await wi374OpenMove(rig, '2.1');
        await rig.tapKey('mobile-map-move-indent');

        expect(rig.byKey('mobile-map-move-up'), findsNothing, reason: 'closed');
        expect(rig.byKey(wi374NodeMenu), findsNothing);
        expect(rig.byKey(wi374Snackbar), findsOneWidget, reason: 'snackbar');
        expect(wi374SnackbarMessage(rig), 'Moved “Time Out Market”');

        await rig.fireDebounce();
        final patches = rig.patches();
        expect(patches, hasLength(1));
        expect(patches.single['content_md'], _indentedBody);
        final eat = rig.ms().doc.central.children[2];
        expect(eat.children.map((n) => n.text), ['Pastéis de nata']);
        expect(eat.children.first.children.last.text, 'Time Out Market');

        expect(rig.ms().undoLabel, 'Indent “Time Out Market”');
        rig.map().undo();
        await rig.settle();
        expect(rig.ms().canUndo, isFalse, reason: 'exactly one step');
        await rig.fireDebounce();
        expect(rig.notes.notes[mobileMapId]!.body, lisbonBody(ginjinha: false));
      },
      variant: _ios,
    );

    testWidgets(
      'two semantics taps on a Move row in one frame move once and keep the map',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester, animation: wi374Animation);
        await wi374OpenMove(rig, '2.1');
        wi374DoubleSemanticsTap(tester, 'mobile-map-move-up');
        await rig.settle();
        expect(rig.view, findsOneWidget, reason: 'one pop, not two');
        expect(rig.byKey('mobile-map-move-up'), findsNothing, reason: 'closed');
        await rig.fireDebounce();
        expect(rig.patches(), hasLength(1));
        expect(rig.ms().undoLabel, 'Move “Time Out Market”');
        rig.map().undo();
        await rig.settle();
        expect(rig.ms().canUndo, isFalse, reason: 'one undo step in all');
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets('Move up swaps with the sibling above and closes the sheet', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester, animation: wi374Animation);
      await wi374OpenMove(rig, '2.1');
      await rig.tapKey('mobile-map-move-up');
      await rig.fireDebounce();
      final eat = rig.ms().doc.central.children[2];
      expect(eat.children.map((n) => n.text), [
        'Time Out Market',
        'Pastéis de nata',
      ]);
      expect(rig.patches(), hasLength(1));
      expect(rig.ms().undoLabel, 'Move “Time Out Market”');
      expect(rig.byKey('mobile-map-move-up'), findsNothing);
      expect(wi374SnackbarMessage(rig), 'Moved “Time Out Market”');
    }, variant: _ios);

    testWidgets('Outdent puts Time Out Market after Eat and drink', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      await wi374OpenMove(rig, '2.1');
      await rig.tapKey('mobile-map-move-outdent');
      await rig.fireDebounce();
      final mains = rig.ms().doc.central.children.map((n) => n.text).toList();
      expect(
        mains.indexOf('Time Out Market'),
        mains.indexOf('Eat & drink') + 1,
      );
      expect(rig.patches(), hasLength(1));
      expect(rig.ms().undoLabel, 'Outdent “Time Out Market”');
    }, variant: _ios);

    testWidgets('Move down swaps with the sibling below', (tester) async {
      final rig = await pumpMobileMap(tester);
      await wi374OpenMove(rig, '2.0');
      await rig.tapKey('mobile-map-move-down');
      await rig.fireDebounce();
      final eat = rig.ms().doc.central.children[2];
      expect(eat.children.map((n) => n.text), [
        'Time Out Market',
        'Pastéis de nata',
      ]);
      expect(rig.patches(), hasLength(1));
    }, variant: _ios);
  });

  group('AC10 Switch side', () {
    testWidgets(
      'on a main branch in Right layout Switch side is disabled with Right layout',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(
          tester,
          viewState: lisbonViewState(MindMapLayoutStyle.right),
        );
        await wi374OpenMove(rig, '2');
        expect(wi374Texts(rig, 'mobile-map-move-side'), [
          'Switch side',
          'Right layout',
        ]);
        expect(wi374Enabled(tester, 'mobile-map-move-side'), isFalse);
        await wi374TapAnyway(tester, 'mobile-map-move-side');
        await rig.fireDebounce();
        expect(rig.patches(), isEmpty);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'in Balanced Switch side names the other side and writes only the sides entry',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        await rig.selectNode('2');
        final onLeft = rig.rectOf('2').center.dx < rig.rectOf('c').center.dx;
        final other = onLeft ? 'right' : 'left';
        await wi374ReopenNodeMenu(rig);
        await rig.tapKey('mobile-map-node-move');

        expect(wi374Texts(rig, 'mobile-map-move-side'), [
          'Switch side',
          'to the $other side',
        ]);
        expect(wi374Enabled(tester, 'mobile-map-move-side'), isTrue);
        await rig.tapKey('mobile-map-move-side');
        await rig.fireDebounce();

        final patch = rig.patches().single;
        expect(patch['content_md'], lisbonBody(ginjinha: false));
        final mindMap = patch['mind_map']! as Map<String, Object?>;
        expect(mindMap['sides'], {'Eat & drink': other});
        final nowLeft = rig.rectOf('2').center.dx < rig.rectOf('c').center.dx;
        expect(nowLeft, !onLeft, reason: 'the branch moved sides');
        expect(rig.ms().undoLabel, 'Switch “Eat & drink” to the $other side');
        semantics.dispose();
      },
      variant: _ios,
    );
  });

  group('AC11 VoiceOver custom actions', () {
    testWidgets(
      'a node semantics box lists exactly its enabled Move rows as custom actions',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        await rig.actualSizeOn('2.1');

        expect(
          wi374CustomActions(tester, '2.1'),
          unorderedEquals([
            'Move up, above Pastéis de nata',
            'Indent, into Pastéis de nata',
            'Outdent, after Eat & drink',
          ]),
        );
        expect(wi374CustomActions(tester, 'c'), isEmpty, reason: 'central');
        final first = [
          for (final l in wi374CustomActions(tester, '2.0')) l.split(',').first,
        ];
        expect(first, unorderedEquals(['Move down', 'Outdent']));
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets('a main branch in Balanced offers Switch side but no Outdent', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final rig = await pumpMobileMap(tester);
      await rig.actualSizeOn('2');
      final labels = [
        for (final l in wi374CustomActions(tester, '2')) l.split(',').first,
      ];
      expect(
        labels,
        unorderedEquals(['Move up', 'Move down', 'Indent', 'Switch side']),
      );
      semantics.dispose();
    }, variant: _ios);

    testWidgets(
      'performing Indent through the semantics owner runs the same move as the row',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        await rig.actualSizeOn('2.1');

        wi374PerformCustom(tester, '2.1', 'Indent');
        await rig.settle();
        await rig.fireDebounce();

        final patches = rig.patches();
        expect(patches, hasLength(1));
        expect(patches.single['content_md'], _indentedBody);
        expect(rig.ms().undoLabel, 'Indent “Time Out Market”');
        rig.map().undo();
        await rig.settle();
        expect(rig.ms().canUndo, isFalse, reason: 'one undo step');
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'performing Move up through the semantics owner swaps with the sibling above',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        await rig.actualSizeOn('2.1');
        wi374PerformCustom(tester, '2.1', 'Move up');
        await rig.settle();
        await rig.fireDebounce();
        final eat = rig.ms().doc.central.children[2];
        expect(eat.children.first.text, 'Time Out Market');
        expect(rig.patches(), hasLength(1));
        semantics.dispose();
      },
      variant: _ios,
    );
  });

  group('AC22 Move rows are VoiceOver leaf buttons', () {
    testWidgets(
      'every Move row is one VoiceOver button with its label and no child nodes',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        await wi374OpenMove(rig, '2.1');
        const labels = [
          'Move up',
          'Move down',
          'Indent',
          'Outdent',
          'Switch side',
        ];
        for (final (i, key) in wi374MoveRows.indexed) {
          wi374ExpectLeafButton(tester, key, labels[i]);
        }
        semantics.dispose();
      },
      variant: _ios,
    );
  });
}
