// WI #326 (A5, D23, D24) and WI #220 (U5, Spec #197 R35-R44, R49, ruling
// D19): the backups row in the real app and the backups journey.
//
// - Robot journey 1 (Testing Strategy of Spec #197): over A0's harness with
//   the real destinations controller and the real desktop queue over A0's
//   fakes (runner, state reader, cloud folder probe) on a FakeClock, a person
//   adds an iCloud Drive destination through the add page, edits it to every
//   6 hours, backs up from the card and from the row menu, sees a failure on
//   the row and in the sidebar row, and removes the destination through the
//   dialog. Widgets are found by A0's Keys; no real `memex`, vault or cloud
//   folder is touched (the vault is an empty temp folder).
// - The row's place in the sidebar (B1: under the vault pills, above the
//   hairline before canvases), and D24: workspace.dart and the tab bar stay
//   out of backups. (D23's "Sidebar.build watches the #315 controller" guard
//   went with that controller; the app root keeps the destinations
//   controller alive, A4b's guard.)
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/backup_controller.dart';
import 'package:open_memex_app/src/state/backup_models.dart';
import 'package:open_memex_app/src/state/backup_schedule.dart';
import 'package:open_memex_app/src/state/desktop_backup_queue.dart';
import 'package:open_memex_app/src/state/vault_ref.dart';
import 'package:open_memex_app/src/widgets/atoms.dart';
import 'package:open_memex_app/src/widgets/backups/backup_entry.dart';
import 'package:open_memex_app/src/widgets/backups/backup_keys.dart';
import 'package:open_memex_app/src/widgets/sidebar.dart';
import 'package:path/path.dart' as p;

import '../robots/backups_robot.dart';
import '../support/app_harness.dart';
import '../support/backup_fakes.dart';
import '../support/backup_harness.dart';
import '../support/fake_clock.dart';
import '../support/font_fetch_hold.dart';
import '../support/vault_folders.dart';

const _file = 'memex-20261128T133000Z-01HV0000000000000000000220.memex.zip';
const _bytes = 41200000;
const _failureCode = 'backup_destination_unavailable';
const _failureMessage = 'cannot write to the backup folder';

/// The vault pill (its 26 px frame) whose label is [name], in the sidebar.
Rect _pillRect(WidgetTester tester, String name) {
  final label = find.descendant(
    of: find.byType(Sidebar),
    matching: find.text(name),
  );
  expect(label, findsOneWidget, reason: 'the "$name" pill');
  final frames = find
      .ancestor(of: label, matching: find.byType(GestureDetector))
      .evaluate()
      .map((e) {
        final box = e.renderObject! as RenderBox;
        return box.localToGlobal(Offset.zero) & box.size;
      })
      .where((r) => (r.height - 26).abs() <= 0.5)
      .toList();
  expect(frames, isNotEmpty, reason: 'a 26 px pill frame around "$name"');
  return frames.first;
}

