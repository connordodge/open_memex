// WI #370 (B8, Spec #349 R84, R86; rulings D21, D23): the contracts of
// app/lib/src/state/canvas_actions.dart and canvasRowMenuRect that
// canvas_actions_test.dart and canvas_row_menu_test.dart leave open: no CLI,
// a delete that fails for another reason, a non-C1 failure, an older CLI's
// plain-text version conflict, an unreachable hosted server, a message
// without its label, and the menu's flip arithmetic.
//
// Invented canvas titles only; no real vault.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/memex_cli.dart';
import 'package:open_memex_app/src/state/canvas_actions.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/vault_access/errors.dart';
import 'package:open_memex_app/src/widgets/sidebar/canvas_row_menu.dart';

import '../support/canvas_wi370.dart';

const _wi370NoCli = 'The memex CLI is not available.';

Future<String?> _wi370Rename(Wi370Rig r, String title) async {
  final result = renameSidebarCanvas(
    r.container,
    r.hostContext,
    canvas: r.row(W370.weekly),
    title: title,
  );
  await r.land();
  return result;
}

Future<void> _wi370Delete(Wi370Rig r) async {
  final done = deleteSidebarCanvas(
    r.container,
    r.hostContext,
    canvas: r.row(W370.weekly),
  );
  await r.land();
  await done;
  await r.land();
}

