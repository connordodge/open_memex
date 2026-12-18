// WI #372 (C2, Spec #349 R37, R52, R53, R54; rulings D9, D18, D20; lead
// ruling A5 Q1): the phone map over the editor's save path. A save conflict
// on a line both devices changed shows the conflict banner (Key
// `mobile-map-conflict`) whose Resolve opens Text view's conflict view and
// whose Reload takes the server's copy; a change found by the poller reflows
// the map, keeps the selection by node-text path and clears the undo history
// (the device's own echo does not); offline, a fold shows at once and queues
// in the unsent store (`format: 1`, with its `mindMap`) until the server is
// back; the reflow animates over the config's duration unless motion is
// reduced, and keeps the selected node in view.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mind_map_animation_config.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart'
    show MindMapViewport;

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_pump.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _banner = Key('mobile-map-conflict');

/// Taps the task box of Book by Friday (1.1), a body change pending, then
/// another device stores the same line changed (unseen by the poller), and
/// the debounced save meets it as a conflict.
Future<void> _conflictOnBookByFriday(MobileMapRig rig) async {
  final stored = rig.notes.notes[mobileMapId]!.body;
  await rig.actualSizeOn('1.1');
  final card = rig.rectOf('1.1');
  await rig.tester.tapAt(Offset(card.left + 20.5, card.center.dy));
  await rig.settle();
  expect(rig.editorState.contentMd, contains('  - [x] Book by Friday\n'));
  rig.notes.foreignWrite(
    mobileMapId,
    body: stored.replaceFirst(
      '  - [ ] Book by Friday\n',
      '  - [ ] Book by Thursday\n',
    ),
    bumpRevision: false,
  );
  await rig.fireDebounce();
  await rig.settle();
  expect(rig.editorState.status, SaveStatus.conflict);
}

/// A Right-layout map whose second main branch (Omega) is pushed far down
/// when Alpha gains twenty children.
const _alphaOmega = '- Alpha\n  - a1\n- Omega\n  - o1\n';

String _alphaWithTwenty() =>
    '- Alpha\n'
    '${[for (var i = 1; i <= 20; i++) '  - a$i\n'].join()}'
    '- Omega\n  - o1\n';

const _right = MindMapViewState(layout: MindMapLayoutStyle.right);

