// WI #370 (B8, Spec #349 R84, R86; rulings D21, D23): the rename and delete
// flows in app/lib/src/state/canvas_actions.dart, called directly with the
// rail's host context.
//
// API under test:
//   Future<String?> renameSidebarCanvas(container, context,
//       {required CanvasRow canvas, required String title})
//     the inline error for the rename field, or null when the dialog closes.
//   Future<void> deleteSidebarCanvas(container, context,
//       {required CanvasRow canvas})
//
// Error mapping (pinned per code): title_conflict and other messages inline;
// version_conflict and not_found close with a snackbar and one re-read; an
// older hosted server (no canvas_edits, or method_not_allowed / HTTP 405)
// shows the D23 snackbar and sends nothing when the gate is off.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/memex_cli.dart';
import 'package:open_memex_app/src/state/canvas_actions.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';

import '../support/canvas_wi370.dart';

Future<String?> _wi370Rename(Wi370Rig r, String title, {String? id}) async {
  final row = r.row(id ?? W370.weekly);
  final result = renameSidebarCanvas(
    r.container,
    r.hostContext,
    canvas: row,
    title: title,
  );
  await r.land();
  return result;
}

Future<void> _wi370Delete(Wi370Rig r, {String? id}) async {
  final row = r.row(id ?? W370.weekly);
  final done = deleteSidebarCanvas(r.container, r.hostContext, canvas: row);
  await r.land();
  await done;
  await r.land();
}