void main() {
  group('canvasRowMenuRect (AC 1)', () {
    const window = Size(800, 600);
    final row = const Rect.fromLTWH(10, 100, 268, 26);

    testWidgets('opens at the pointer x and 6 px under the row when it fits', (
      tester,
    ) async {
      final rect = canvasRowMenuRect(row, const Offset(70, 113), window);
      expect(rect, const Rect.fromLTWH(70, 132, 160, 66));
    });

    testWidgets(
      'a menu that ends exactly on the window edge does not flip either way',
      (tester) async {
        // left + 160 == 800: fits horizontally.
        final h = canvasRowMenuRect(row, const Offset(640, 113), window);
        expect(h.left, 640, reason: 'right edge on the window edge');
        expect(h.right, 800);

        // top + 66 == 600: fits vertically (row bottom 528 + 6 = 534).
        final v = canvasRowMenuRect(
          const Rect.fromLTWH(10, 502, 268, 26),
          const Offset(70, 515),
          window,
        );
        expect(v.top, 534, reason: 'bottom exactly on the window edge');
        expect(v.bottom, 600);
      },
    );

    testWidgets('one pixel past the right edge flips left of the pointer', (
      tester,
    ) async {
      final rect = canvasRowMenuRect(row, const Offset(641, 113), window);
      expect(rect.right, 641, reason: 'right edge at the pointer');
      expect(rect.left, 481);
    });

    testWidgets('one pixel past the bottom edge opens above the row', (
      tester,
    ) async {
      final rect = canvasRowMenuRect(
        const Rect.fromLTWH(10, 503, 268, 26),
        const Offset(70, 515),
        window,
      );
      expect(rect.bottom, 503 - 6, reason: '6 px over the row');
      expect(rect.top, 503 - 6 - 66);
    });

    testWidgets('a flipped menu never starts left of or above the window', (
      tester,
    ) async {
      // Pointer 50 px in a 100 px wide window: flipped left would start at -110.
      final left = canvasRowMenuRect(
        const Rect.fromLTWH(0, 0, 100, 26),
        const Offset(50, 13),
        const Size(100, 600),
      );
      expect(left.left, 0);
      // Row at y 10 in a 40 px tall window: flipped up would start at -62.
      final top = canvasRowMenuRect(
        const Rect.fromLTWH(0, 10, 100, 26),
        const Offset(5, 23),
        const Size(800, 40),
      );
      expect(top.top, 0);
    });
  });

  group('renameSidebarCanvas and deleteSidebarCanvas contracts', () {
    testWidgets(
      'rename on a vault with no CLI resolves the not available text and sends nothing',
      (tester) async {
        final r = await pumpWi370(tester, noCli: true);
        final before = r.revision;

        final error = await _wi370Rename(r, 'Weekly review 2');

        expect(error, _wi370NoCli);
        expect(r.canvas.renames, isEmpty);
        expect(r.revision, before);
        expect(r.snackBar, findsNothing);
      },
    );

    testWidgets(
      'delete on a vault with no CLI shows the not available snackbar and keeps the tabs',
      (tester) async {
        final r = await pumpWi370(tester, noCli: true);
        final before = r.revision;

        await _wi370Delete(r);

        expect(r.snackText, _wi370NoCli);
        expect(r.canvas.deletes, isEmpty);
        expect(r.revision, before);
        expect(r.openTabs, contains(const CanvasTab(W370.weekly)));
      },
    );

    testWidgets(
      'rename and delete with no vault access send nothing and say the CLI is not available',
      (tester) async {
        final r = await pumpWi370(tester, noAccess: true);
        final row = wi370Rows().first;
        final before = r.revision;

        final error = await renameSidebarCanvas(
          r.container,
          r.hostContext,
          canvas: row,
          title: 'Weekly review 2',
        );
        expect(error, _wi370NoCli);

        await deleteSidebarCanvas(r.container, r.hostContext, canvas: row);
        await r.land();
        expect(r.snackText, _wi370NoCli);
        expect(r.canvas.renames, isEmpty);
        expect(r.canvas.deletes, isEmpty);
        expect(r.revision, before);
        expect(r.openTabs, contains(const CanvasTab(W370.weekly)));
      },
    );

    testWidgets(
      'a delete that fails for another reason shows the could not delete snackbar without the label and keeps the tabs',
      (tester) async {
        final r = await pumpWi370(
          tester,
          tabs: const [CanvasTab(W370.weekly), NoteTab(W370.note)],
        );
        r.canvas.writeError = wi370C1('canvas rm', 'internal', 'disk is full');
        final before = r.revision;

        await _wi370Delete(r);

        expect(r.snackText, 'Could not delete canvas: disk is full');
        expect(r.canvas.deletes, hasLength(1), reason: 'never retried');
        expect(r.revision, before, reason: 'nothing is refreshed');
        expect(r.openTabs, contains(const CanvasTab(W370.weekly)));
        expect(r.openTabs, hasLength(2));
      },
    );

    testWidgets(
      'a failure message without its label is shown whole for rename and delete',
      (tester) async {
        final r = await pumpWi370(tester);
        r.canvas.writeError = MemexException('the vault is read-only');

        final error = await _wi370Rename(r, 'Weekly review 2');
        expect(error, 'the vault is read-only');

        await _wi370Delete(r);
        expect(r.snackText, 'Could not delete canvas: the vault is read-only');
      },
    );

    testWidgets(
      'a failure that is not a memex exception shows its text inline for rename and in the snackbar for delete',
      (tester) async {
        final r = await pumpWi370(tester);
        final before = r.revision;
        r.canvas.writeError = Exception('socket closed');

        final error = await _wi370Rename(r, 'Weekly review 2');
        expect(error, 'Exception: socket closed');
        expect(r.revision, before);

        await _wi370Delete(r);
        expect(
          r.snackText,
          'Could not delete canvas: Exception: socket closed',
        );
        expect(r.revision, before);
        expect(r.openTabs, contains(const CanvasTab(W370.weekly)));
      },
    );

    testWidgets(
      'an older CLI plain text version conflict counts as stale for rename and delete',
      (tester) async {
        final r = await pumpWi370(tester);
        // No C1 code: only the kind marks it a version conflict.
        r.canvas.writeError = MemexException(
          'canvas rename failed: version conflict',
          kind: MemexErrorKind.versionConflict,
        );
        final before = r.revision;

        final error = await _wi370Rename(r, 'Weekly review 2');

        expect(error, isNull, reason: 'the dialog closes');
        expect(r.revision, before + 1);
        expect(r.snackText, wi370ChangedText(W370.weeklyTitle));

        r.canvas.writeError = MemexException(
          'canvas rm failed: version conflict',
          kind: MemexErrorKind.versionConflict,
        );
        await _wi370Delete(r);

        expect(r.revision, before + 2);
        expect(r.snackText, wi370ChangedText(W370.weeklyTitle));
        expect(r.openTabs, contains(const CanvasTab(W370.weekly)));
      },
    );

    testWidgets(
      'an unreachable hosted server shows its snackbar without refreshing for rename and without closing tabs for delete',
      (tester) async {
        final r = await pumpWi370(tester);
        r.canvas.writeError = const VaultUnreachableException(
          serverName: 'nas',
          mayHaveCommitted: false,
        );
        final before = r.revision;

        final error = await _wi370Rename(r, 'Weekly review 2');

        expect(error, isNull, reason: 'the dialog closes');
        expect(r.snackText, "couldn't reach nas. try again.");
        expect(r.revision, before, reason: 'nothing was written');
        expect(r.canvas.renames, hasLength(1), reason: 'never retried');

        ScaffoldMessenger.of(r.hostContext).removeCurrentSnackBar();
        await r.land();

        await _wi370Delete(r);

        expect(r.snackText, "couldn't reach nas. try again.");
        expect(r.revision, before);
        expect(r.canvas.deletes, hasLength(1), reason: 'never retried');
        expect(r.openTabs, contains(const CanvasTab(W370.weekly)));
        expect(r.railIds, contains(W370.weekly));
      },
    );
  });
}