void main() {
  holdFontFetches();

  group('robot journey 1', () {
    testWidgets(
      'add an iCloud Drive destination then edit it back up from the card and the row menu fail and remove it by Keys alone',
      (tester) async {
        final vaultDir = createPlainFolder('om220_journey_');
        final vault = LocalVaultRef(vaultDir.path);
        // 13:30 UTC is 14:30 on this computer (UTC+1, the harness's zone).
        final clock = FakeClock(DateTime.utc(2026, 11, 28, 13, 30));
        final probe = FakeCloudFolderProbe()..seedIcloud();
        final reader = FakeBackupStateReader();
        final runner = FakeBackupRunner()
          ..defaultBackupResult = const BackupCreated(
            file: '/backups/$_file',
            bytes: _bytes,
            fingerprint: 'f1',
          );
        // A real run records its result in backup-state.json.
        BackupStatus? recorded;
        runner.onCall = (call) {
          if (call is! FakeBackupCall) return;
          final at = clock.now().toUtc();
          final failing =
              runner.backupScript.isNotEmpty &&
              runner.backupScript.first is BackupFailure;
          recorded = failing
              ? BackupStatus(
                  lastAttemptAt: at,
                  lastSuccessAt: recorded?.lastSuccessAt,
                  lastResult: _failureCode,
                  lastError: _failureMessage,
                  lastFile: recorded?.lastFile,
                  lastFileCreatedAt: recorded?.lastFileCreatedAt,
                  lastBytes: recorded?.lastBytes,
                  lastFingerprint: recorded?.lastFingerprint,
                )
              : BackupStatus(
                  lastAttemptAt: at,
                  lastSuccessAt: at,
                  lastResult: 'created',
                  lastFile: _file,
                  lastFileCreatedAt: at,
                  lastBytes: _bytes,
                  lastFingerprint: 'f1',
                );
          reader.setEntry(call.vaultPath, call.destination, recorded!);
        };
        final h = await pumpBackupWidget(
          tester,
          const Align(alignment: Alignment.topLeft, child: BackupEntry()),
          clock: clock,
          runner: runner,
          reader: reader,
          probe: probe,
          realBackupsController: true,
          vault: vault,
          // The real queue over the fake runner: the runner's call count is
          // the number of backups that ran.
          overrides: [
            desktopBackupQueueProvider.overrideWith((ref) {
              final queue = LiveDesktopBackupQueue(ref);
              ref.onDispose(queue.dispose);
              return queue;
            }),
          ],
        );
        final r = BackupsRobot(tester, h, vault);
        await r.settle();

        // The sidebar row reads off; no warning.
        expect(r.entryText, contains('off'));
        expect(r.warning, findsNothing);

        // The row opens the sheet: "backups are off".
        await r.openSheet();
        expect(r.textIn(r.card), contains('backups are off'));

        // 1. Add iCloud Drive through the add page.
        await r.addIcloud();
        expect(r.addPage, findsNothing, reason: 'the page closed on save');
        final id = r.onlyDestinationId;
        final row = r.textIn(r.row(id));
        expect(row, contains('iCloud Drive'));
        expect(row, contains('daily at 03:00 · when changed'));
        expect(runner.backupCalls, isEmpty, reason: 'adding runs nothing');

        // 2. Edit the schedule to every 6 hours: the row updates.
        await r.editToEveryHours(id, 6);
        expect(r.editPage, findsNothing, reason: 'the page closed on save');
        expect(
          r.view.desktop.single.schedule,
          const BackupScheduleEveryHours(6),
        );
        expect(r.textIn(r.row(id)), contains('every 6 hours · when changed'));
        expect(r.textIn(r.row(id)), isNot(contains('daily at 03:00')));

        // 3. The card's "back up now": "backing up…", then the success.
        final hold = runner.holdRuns();
        await r.cardBackUpNow();
        expect(runner.backupCalls, hasLength(1));
        expect(runner.backupCalls.single.ifChanged, isFalse);
        expect(r.textIn(r.cardNow), contains('backing up…'));
        expect(r.textIn(r.row(id)), contains('backing up…'));
        hold.complete();
        await r.settle();
        expect(r.textIn(r.cardNow), contains('back up now'));
        expect(r.textIn(r.card), contains('backed up'));
        expect(r.textIn(r.status(id)), contains('today at 14:30'));

        // 4. The row menu's "back up now": exactly one more run, of this
        // destination.
        await r.rowBackUpNow(id);
        expect(runner.backupCalls, hasLength(2));
        expect(
          runner.backupCalls.last.destination,
          '${probe.icloudFolder}/Open Memex Backups',
        );
        expect(runner.backupCalls.last.ifChanged, isFalse);

        // 5. A failed run: the row's strip and the sidebar row warn.
        clock.advance(const Duration(minutes: 30));
        runner.scriptBackup(
          const BackupFailure(code: _failureCode, message: _failureMessage),
        );
        await r.rowBackUpNow(id);
        expect(runner.backupCalls, hasLength(3));
        expect(r.textIn(r.status(id)), contains('failed at 15:00'));
        expect(r.strip(id), findsOneWidget);
        expect(r.textIn(r.strip(id)), contains('icloud drive'));
        expect(r.textIn(r.strip(id)), contains("can't write to"));
        expect(r.textIn(r.strip(id)), contains('still there and connected'));
        expect(r.textIn(r.strip(id)), contains('last good backup'));
        expect(r.textIn(r.strip(id)), contains('tries again at 16:00'));
        expect(r.warning, findsOneWidget);
        expect(r.entryText, contains('icloud drive backup failed'));
        await r.closeSheet();
        expect(r.entryText, contains('icloud drive backup failed'));
        await r.openSheet();

        // 6. Remove it through the dialog: "backups are off" again.
        await r.remove(id);
        expect(r.removeDialog, findsNothing);
        expect(r.view.desktop, isEmpty);
        expect(r.row(id), findsNothing);
        expect(r.textIn(r.card), contains('backups are off'));
        expect(r.warning, findsNothing);
        expect(r.entryText, contains('off'));
        expect(runner.backupCalls, hasLength(3), reason: 'removing runs none');
        await r.closeSheet();
        expect(r.entry, findsOneWidget);
      },
    );
  });

  group('the row in the sidebar', () {
    testWidgets(
      'the backups row sits under the vault pills and above the canvases hairline',
      (tester) async {
        final backups = FakeBackupsController();
        final h = await pumpWorkspace(
          tester,
          overrides: [backupsControllerProvider.overrideWith((_) => backups)],
        );
        final sidebar = find.byType(Sidebar);
        final entry = find.descendant(
          of: sidebar,
          matching: find.byKey(backupsEntryKey),
        );
        expect(entry, findsOneWidget, reason: 'the row is in the sidebar');
        final side = tester.getRect(sidebar);
        final row = tester.getRect(entry);
        final pill = _pillRect(tester, p.basename(h.vaultPath));

        // 12 px side margins inside the sidebar (its 1 px right border).
        expect(row.left - side.left, moreOrLessEquals(12, epsilon: 0.5));
        expect(side.right - 1 - row.right, moreOrLessEquals(12, epsilon: 0.5));
        // The pills' own 10 px bottom padding is the gap above the row.
        expect(row.top - pill.bottom, moreOrLessEquals(10, epsilon: 0.5));
        expect(row.overlaps(pill), isFalse, reason: 'never inside a pill');
        // Then 10 px, then the hairline before the canvases header.
        final hairlines = find
            .descendant(of: sidebar, matching: find.byType(OmHairline))
            .evaluate()
            .map((e) {
              final box = e.renderObject! as RenderBox;
              return box.localToGlobal(Offset.zero).dy;
            })
            .toList();
        expect(
          hairlines.any((top) => (top - (row.bottom + 10)).abs() <= 0.5),
          isTrue,
          reason:
              'a hairline 10 px under the row (row ${row.bottom}, '
              'hairlines $hairlines)',
        );
      },
    );

    testWidgets(
      'workspace and the tab bar stay out of backups and the warning shows in the sidebar row only',
      (tester) async {
        // D24: nothing of backups in workspace.dart or the tab state.
        for (final path in [
          'lib/src/screens/workspace.dart',
          'lib/src/state/tabs_state.dart',
        ]) {
          expect(
            File(path).readAsStringSync().toLowerCase().contains('backup'),
            isFalse,
            reason: '$path stays out of backups',
          );
        }

        // In the running app: one destinations controller, built for the
        // sidebar row; the warning shows in the sidebar row, never in the tab
        // bar. (WI #216: the row's warning is the controller's view.)
        var built = 0;
        final backups = FakeBackupsController();
        final h = await pumpWorkspace(
          tester,
          overrides: [
            backupsControllerProvider.overrideWith((_) {
              built++;
              return backups;
            }),
          ],
        );
        expect(built, 1, reason: 'the sidebar row builds the controller');
        final vault = LocalVaultRef(h.vaultPath);
        backups.setView(
          VaultBackupsView(
            vault: vault,
            warningLine: 'google drive backup failed',
          ),
        );
        await pumpFrames(tester);
        final sidebar = find.byType(Sidebar);
        expect(
          find.descendant(
            of: sidebar,
            matching: find.byKey(backupsEntryWarningKey),
          ),
          findsOneWidget,
          reason: 'the warning is the sidebar row',
        );
        final tabBar = find.byKey(const Key('workspace-tab-bar'));
        expect(tabBar, findsOneWidget);
        expect(
          find.descendant(of: tabBar, matching: find.byKey(backupsEntryKey)),
          findsNothing,
        );
        expect(
          find.descendant(
            of: tabBar,
            matching: find.byKey(backupsEntryWarningKey),
          ),
          findsNothing,
        );
        expect(built, 1, reason: 'still the one controller');
      },
    );
  });
}