void main() {
  holdFontFetches();

  group('AC17 the conflict banner', () {
    testWidgets(
      'a save conflict on a line both sides changed shows the conflict banner naming the node',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        expect(find.byKey(_banner), findsNothing);

        await _conflictOnBookByFriday(rig);

        expect(find.byKey(_banner).hitTestable(), findsOneWidget);
        final texts = rig.textsUnder(find.byKey(_banner));
        expect(
          texts,
          contains('Not saved: “Book by Friday” changed on another device'),
        );
        expect(
          texts,
          contains(
            'Both edits touched the same line. Your change is kept here '
            'until you choose.',
          ),
        );
        expect(
          find.byKey(const Key('mobile-map-conflict-resolve')),
          findsOneWidget,
        );
        expect(
          rig.textsUnder(find.byKey(const Key('mobile-map-conflict-resolve'))),
          contains('Resolve in Text view'),
        );
        expect(
          rig.textsUnder(find.byKey(const Key('mobile-map-conflict-reload'))),
          contains('Reload'),
        );
        // Over the map: the map stays drawn beneath.
        expect(rig.view.hitTestable(), findsOneWidget);
        expect(
          find.descendant(of: rig.view, matching: find.byKey(_banner)),
          findsOneWidget,
        );
      },
      variant: _ios,
    );

    testWidgets(
      'Resolve in Text view switches to Text view where the phone conflict view shows',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await _conflictOnBookByFriday(rig);
        final loads = rig.editor.loads.length;

        await rig.tapKey('mobile-map-conflict-resolve');

        expect(rig.view.hitTestable(), findsNothing, reason: 'Text view');
        expect(
          find.byKey(const Key('mobile-conflict-copy')).hitTestable(),
          findsOneWidget,
        );
        expect(rig.editor.loads.length, loads, reason: 'no loadNote (D10)');
        expect(rig.editorState.status, SaveStatus.conflict);
      },
      variant: _ios,
    );

    testWidgets(
      'Reload drops the local change shows the server body and removes the banner',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        await _conflictOnBookByFriday(rig);
        final server = rig.notes.notes[mobileMapId]!.body;

        await rig.tapKey('mobile-map-conflict-reload');

        expect(rig.editor.reloads, 1, reason: 'the existing reload path');
        expect(find.byKey(_banner), findsNothing);
        expect(rig.editorState.contentMd, server);
        expect(rig.editorState.status, isNot(SaveStatus.conflict));
        expect(rig.labelOf('1.1'), 'Book by Thursday, level 2, task, not done');
        await rig.fireDebounce();
        final sent = rig.patches().length;
        await rig.fireDebounce();
        expect(rig.patches().length, sent, reason: 'nothing left to save');
        semantics.dispose();
      },
      variant: _ios,
    );
  });

  group('AC18 live updates', () {
    testWidgets(
      'a server change found by the poller reflows the map keeps the selection by text path and empties the undo history',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.selectNode('4');
        await rig.tapFold();
        await rig.fireDebounce();
        await rig.poll();
        await rig.selectNode('2.0');
        expect(rig.ms().canUndo, isTrue);
        final stored = rig.notes.notes[mobileMapId]!.body;

        rig.notes.foreignWrite(mobileMapId, body: '- Arrival day\n$stored');
        await rig.poll();

        expect(rig.editorState.contentMd, startsWith('- Arrival day\n'));
        expect(mapNode('0'), findsOneWidget);
        expect(rig.textsUnder(rig.sheet), contains('Pastéis de nata'));
        expect(rig.ms().selection, [
          3,
          0,
        ], reason: 'same node-text path (Eat & drink › Pastéis de nata)');
        expect(mapNode('3.0.0'), findsOneWidget, reason: 'reflowed');
        expect(rig.ms().canUndo, isFalse, reason: 'history cleared');
        expect(rig.ms().undoLabel, isNull);
      },
      variant: _ios,
    );

    testWidgets('the device own saved echo leaves the undo history as it was', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      await rig.selectNode('2.0');
      await rig.tapFold();
      await rig.fireDebounce();
      expect(rig.patches(), hasLength(1));
      final revision = rig.editorState.externalRevision;
      final gets = rig.gets();

      // The save bumped the server's revision: the poller reads the note
      // back (the echo).
      await rig.poll();
      await rig.poll();

      expect(rig.gets(), greaterThan(gets), reason: 'the poller read it');
      expect(rig.editorState.externalRevision, revision);
      expect(rig.ms().canUndo, isTrue);
      expect(rig.ms().undoLabel, 'Fold “Pastéis de nata”');
      expect(rig.ms().selection, [2, 0]);
    }, variant: _ios);
  });

  group('AC18 live glow and label (R53, pack 372)', () {
    const label = Key('mind-map-live-label');
    const alpha = '- Alpha\n  - a1\n';
    const withA2 = '- Alpha\n  - a1\n  - a2\n';
    const withA3 = '- Alpha\n  - a1\n  - a2\n  - a3\n';

    Future<MobileMapRig> pump(
      WidgetTester tester, {
      bool reduceMotion = true,
    }) => pumpMobileMap(
      tester,
      title: 'Plan',
      body: alpha,
      viewState: _right,
      reduceMotion: reduceMotion,
    );

    double opacityOfLabel(WidgetTester tester) => tester
        .widget<Opacity>(
          find.ancestor(of: find.byKey(label), matching: find.byType(Opacity)),
        )
        .opacity;

    testWidgets(
      'a node another device adds shows the updated label beside it for three seconds and then the label goes',
      (tester) async {
        final rig = await pump(tester);
        expect(find.byKey(label), findsNothing, reason: 'nothing live yet');
        final before = rig.viewport()!;

        rig.notes.foreignWrite(mobileMapId, body: withA2);
        await rig.poll();

        expect(mapNode('0.1'), findsOneWidget, reason: 'the map reflowed');
        expect(find.byKey(label), findsOneWidget);
        expect(find.text('updated · just now'), findsOneWidget);
        final card = rig.rectOf('0.1');
        final chip = tester.getRect(find.byKey(label));
        // The test font's wide cards leave no room at the node's right.
        expect(card.right + 14 + 150, greaterThan(rig.viewRect.width));
        expect(chip.left, closeTo(card.left, 0.5), reason: 'under the node');
        expect(chip.top, closeTo(card.bottom + 6, 0.5), reason: '6 under');
        expect(opacityOfLabel(tester), 1.0);

        await rig.advance(const Duration(milliseconds: 2999));
        expect(find.byKey(label), findsOneWidget, reason: 'still glowing');
        rig.clock.advance(const Duration(milliseconds: 1));
        await tester.pump();
        expect(find.byKey(label), findsNothing, reason: 'Reduce Motion: gone');
        expect(rig.ms().selection, isNull);
        expect(rig.viewport()!.zoom, before.zoom, reason: 'never zooms');
      },
      variant: _ios,
    );

    testWidgets(
      'without Reduce Motion the label fades over 300 ms after the three seconds and then goes',
      (tester) async {
        final rig = await pump(tester, reduceMotion: false);
        rig.notes.foreignWrite(mobileMapId, body: withA2);
        await rig.poll();
        expect(find.byKey(label), findsOneWidget);

        await rig.advance(const Duration(milliseconds: 2999));
        expect(find.byKey(label), findsOneWidget);
        expect(opacityOfLabel(tester), 1.0, reason: 'no fade before 3 s');

        rig.clock.advance(const Duration(milliseconds: 1));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        expect(find.byKey(label), findsOneWidget, reason: 'fading');
        expect(opacityOfLabel(tester), closeTo(0.5, 0.15));

        await tester.pump(const Duration(milliseconds: 160));
        await tester.pump();
        expect(find.byKey(label), findsNothing, reason: 'faded out');
      },
      variant: _ios,
    );

    testWidgets(
      'the label sits 6 pt under the node when there is no room at its right',
      (tester) async {
        final rig = await pump(tester);
        rig.notes.foreignWrite(mobileMapId, body: withA2);
        await rig.poll();
        final width = rig.viewRect.width;
        final vp = rig.viewport()!;

        // The node's right edge 1 pt inside the room the label needs (14 +
        // its 150 pt), then 1 pt past it.
        for (final (shift, right) in [(-1.0, true), (1.0, false)]) {
          final card = rig.rectOf('0.1');
          final dx = width - 14 - 150 + shift - card.right;
          rig.viewportApi().set(
            MindMapViewport(
              offset: rig.viewport()!.offset + Offset(dx, 0),
              zoom: vp.zoom,
            ),
          );
          await tester.pump();
          final moved = rig.rectOf('0.1');
          final chip = tester.getRect(find.byKey(label));
          if (right) {
            expect(chip.left, closeTo(moved.right + 14, 0.5));
            expect(chip.center.dy, closeTo(moved.center.dy, 0.5));
          } else {
            expect(chip.left, closeTo(moved.left, 0.5));
            expect(chip.top, closeTo(moved.bottom + 6, 0.5));
          }
        }
      },
      variant: _ios,
    );

    testWidgets(
      'the label goes with the glow set a second live change replaces and its three seconds start again',
      (tester) async {
        final rig = await pump(tester);
        rig.notes.foreignWrite(mobileMapId, body: withA2);
        await rig.poll();
        expect(find.byKey(label), findsOneWidget);
        final first = tester.getRect(find.byKey(label));

        rig.notes.foreignWrite(mobileMapId, body: withA3);
        await rig.poll();
        expect(mapNode('0.2'), findsOneWidget);
        expect(find.byKey(label), findsOneWidget, reason: 'one label');
        final second = tester.getRect(find.byKey(label));
        expect(
          second.center.dy,
          greaterThan(first.center.dy),
          reason: 'it follows the newest node, not the first',
        );
        expect(second.top, closeTo(rig.rectOf('0.2').bottom + 6, 0.5));

        // The first change's three seconds end one second from now: the
        // second change's timer replaced it.
        await rig.advance(const Duration(milliseconds: 2900));
        expect(find.byKey(label), findsOneWidget, reason: '2.9 s after');
        await rig.advance(const Duration(milliseconds: 100));
        expect(find.byKey(label), findsNothing, reason: '3 s after');
      },
      variant: _ios,
    );

    testWidgets(
      'a node the device itself adds and its saved echo show no live label',
      (tester) async {
        final rig = await pump(tester);

        rig.map().run(const AddChild([0]));
        await rig.settle();
        expect(find.byKey(label), findsNothing, reason: 'own edit');
        await rig.fireDebounce();
        expect(rig.patches(), hasLength(1), reason: 'saved');
        await rig.poll();
        await rig.poll();

        expect(find.byKey(label), findsNothing, reason: 'its own echo');
        expect(rig.notes.notes[mobileMapId]!.version, greaterThan(3));
      },
      variant: _ios,
    );

    testWidgets('a live change that only removes nodes shows no live label', (
      tester,
    ) async {
      final rig = await pump(tester);

      rig.notes.foreignWrite(mobileMapId, body: '- Alpha\n');
      await rig.poll();

      expect(mapNode('0.0'), findsNothing, reason: 'the map reflowed');
      expect(find.byKey(label), findsNothing);
    }, variant: _ios);
  });

  group('AC19 offline map edits queue', () {
    testWidgets(
      'offline a fold shows at once queues one unsent entry with its mindMap and sends one PATCH when the server is back',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.selectNode('2.0');
        rig.server.failure = FakeServerFailure.refused;

        await rig.tapFold();
        expect(mapNode('2.0.0'), findsNothing, reason: 'at once');
        await rig.fireDebounce();
        await rig.poll();

        final files = rig.unsentQueueFiles();
        expect(files, hasLength(1));
        expect(files.single['format'], 1);
        final entries = rig.unsentRecords();
        expect(entries, hasLength(1), reason: 'one entry for the note');
        final mindMap = entries.single['mindMap']! as Map<String, Object?>;
        expect(
          mindMap['collapsed'],
          contains(equals(['Eat & drink', 'Pastéis de nata'])),
        );
        expect(rig.notes.notes[mobileMapId]!.version, 3, reason: 'not saved');

        rig.server.failure = null;
        final from = rig.requests.length;
        await rig.poll();
        await rig.poll();
        await rig.poll();

        final sent = [
          for (final r in rig.requests.sublist(from))
            if (r.method == 'PATCH' &&
                r.url.path == mobileMapPath('/notes/$mobileMapId'))
              r,
        ];
        expect(sent, hasLength(1), reason: 'exactly 1 PATCH once back');
        final stored = rig.notes.notes[mobileMapId]!;
        expect(stored.version, 4);
        expect(
          stored.mindMap?['collapsed'],
          contains(equals(['Eat & drink', 'Pastéis de nata'])),
        );
        expect(rig.unsentQueueFiles(), isEmpty, reason: 'the queue drained');
      },
      variant: _ios,
    );
  });

  group('AC22 reflow motion', () {
    testWidgets(
      'with Reduce Motion the reflow after a fold is complete after one frame',
      (tester) async {
        final rig = await pumpMobileMap(
          tester,
          animation: const MindMapAnimationConfig(
            reflowDuration: Duration(milliseconds: 200),
          ),
        );
        await rig.selectNode('2.0');
        final old = rig.rectOf('2.1');

        await tester.tap(find.byKey(const Key('mobile-map-sheet-fold')));
        await tester.pump();
        final next = rig.rectOf('2.1');
        await tester.pump(const Duration(milliseconds: 500));
        final end = rig.rectOf('2.1');

        expect((end.top - old.top).abs(), greaterThan(10), reason: 'it moves');
        expect(next.top, closeTo(end.top, 0.5), reason: 'done in one frame');
        expect(next.left, closeTo(end.left, 0.5));
      },
      variant: _ios,
    );

    testWidgets(
      'with animations disabled by the platform the reflow after a fold is complete after one frame',
      (tester) async {
        final rig = await pumpMobileMap(
          tester,
          reduceMotion: false,
          disableAnimations: true,
          animation: const MindMapAnimationConfig(
            reflowDuration: Duration(milliseconds: 200),
          ),
        );
        await rig.selectNode('2.0');
        final old = rig.rectOf('2.1');

        await tester.tap(find.byKey(const Key('mobile-map-sheet-fold')));
        await tester.pump();
        final next = rig.rectOf('2.1');
        await tester.pump(const Duration(milliseconds: 500));
        final end = rig.rectOf('2.1');

        expect((end.top - old.top).abs(), greaterThan(10), reason: 'it moves');
        expect(next.top, closeTo(end.top, 0.5), reason: 'done in one frame');
        expect(next.left, closeTo(end.left, 0.5));
      },
      variant: _ios,
    );

    testWidgets(
      'without Reduce Motion the reflow runs over the config duration and the selected node ends in view',
      (tester) async {
        final rig = await pumpMobileMap(
          tester,
          reduceMotion: false,
          animation: const MindMapAnimationConfig(
            reflowDuration: Duration(milliseconds: 200),
          ),
        );
        await rig.selectNode('2.0');
        final old = rig.rectOf('2.1');

        await tester.tap(find.byKey(const Key('mobile-map-sheet-fold')));
        await tester.pump();
        final start = rig.rectOf('2.1');
        await tester.pump(const Duration(milliseconds: 100));
        final mid = rig.rectOf('2.1');
        await tester.pump(const Duration(milliseconds: 110));
        final at210 = rig.rectOf('2.1');
        await tester.pump(const Duration(milliseconds: 500));
        final end = rig.rectOf('2.1');

        expect((end.top - old.top).abs(), greaterThan(10), reason: 'it moves');
        expect(start.top, closeTo(old.top, 1), reason: 'only begun');
        final lo = old.top < end.top ? old.top : end.top;
        final hi = old.top < end.top ? end.top : old.top;
        expect(mid.top, greaterThan(lo + 1), reason: 'in between at 100 ms');
        expect(mid.top, lessThan(hi - 1), reason: 'in between at 100 ms');
        expect(at210.top, closeTo(end.top, 0.5), reason: 'done at 200 ms');
        await rig.settle();
        expectInsideRect(
          rig.visibleMapRect,
          rig.rectOf('2.0'),
          reason: 'the selected node stays in view',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'a live change that pushes the selected node out of view pans the least to keep it in view',
      (tester) async {
        final rig = await pumpMobileMap(
          tester,
          title: 'Plan',
          body: _alphaOmega,
          viewState: _right,
        );
        await rig.selectNode('1');
        expect(rig.ms().selection, [1]);
        final area = rig.visibleMapRect;
        expectInsideRect(area, rig.rectOf('1'), reason: 'Omega before');
        final offset = rig.viewport()!.offset;

        rig.notes.foreignWrite(mobileMapId, body: _alphaWithTwenty());
        await rig.poll();

        expect(mapNode('0.19'), findsOneWidget, reason: 'the map reflowed');
        expect(rig.ms().selection, [1]);
        final after = rig.rectOf('1');
        expectInsideRect(rig.visibleMapRect, after, reason: 'Omega after');
        expect(rig.viewport()!.offset, isNot(offset), reason: 'it panned');
        expect(rig.viewport()!.zoom, 1.0, reason: 'a live change never zooms');
        // The least pan: Omega ends near the edge it left by, not centred.
        expect(
          after.bottom,
          greaterThan(rig.visibleMapRect.bottom - 80),
          reason: 'least pan',
        );
      },
      variant: _ios,
    );
  });
}
