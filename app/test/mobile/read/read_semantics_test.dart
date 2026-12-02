// WI #260 (B3): the read view's VoiceOver nodes, one by one. Each control is
// one leaf node (no child nodes) labelled exactly by its text, carries its
// own role flag and answers the tap action, and the body node that enters
// Edit holds no child text. Read as the user's screen reader sees them
// (pack 260 "VoiceOver"; AC 6, 7, 9, 10, 11).
import 'dart:ui' show CheckedState;

import 'package:flutter/rendering.dart' show RenderSemanticsAnnotations;
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_read_rig.dart';
import '../../support/mobile_shell_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The finder of the semantics node whose label is exactly [label] and
/// that answers tap.
FinderBase<SemanticsNode> _exactFinder(String label) =>
    find.semantics.byPredicate((node) {
      final data = node.getSemanticsData();
      return data.label == label && data.hasAction(SemanticsAction.tap);
    });

SemanticsNode _exact(WidgetTester tester, String label) {
  final nodes = _exactFinder(label).evaluate().toList();
  if (nodes.length != 1) {
    final all = find.semantics
        .byPredicate((n) => n.getSemanticsData().hasAction(SemanticsAction.tap))
        .evaluate()
        .map((n) => '"${n.getSemanticsData().label}"')
        .join(', ');
    fail('one tappable node labelled "$label"; tappable nodes: $all');
  }
  return nodes.single;
}

/// Activates the node labelled exactly [label] as VoiceOver does.
Future<void> _activate(WidgetTester tester, String label) async {
  tester.semantics.performAction(_exactFinder(label), SemanticsAction.tap);
  await settleMobile(tester);
}

void _expectLeaf(SemanticsNode node, {required bool link, bool? button}) {
  final flags = node.getSemanticsData().flagsCollection;
  expect(node.childrenCount, 0, reason: 'a leaf node');
  expect(flags.isLink, link, reason: 'link flag');
  if (button != null) expect(flags.isButton, button, reason: 'button flag');
}

void main() {
  holdFontFetches();

  group('read view VoiceOver nodes', () {
    testWidgets(
      'a task checkbox is one checked leaf that toggles on activate',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);

        final open = _exact(tester, 'Order more rye flour');
        final done = _exact(tester, 'Label the jar with the feed time');
        _expectLeaf(open, link: false, button: false);
        _expectLeaf(done, link: false, button: false);
        expect(
          open.getSemanticsData().flagsCollection.isChecked,
          CheckedState.isFalse,
        );
        expect(
          done.getSemanticsData().flagsCollection.isChecked,
          CheckedState.isTrue,
        );

        await _activate(tester, 'Order more rye flour');

        expect(rig.saves(readNoteId), hasLength(1));
        expect(rig.contentMd, contains('- [x] Order more rye flour'));
        expect(
          _exact(
            tester,
            'Order more rye flour',
          ).getSemanticsData().flagsCollection.isChecked,
          CheckedState.isTrue,
          reason: 'the node follows the text',
        );
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'the read body node enters Edit on activate and holds no child text',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);

        final body = find.semantics
            .byPredicate((n) => n.getSemanticsData().hint == 'Edit')
            .evaluate()
            .toList();
        expect(body, hasLength(1), reason: 'one node with the Edit hint');
        final data = body.single.getSemanticsData();
        expect(data.hasAction(SemanticsAction.tap), isTrue);
        expect(data.label, isEmpty, reason: 'children keep their own nodes');

        tester.semantics.performAction(
          find.semantics.byPredicate(
            (n) => n.getSemanticsData().hint == 'Edit',
          ),
          SemanticsAction.tap,
        );
        await settleMobile(tester);

        expect(shown(find.byKey(editorStandInKey(readNoteId))), findsOneWidget);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'the read body Edit node is a semantics container that keeps its children as separate nodes',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);

        final edit = find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.hint == 'Edit',
        );
        expect(
          edit,
          findsOneWidget,
          reason: 'one Semantics with the Edit hint',
        );
        final render = tester.renderObject<RenderSemanticsAnnotations>(edit);
        expect(
          render.container,
          isTrue,
          reason: 'its own node, never merged into an ancestor',
        );
        expect(
          render.explicitChildNodes,
          isTrue,
          reason: 'each text block and control keeps its own node',
        );

        final body = find.semantics
            .byPredicate((n) => n.getSemanticsData().hint == 'Edit')
            .evaluate()
            .single;
        expect(
          body.childrenCount,
          greaterThan(1),
          reason: 'the blocks are children of the body node',
        );
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'a footer topic and tag are link leaves that open on activate',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        await rig.reveal(
          tester,
          find.textContaining('#weekly', findRichText: true),
        );

        _expectLeaf(_exact(tester, 'Baking'), link: true);
        _expectLeaf(_exact(tester, '#fermentation'), link: true);

        await _activate(tester, 'Baking');
        expect(rig.state.visibleNoteId, bakingNoteId);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets('a footer tag opens its tag notes screen on activate', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final rig = await pumpMobileRead(tester);
      await rig.openNote(tester, readNoteId);
      await rig.reveal(
        tester,
        find.textContaining('#weekly', findRichText: true),
      );

      await _activate(tester, '#weekly');

      expect(rig.state.tab, MobileTab.tags);
      semantics.dispose();
    }, variant: _ios);

    testWidgets(
      'a backlink row is a link leaf that opens its note on activate',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        final last = readBacklinks.last;
        await rig.reveal(
          tester,
          find.textContaining(last.excerpt, findRichText: true),
        );

        final row = _exact(tester, '${last.title}, ${last.excerpt}');
        _expectLeaf(row, link: true);

        await _activate(tester, '${last.title}, ${last.excerpt}');

        expect(rig.state.visibleNoteId, last.id);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'an excerpt day is a link leaf that opens the day on activate',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileRead(tester);
        await rig.openNote(tester, readNoteId);
        await rig.reveal(tester, find.text('2026-11-28', findRichText: true));

        final day = _exact(tester, '2026-11-28');
        _expectLeaf(day, link: true);

        await _activate(tester, '2026-11-28');

        expect(rig.state.visibleNoteId, day28NoteId);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets('Retry is a button leaf that refetches on activate', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final rig = await pumpMobileRead(tester, image: false);
      await rig.openNote(tester, photoNoteId);

      final retry = _exact(tester, 'Retry');
      _expectLeaf(retry, link: false, button: true);

      await _activate(tester, 'Retry');

      expect(rig.attachmentGets(readImagePath), hasLength(2));
      semantics.dispose();
    }, variant: _ios);
  });
}
