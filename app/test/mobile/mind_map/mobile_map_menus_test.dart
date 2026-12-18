// WI #374 (C4, Spec #349 R24, R43, R47, R48, R54, R63, R67, L28; design
// pack design/348-mind-maps/packs/374.md P3, P8; lead rulings L-C4-1,
// L-C4-2): the phone node ⋯ menu (opened from the selection sheet's ⋯,
// `mobile-map-sheet-more`) and the map ⋯ menu (opened from the nav bar's
// `mobile-map-more`), through #372's pump. #374 fills the menu slot by its
// default, so these tests override nothing in the slot.
//
// The default map is boards D1/P2's (index keys in `mobile_map_pump.dart`):
// Eat & drink 2, Pastéis de nata 2.0 (2 descendants), Time Out Market 2.1,
// See 3, Tram 28 3.0, Sintra 4.0 (1 child). Invented note text only.
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/note/note_screen.dart';
import 'package:open_memex_app/src/state/mind_map_export.dart';
import 'package:open_memex_app/src/state/mind_map_export_sink.dart';
import 'package:open_memex_app/src/state/mind_map_find_state.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_pump.dart';
import '../../support/wi374_map_menus.dart';
import '../../support/wi377_export_fakes.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// Text view's stand-in editor (the real editor is #372's concern).
Override get _editorStandIn => mobileEditorSlotProvider.overrideWithValue(
  (noteId, onDone) =>
      SizedBox.expand(child: Text('Text view stand-in $noteId')),
);

/// Alternates real async with a frame until [done] (bounded): export
/// composes its image off the fake clock.
Future<void> _until(
  WidgetTester tester,
  bool Function() done, {
  int max = 400,
}) async {
  for (var i = 0; i < max && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
}

/// Folds See from the sheet's Fold and lets the save land.
Future<void> _foldSee(MobileMapRig rig) async {
  await rig.selectNode('3');
  await rig.tapFold();
  await rig.fireDebounce();
  expect(rig.ms().undoLabel, 'Fold “See”');
}

void main() {
  holdFontFetches();

  group('AC1 node menu', () {
    testWidgets(
      'the sheet more on Pasteis de nata opens the node menu with its header and rows in board order',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await wi374OpenNodeMenu(rig, '2.0');

        final header = wi374Texts(rig, wi374NodeMenu);
        expect(header, contains('Pastéis de nata'));
        expect(header, contains('in Eat & drink'));

        final labels = [
          'Move…',
          'Task',
          'Link…',
          'Turn into note',
          'Undo',
          'Redo',
          'Delete',
        ];
        for (final (i, key) in wi374NodeRows.indexed) {
          expect(
            wi374Texts(rig, key).first,
            labels[i],
            reason: '$key reads ${labels[i]}',
          );
        }
        final tops = [for (final k in wi374NodeRows) wi374Top(tester, k)];
        for (var i = 1; i < tops.length; i++) {
          expect(
            tops[i],
            greaterThan(tops[i - 1]),
            reason: '${wi374NodeRows[i]} below ${wi374NodeRows[i - 1]}',
          );
        }
        // Three groups: 8 between groups, rows 48 apart within one.
        expect(tops[1] - tops[0], closeTo(48, 1.5));
        expect(tops[4] - tops[3], closeTo(57, 2), reason: 'group 2');
        expect(tops[6] - tops[5], closeTo(57, 2), reason: 'group 3');

        expect(wi374Texts(rig, 'mobile-map-node-delete'), [
          'Delete',
          'and 2 nodes',
        ]);
      },
      variant: _ios,
    );

    testWidgets(
      'the node menu Delete detail counts descendants with none for a leaf and 1 node for one',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await wi374OpenNodeMenu(rig, '3.0');
        expect(wi374Texts(rig, 'mobile-map-node-delete'), ['Delete']);
        await tester.tapAt(const Offset(195, 120));
        await rig.settle();
        expect(rig.byKey(wi374NodeMenu), findsNothing, reason: 'scrim closes');

        await wi374OpenNodeMenu(rig, '4.0');
        expect(wi374Texts(rig, 'mobile-map-node-delete'), [
          'Delete',
          'and 1 node',
        ]);
        await tester.tapAt(const Offset(195, 120));
        await rig.settle();

        await wi374OpenNodeMenu(rig, '2');
        expect(wi374Texts(rig, 'mobile-map-node-delete'), [
          'Delete',
          'and 4 nodes',
        ]);
      },
      variant: _ios,
    );

    testWidgets('the node menu rows sit in 366 wide cards at x12 48 high', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      await wi374OpenNodeMenu(rig, '2.0');
      for (final key in wi374NodeRows) {
        final r = tester.getRect(rig.byKey(key));
        expect(r.height, closeTo(48, 1), reason: '$key height');
        expect(r.left, closeTo(12.5, 1.5), reason: '$key left');
        expect(r.width, closeTo(365, 2), reason: '$key width');
      }
    }, variant: _ios);
  });

  group('AC2 central node menu', () {
    testWidgets(
      'on the central node Move Task Link Turn into note and Delete are disabled and send nothing',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        final routes = wi374Routes(rig);
        await wi374OpenNodeMenu(rig, 'c');

        const disabled = [
          'mobile-map-node-move',
          'mobile-map-node-task',
          'mobile-map-node-link',
          'mobile-map-node-turn',
          'mobile-map-node-delete',
        ];
        for (final key in disabled) {
          expect(wi374Enabled(tester, key), isFalse, reason: '$key disabled');
        }
        expect(
          wi374Texts(rig, 'mobile-map-node-move'),
          contains('central idea'),
        );
        expect(
          wi374Texts(rig, 'mobile-map-node-delete'),
          contains('central idea'),
        );
        expect(wi374Enabled(tester, 'mobile-map-node-undo'), isFalse);

        final body = rig.notes.notes[mobileMapId]!.body;
        final fields = find.byType(EditableText).evaluate().length;
        for (final key in disabled) {
          await wi374TapAnyway(tester, key);
          await wi374ReopenNodeMenu(rig);
        }
        await rig.fireDebounce();

        expect(
          rig.byKey('mobile-map-move-up'),
          findsNothing,
          reason: 'no Move…',
        );
        expect(
          find.byType(EditableText).evaluate().length,
          fields,
          reason: 'no picker',
        );
        expect(rig.patches(), isEmpty, reason: '0 PATCH');
        expect(routes.posts, isEmpty, reason: '0 POST');
        expect(rig.notes.notes[mobileMapId]!.body, body);
        expect(rig.ms().canUndo, isFalse);
        semantics.dispose();
      },
      variant: _ios,
    );
  });

  group('AC3 node menu Undo and Redo', () {
    testWidgets(
      'after a fold of See the Undo row reads Fold See and undoes it while Redo then redoes it',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        await _foldSee(rig);
        expect(rig.patches(), hasLength(1));

        await wi374ReopenNodeMenu(rig);
        expect(wi374Texts(rig, 'mobile-map-node-undo'), ['Undo', 'Fold “See”']);
        expect(wi374Enabled(tester, 'mobile-map-node-undo'), isTrue);
        expect(wi374Enabled(tester, 'mobile-map-node-redo'), isFalse);

        await rig.tapKey('mobile-map-node-undo');
        await rig.fireDebounce();
        expect(rig.patches(), hasLength(2), reason: '1 PATCH for the undo');
        expect(mapNode('3.0'), findsOneWidget, reason: 'See unfolded');
        expect(rig.ms().viewState.collapsed, isNot(contains(equals(['See']))));

        await wi374ReopenNodeMenu(rig);
        expect(wi374Enabled(tester, 'mobile-map-node-redo'), isTrue);
        await rig.tapKey('mobile-map-node-redo');
        await rig.fireDebounce();
        expect(rig.patches(), hasLength(3));
        expect(rig.ms().viewState.collapsed, contains(equals(['See'])));
        expect(rig.ms().undoLabel, 'Fold “See”');
        semantics.dispose();
      },
      variant: _ios,
    );
  });

  group('AC12 Task', () {
    testWidgets(
      'Task on a node writes a task box and Task again removes it each in one undo step',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        final plain = lisbonBody(ginjinha: false);
        await wi374OpenNodeMenu(rig, '2.1');
        await rig.tapKey('mobile-map-node-task');
        await rig.fireDebounce();

        expect(
          rig.patches().last['content_md'],
          plain.replaceFirst(
            '  - Time Out Market\n',
            '  - [ ] Time Out Market\n',
          ),
        );
        expect(rig.ms().undoLabel, 'Make “Time Out Market” a task');

        await wi374ReopenNodeMenu(rig);
        expect(wi374Texts(rig, 'mobile-map-node-task').first, 'Remove task');
        await rig.tapKey('mobile-map-node-task');
        await rig.fireDebounce();
        expect(rig.patches(), hasLength(2));
        expect(rig.patches().last['content_md'], plain);
        expect(rig.ms().undoLabel, 'Remove task from “Time Out Market”');

        rig.map().undo();
        await rig.settle();
        expect(rig.ms().undoLabel, 'Make “Time Out Market” a task');
        rig.map().undo();
        await rig.settle();
        expect(rig.ms().canUndo, isFalse, reason: 'two steps in all');
      },
      variant: _ios,
    );
  });

  group('AC17 map menu', () {
    testWidgets(
      'the nav bar more opens the map menu with its four groups and Centre on selection disabled without a selection',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        expect(rig.ms().selection, isNull);
        await wi374OpenMapMenu(rig);

        final labels = [
          'Undo',
          'Redo',
          'Find in map',
          'Edit as text',
          'Zoom to fit',
          'Centre on selection',
          'Export as PNG',
          'Export as PDF',
          'Delete…',
        ];
        for (final (i, key) in wi374MapRows.indexed) {
          expect(wi374Texts(rig, key).first, labels[i], reason: key);
        }
        expect(wi374Texts(rig, 'mobile-map-menu-png'), ['Export as PNG', '2×']);
        expect(wi374Texts(rig, 'mobile-map-menu-pdf'), [
          'Export as PDF',
          '1 page',
        ]);
        final menuTexts = wi374Texts(rig, wi374MapMenu);
        expect(menuTexts, isNot(contains('Edit')), reason: 'no Edit (L28)');

        final tops = [for (final k in wi374MapRows) wi374Top(tester, k)];
        for (var i = 1; i < tops.length; i++) {
          expect(tops[i], greaterThan(tops[i - 1]), reason: wi374MapRows[i]);
        }
        expect(tops[1] - tops[0], closeTo(46, 1.5), reason: 'rows 46');
        expect(tops[2] - tops[1], closeTo(53, 2), reason: 'cards 6 apart');
        expect(tops[6] - tops[5], closeTo(53, 2));
        expect(tops[8] - tops[7], closeTo(53, 2));

        expect(wi374Enabled(tester, 'mobile-map-menu-centre'), isFalse);
        expect(wi374Enabled(tester, 'mobile-map-menu-fit'), isTrue);
        expect(wi374Enabled(tester, 'mobile-map-menu-undo'), isFalse);
        expect(wi374Enabled(tester, 'mobile-map-menu-redo'), isFalse);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets('the map menu cards are 260 wide from x120 and start at y102', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      // The pump has no safe area: the board's y102 holds for the golden pump
      // (54 top inset); here the first card starts 4 below the nav bar ⋯.
      final more = tester.getRect(rig.byKey('mobile-map-more'));
      await wi374OpenMapMenu(rig);
      for (final key in wi374MapRows) {
        final r = tester.getRect(rig.byKey(key));
        expect(r.left, closeTo(120.5, 1.5), reason: '$key left');
        expect(r.width, closeTo(259, 2), reason: '$key width');
        expect(r.height, closeTo(46, 1), reason: '$key height');
      }
      expect(
        wi374Top(tester, 'mobile-map-menu-undo'),
        closeTo(more.bottom + 4 + 1, 1),
        reason: 'the first card sits 4 below the ⋯ (1 px border)',
      );
    }, variant: _ios);

    testWidgets(
      'with a selection Centre on selection is enabled and the map menu Undo and Redo name and run the step',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        await _foldSee(rig);
        await wi374OpenMapMenu(rig);
        expect(wi374Enabled(tester, 'mobile-map-menu-centre'), isTrue);
        expect(wi374Texts(rig, 'mobile-map-menu-undo'), ['Undo', 'Fold “See”']);
        expect(wi374Enabled(tester, 'mobile-map-menu-redo'), isFalse);

        await rig.tapKey('mobile-map-menu-undo');
        await rig.fireDebounce();
        expect(rig.ms().viewState.collapsed, isNot(contains(equals(['See']))));
        expect(rig.patches(), hasLength(2));

        await wi374OpenMapMenu(rig);
        expect(wi374Enabled(tester, 'mobile-map-menu-redo'), isTrue);
        await rig.tapKey('mobile-map-menu-redo');
        await rig.fireDebounce();
        expect(rig.ms().viewState.collapsed, contains(equals(['See'])));
        expect(rig.patches(), hasLength(3));
        semantics.dispose();
      },
      variant: _ios,
    );
  });

  group('AC18 Find and Edit as text', () {
    testWidgets('Find in map opens the Find bar with its field focused', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester);
      await wi374OpenMapMenu(rig);
      await rig.tapKey('mobile-map-menu-find');

      expect(rig.byKey(wi374MapMenu), findsNothing, reason: 'menu closes');
      expect(rig.read(mindMapFindStateProvider(mobileMapId)).open, isTrue);
      expect(rig.byKey('mind-map-find-bar'), findsOneWidget);
      final field = find.descendant(
        of: rig.byKey('mind-map-find-field'),
        matching: find.byType(EditableText),
        matchRoot: true,
      );
      expect(field, findsOneWidget);
      expect(
        tester.widget<EditableText>(field).focusNode.hasFocus,
        isTrue,
        reason: 'the Find field has focus',
      );
    }, variant: _ios);

    testWidgets(
      'Edit as text shows Text view and the back control then returns to Map view',
      (tester) async {
        final rig = await pumpMobileMap(tester, overrides: [_editorStandIn]);
        final depth = rig.stackLength;
        await wi374OpenMapMenu(rig);
        await rig.tapKey('mobile-map-menu-text');

        expect(rig.view.hitTestable(), findsNothing, reason: 'Text view');
        expect(find.text('Text view stand-in $mobileMapId'), findsOneWidget);

        await rig.tapKey('mobile-nav-back');
        expect(rig.stackLength, depth, reason: 'not popped');
        expect(rig.view.hitTestable(), findsOneWidget, reason: 'Map view');
      },
      variant: _ios,
    );
  });

  group('AC19 Zoom to fit and Centre on selection', () {
    testWidgets(
      'Zoom to fit shows every node inside the map area at most 100 percent',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.actualSizeOn('4.0.0');
        final before = [for (final k in rig.nodeKeys) rig.rectOf(k)];
        final area0 = rig.visibleMapRect;
        expect(
          before.any(
            (r) =>
                r.left < area0.left ||
                r.right > area0.right ||
                r.top < area0.top ||
                r.bottom > area0.bottom,
          ),
          isTrue,
          reason: 'precondition: part of the map is out of view',
        );

        await wi374OpenMapMenu(rig);
        await rig.tapKey('mobile-map-menu-fit');

        expect(rig.byKey(wi374MapMenu), findsNothing);
        expect(rig.viewport()!.zoom, lessThanOrEqualTo(1.0));
        final area = rig.visibleMapRect;
        for (final k in rig.nodeKeys) {
          expectInsideRect(area, rig.rectOf(k), reason: 'node $k shows');
        }
      },
      variant: _ios,
    );

    testWidgets('Zoom to fit on a small map stays at 100 percent', (
      tester,
    ) async {
      final rig = await pumpMobileMap(tester, open: false);
      await rig.openMap(mobileMapSmallId);
      final api = rig.viewportApi(mobileMapSmallId);
      api.set(const MindMapViewport(offset: Offset(-300, -200), zoom: 0.5));
      await rig.settle();
      await wi374OpenMapMenu(rig);
      await rig.tapKey('mobile-map-menu-fit');
      expect(rig.viewport(mobileMapSmallId)!.zoom, 1.0, reason: 'capped');
    }, variant: _ios);

    testWidgets(
      'Centre on selection puts the selected card centre at the map area centre',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        await rig.selectNode('2.1');
        final now = rig.viewport()!;
        rig.viewportApi().set(
          MindMapViewport(offset: now.offset + const Offset(-90, -70), zoom: 1),
        );
        await rig.settle();
        final off = rig.rectOf('2.1').center - rig.visibleMapRect.center;
        expect(off.distance, greaterThan(40), reason: 'precondition');

        await wi374OpenMapMenu(rig);
        await rig.tapKey('mobile-map-menu-centre');

        final centre = rig.rectOf('2.1').center;
        final area = rig.visibleMapRect.center;
        expect(centre.dx, closeTo(area.dx, 1));
        expect(centre.dy, closeTo(area.dy, 1));
      },
      variant: _ios,
    );
  });

  group('AC20 export rows', () {
    testWidgets(
      'Export as PNG calls the export once with PNG and the more button rect',
      (tester) async {
        final sink = Wi377FakeSink();
        final rig = await pumpMobileMap(
          tester,
          animation: wi374Animation,
          overrides: [mapExportSinkProvider.overrideWithValue(sink)],
        );
        await wi374OpenMapMenu(rig);
        final origin = tester.getRect(rig.byKey('mobile-map-more'));
        await rig.tapKey('mobile-map-menu-png');
        await _until(tester, () => sink.answered > 0);
        await rig.settle();

        expect(sink.requests, hasLength(1));
        final req = sink.requests.single;
        expect(req.format, MapExportFormat.png);
        expect(req.fileName, 'Trip to Lisbon.png');
        final got = req.origin!;
        expect(got.left, closeTo(origin.left, 0.5));
        expect(got.top, closeTo(origin.top, 0.5));
        expect(got.width, closeTo(origin.width, 0.5));
        expect(got.height, closeTo(origin.height, 0.5));
        expect(rig.byKey(wi374Snackbar), findsNothing, reason: 'exported');
      },
      variant: _ios,
    );

    testWidgets('Export as PDF calls the export once with PDF', (tester) async {
      final sink = Wi377FakeSink();
      final rig = await pumpMobileMap(
        tester,
        overrides: [mapExportSinkProvider.overrideWithValue(sink)],
      );
      await wi374OpenMapMenu(rig);
      await rig.tapKey('mobile-map-menu-pdf');
      await _until(tester, () => sink.answered > 0);
      await rig.settle();
      expect(sink.requests, hasLength(1));
      expect(sink.requests.single.format, MapExportFormat.pdf);
      expect(sink.requests.single.origin, isNotNull);
    }, variant: _ios);

    testWidgets('a cancelled PNG share shows nothing', (tester) async {
      final sink = Wi377FakeSink()
        ..respond = (_) => const MapExportOutcome.cancelled();
      final rig = await pumpMobileMap(
        tester,
        animation: wi374Animation,
        overrides: [mapExportSinkProvider.overrideWithValue(sink)],
      );
      await wi374OpenMapMenu(rig);
      await rig.tapKey('mobile-map-menu-png');
      await _until(tester, () => sink.answered > 0);
      await rig.settle();
      expect(sink.requests, hasLength(1));
      expect(rig.byKey(wi374Snackbar), findsNothing);
      expect(rig.byKey('mobile-write-error'), findsNothing);
    }, variant: _ios);

    testWidgets(
      'a failed PNG export shows the error snackbar naming the png file',
      (tester) async {
        final sink = Wi377FakeSink()
          ..respond = (_) =>
              throw PlatformException(code: 'share', message: 'No activity');
        final rig = await pumpMobileMap(
          tester,
          animation: wi374Animation,
          overrides: [mapExportSinkProvider.overrideWithValue(sink)],
        );
        await wi374OpenMapMenu(rig);
        await rig.tapKey('mobile-map-menu-png');
        await _until(
          tester,
          () =>
              sink.answered > 0 &&
              rig.byKey(wi374Snackbar).evaluate().isNotEmpty,
        );
        await rig.settle();

        expect(
          wi374SnackbarMessage(rig),
          mapExportFailureText(
            const MapExportFailed('Trip to Lisbon.png', 'No activity'),
          ),
        );
        expect(wi374SnackbarMessage(rig), contains('Trip to Lisbon.png'));
      },
      variant: _ios,
    );
  });

  group('AC21 Delete map', () {
    testWidgets(
      'Delete opens the delete confirm and confirming sends one DELETE and pops the map',
      (tester) async {
        final rig = await pumpMobileMap(tester);
        final routes = wi374Routes(rig);
        final depth = rig.stackLength;
        await wi374OpenMapMenu(rig);
        await rig.tapKey('mobile-map-menu-delete');

        expect(find.text('Delete Trip to Lisbon?'), findsOneWidget);
        expect(routes.deletes(), isEmpty, reason: 'not before confirming');
        await tester.tap(find.text('Delete').hitTestable().last);
        await rig.settle();

        expect(routes.deletes(), hasLength(1));
        expect(rig.notes.notes.containsKey(mobileMapId), isFalse);
        expect(rig.stackLength, depth - 1, reason: 'the map is popped');
        expect(rig.view, findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'while writes are blocked Delete is disabled with Needs a connection to nas',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        final routes = wi374Routes(rig);
        await wi374GoOffline(rig);
        await wi374OpenMapMenu(rig);

        expect(wi374Texts(rig, 'mobile-map-menu-delete'), [
          'Delete…',
          'Needs a connection to nas',
        ]);
        expect(wi374Enabled(tester, 'mobile-map-menu-delete'), isFalse);
        await wi374TapAnyway(tester, 'mobile-map-menu-delete');
        expect(find.text('Delete Trip to Lisbon?'), findsNothing);
        expect(routes.deletes(), isEmpty);
        semantics.dispose();
      },
      variant: _ios,
    );
  });

  group('AC22 VoiceOver leaf buttons', () {
    testWidgets(
      'every node menu row is one VoiceOver button with its label and no child nodes',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        await _foldSee(rig);
        await wi374OpenNodeMenu(rig, '2.0');
        const labels = [
          'Move…',
          'Task',
          'Link…',
          'Turn into note',
          'Undo',
          'Redo',
          'Delete',
        ];
        for (final (i, key) in wi374NodeRows.indexed) {
          wi374ExpectLeafButton(tester, key, labels[i]);
        }
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'every map menu row is one VoiceOver button with its label and no child nodes',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMobileMap(tester);
        await wi374OpenMapMenu(rig);
        const labels = [
          'Undo',
          'Redo',
          'Find in map',
          'Edit as text',
          'Zoom to fit',
          'Centre on selection',
          'Export as PNG',
          'Export as PDF',
          'Delete…',
        ];
        for (final (i, key) in wi374MapRows.indexed) {
          wi374ExpectLeafButton(tester, key, labels[i]);
        }
        semantics.dispose();
      },
      variant: _ios,
    );
  });
}