void main() {
  group('renameSidebarCanvas', () {
    testWidgets(
      'rename sends one renameCanvas with the trimmed title and the row version then bumps the revision once',
      (tester) async {
        final r = await pumpWi370(tester);
        final before = r.revision;

        final error = await _wi370Rename(r, '  Weekly review 2  ');

        expect(error, isNull, reason: 'the dialog closes');
        expect(r.canvas.renames, [
          (
            canvasId: W370.weekly,
            title: 'Weekly review 2',
            expectedVersion: W370.weeklyVersion,
          ),
        ]);
        expect(r.revision, before + 1);
        expect(r.snackBar, findsNothing);
        expect(
          r.row(W370.weekly).title,
          'Weekly review 2',
          reason: 'the rail re-read shows the new title',
        );
      },
    );

    testWidgets('rename sends the expected version of the row it was given', (
      tester,
    ) async {
      final r = await pumpWi370(tester);

      await _wi370Rename(r, 'Q1 plans 2026', id: W370.q1);

      expect(r.canvas.renames, hasLength(1));
      expect(r.canvas.renames.single.canvasId, W370.q1);
      expect(r.canvas.renames.single.expectedVersion, W370.q1Version);
      expect(r.canvas.renames.single.title, 'Q1 plans 2026');
    });

    testWidgets(
      'a title_conflict resolves the inline already exists text and refreshes nothing',
      (tester) async {
        final r = await pumpWi370(tester);
        r.canvas.writeError = wi370C1(
          'canvas rename',
          'title_conflict',
          'a canvas titled Q1 plans already exists',
          {'existing_id': W370.q1},
        );
        final before = r.revision;

        final error = await _wi370Rename(r, ' Q1 plans ');

        expect(error, 'A canvas called “Q1 plans” already exists');
        expect(r.canvas.renames, hasLength(1));
        expect(r.revision, before, reason: 'nothing is refreshed');
        expect(r.snackBar, findsNothing);
      },
    );

    testWidgets(
      'another rename failure resolves the server message without the canvas rename failed label',
      (tester) async {
        final r = await pumpWi370(tester);
        r.canvas.writeError = wi370C1(
          'canvas rename',
          'internal',
          'title invalid: title too long (201 chars, max 200)',
        );
        final before = r.revision;

        final error = await _wi370Rename(r, 'A very long title');

        expect(error, 'title invalid: title too long (201 chars, max 200)');
        expect(r.revision, before);
        expect(r.snackBar, findsNothing);
      },
    );

    testWidgets(
      'a version_conflict from rename closes with the changed elsewhere snackbar and one re-read',
      (tester) async {
        final r = await pumpWi370(tester);
        r.canvas.writeError = wi370C1(
          'canvas rename',
          'version_conflict',
          'version conflict: expected 7, found 8',
        );
        final before = r.revision;

        final error = await _wi370Rename(r, 'Weekly review 2');

        expect(error, isNull, reason: 'the dialog closes');
        expect(r.revision, before + 1);
        expect(r.snackText, wi370ChangedText(W370.weeklyTitle));
        expect(r.canvas.renames, hasLength(1), reason: 'never retried');
      },
    );

    testWidgets(
      'a not_found from rename closes with the changed elsewhere snackbar and one re-read',
      (tester) async {
        final r = await pumpWi370(tester);
        r.canvas.writeError = wi370C1(
          'canvas rename',
          'not_found',
          'canvas not found',
        );
        final before = r.revision;

        final error = await _wi370Rename(r, 'Weekly review 2');

        expect(error, isNull);
        expect(r.revision, before + 1);
        expect(r.snackText, wi370ChangedText(W370.weeklyTitle));
        expect(r.canvas.renames, hasLength(1));
      },
    );

    testWidgets(
      'rename on a hosted server without canvas_edits sends nothing and shows the update memex snackbar',
      (tester) async {
        final r = await pumpWi370(
          tester,
          vault: wi370Hosted,
          features: const {'mind_maps'},
        );
        final before = r.revision;

        final error = await _wi370Rename(r, 'Weekly review 2');

        expect(error, isNull);
        expect(r.canvas.renames, isEmpty);
        expect(r.snackText, wi370UpdateText);
        expect(r.revision, before);
      },
    );

    testWidgets(
      'rename on a hosted server listing canvas_edits that answers method_not_allowed shows the update memex snackbar',
      (tester) async {
        final r = await pumpWi370(
          tester,
          vault: wi370Hosted,
          features: const {'mind_maps', 'canvas_edits'},
        );
        r.canvas.writeError = wi370C1(
          'canvas rename',
          'method_not_allowed',
          'method not allowed',
        );

        final error = await _wi370Rename(r, 'Weekly review 2');

        expect(error, isNull, reason: 'the dialog closes');
        expect(r.canvas.renames, hasLength(1));
        expect(r.snackText, wi370UpdateText);
      },
    );

    testWidgets(
      'rename answered with a bare HTTP 405 shows the update memex snackbar',
      (tester) async {
        final r = await pumpWi370(
          tester,
          vault: wi370Hosted,
          features: const {'mind_maps', 'canvas_edits'},
        );
        r.canvas.writeError = MemexException('canvas rename: HTTP 405');

        final error = await _wi370Rename(r, 'Weekly review 2');

        expect(error, isNull);
        expect(r.snackText, wi370UpdateText);
      },
    );
  });

  group('deleteSidebarCanvas', () {
    testWidgets(
      'delete sends one deleteCanvas with the row version closes every tab on the canvas and bumps the revision once',
      (tester) async {
        final r = await pumpWi370(
          tester,
          tabs: const [
            CanvasTab(W370.weekly),
            CanvasTab(W370.weekly, zoomedNoteId: W370.zoomed),
            NoteTab(W370.note),
            CanvasTab(W370.q1),
          ],
        );
        expect(r.openTabs, hasLength(4));
        final before = r.revision;

        await _wi370Delete(r);

        expect(r.canvas.deletes, [
          (canvasId: W370.weekly, expectedVersion: W370.weeklyVersion),
        ]);
        expect(r.revision, before + 1);
        expect(
          r.openTabs.whereType<CanvasTab>().where((t) => t.id == W370.weekly),
          isEmpty,
          reason: 'both tabs on the canvas close, zoomed or not',
        );
        expect(r.openTabs, contains(const NoteTab(W370.note)));
        expect(r.openTabs, contains(const CanvasTab(W370.q1)));
        expect(r.openTabs, hasLength(2));
        expect(r.railIds, isNot(contains(W370.weekly)));
        expect(r.snackBar, findsNothing);
      },
    );

    testWidgets(
      'a version_conflict from delete keeps the tabs shows the changed elsewhere snackbar and re-reads once',
      (tester) async {
        final r = await pumpWi370(
          tester,
          tabs: const [CanvasTab(W370.weekly), NoteTab(W370.note)],
        );
        r.canvas.writeError = wi370C1(
          'canvas rm',
          'version_conflict',
          'version conflict: expected 7, found 8',
        );
        final before = r.revision;

        await _wi370Delete(r);

        expect(r.canvas.deletes, hasLength(1), reason: 'never retried');
        expect(r.revision, before + 1);
        expect(r.snackText, wi370ChangedText(W370.weeklyTitle));
        expect(r.openTabs, contains(const CanvasTab(W370.weekly)));
        expect(r.openTabs, hasLength(2));
      },
    );

    testWidgets(
      'a not_found from delete shows the changed elsewhere snackbar and re-reads once',
      (tester) async {
        final r = await pumpWi370(tester);
        r.canvas.writeError = wi370C1('canvas rm', 'not_found', 'canvas gone');
        final before = r.revision;

        await _wi370Delete(r);

        expect(r.canvas.deletes, hasLength(1));
        expect(r.revision, before + 1);
        expect(r.snackText, wi370ChangedText(W370.weeklyTitle));
      },
    );

    testWidgets(
      'delete on a hosted server without canvas_edits sends nothing keeps the tabs and shows the update memex snackbar',
      (tester) async {
        final r = await pumpWi370(
          tester,
          vault: wi370Hosted,
          features: const {'mind_maps'},
        );
        final before = r.revision;

        await _wi370Delete(r);

        expect(r.canvas.deletes, isEmpty);
        expect(r.snackText, wi370UpdateText);
        expect(r.revision, before);
        expect(r.openTabs, contains(const CanvasTab(W370.weekly)));
      },
    );

    testWidgets(
      'delete on a hosted server listing canvas_edits that answers method_not_allowed shows the update memex snackbar and keeps the tabs',
      (tester) async {
        final r = await pumpWi370(
          tester,
          vault: wi370Hosted,
          features: const {'mind_maps', 'canvas_edits'},
        );
        r.canvas.writeError = wi370C1(
          'canvas rm',
          'method_not_allowed',
          'method not allowed',
        );

        await _wi370Delete(r);

        expect(r.canvas.deletes, hasLength(1));
        expect(r.snackText, wi370UpdateText);
        expect(r.openTabs, contains(const CanvasTab(W370.weekly)));
      },
    );

    testWidgets(
      'delete on a hosted server listing canvas_edits sends the delete',
      (tester) async {
        final r = await pumpWi370(
          tester,
          vault: wi370Hosted,
          features: const {'mind_maps', 'canvas_edits'},
        );

        await _wi370Delete(r);

        expect(r.canvas.deletes, [
          (canvasId: W370.weekly, expectedVersion: W370.weeklyVersion),
        ]);
        expect(r.snackBar, findsNothing);
      },
    );
  });
}
