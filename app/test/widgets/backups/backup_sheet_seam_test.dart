// WI #206 (A0, Spec #197, ruling D13, D18, D26): the sheet side of the
// destinations seam. The keyed placeholders U1b and U2 replace, the shared
// `pumpBackupsSheet` pump, and the D26 move of the #315 sheet primitives into
// the public `backup_sheet_primitives.dart`.
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/backup_controller.dart';
import 'package:open_memex_app/src/state/backup_models.dart';
import 'package:open_memex_app/src/state/backup_schedule.dart';
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/desktop_backup_queue.dart';
import 'package:open_memex_app/src/state/vault_ref.dart';
import 'package:open_memex_app/src/vault_access/hosted/backup.dart';
import 'package:open_memex_app/src/widgets/backups/add_destination_page.dart';
import 'package:open_memex_app/src/widgets/backups/backup_keys.dart';
import 'package:open_memex_app/src/widgets/backups/destination_row.dart';
import 'package:open_memex_app/src/widgets/backups/edit_destination_page.dart';
import 'package:open_memex_app/src/widgets/backups/remove_destination_dialog.dart';

import '../../support/backup_fakes.dart';
import '../../support/backup_harness.dart';
import '../../support/font_fetch_hold.dart';

const _hosted = HostedVaultRef('srv-1', 'work');

DestinationView _googleRow() => DestinationView(
  id: String.fromCharCodes('dest-1'.codeUnits),
  place: CloudPlace(
    provider: BackupProvider.googleDrive,
    account: 'connor@example.com',
    path: '/Volumes/cloud/My Drive/Open Memex Backups',
  ),
  schedule: BackupScheduleEveryHours(int.parse('6')),
  onlyWhenChanged: true,
  keep: 14,
);

void main() {
  holdFontFetches();

  // ------------------------------------------------------------------
  // AC8. The keyed placeholders (U1b and U2 replace them)
  // ------------------------------------------------------------------
  group('placeholders', () {
    testWidgets('DestinationRow placeholder wraps its row Key', (tester) async {
      final row = _googleRow();
      await pumpBackupWidget(
        tester,
        DestinationRow(vault: _hosted, destination: row),
      );

      expect(find.byKey(backupDestinationRowKey('dest-1')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(backupDestinationRowKey('dest-1')),
          matching: find.text('Google Drive · connor@example.com'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('AddDestinationPage placeholder wraps backupsAddPageKey', (
      tester,
    ) async {
      await pumpBackupWidget(
        tester,
        const AddDestinationPage(vault: _hosted, kind: DestinationKind.server),
      );

      expect(find.byKey(backupsAddPageKey), findsOneWidget);
      expect(find.byKey(backupsEditPageKey), findsNothing);
    });

    testWidgets('EditDestinationPage placeholder wraps backupsEditPageKey', (
      tester,
    ) async {
      await pumpBackupWidget(
        tester,
        const EditDestinationPage(vault: _hosted, destinationId: 'default'),
      );

      expect(find.byKey(backupsEditPageKey), findsOneWidget);
      expect(find.byKey(backupsAddPageKey), findsNothing);
    });

    testWidgets(
      'showRemoveDestinationDialog placeholder confirms true and cancels false',
      (tester) async {
        late BuildContext context;
        await pumpBackupWidget(
          tester,
          Builder(
            builder: (c) {
              context = c;
              return const SizedBox.expand();
            },
          ),
        );
        final row = _googleRow();

        final confirmed = showRemoveDestinationDialog(
          context,
          vault: _hosted,
          destination: row,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(backupsRemoveDialogKey), findsOneWidget);
        await tester.tap(find.byKey(backupsRemoveConfirmKey));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(await confirmed, isTrue);
        expect(find.byKey(backupsRemoveDialogKey), findsNothing);

        final cancelled = showRemoveDestinationDialog(
          context,
          vault: _hosted,
          destination: row,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.byKey(backupsRemoveCancelKey));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(await cancelled, isFalse);
        expect(find.byKey(backupsRemoveDialogKey), findsNothing);
      },
    );

    testWidgets(
      'showRemoveDestinationDialog placeholder answers false when dismissed',
      (tester) async {
        late BuildContext context;
        await pumpBackupWidget(
          tester,
          Builder(
            builder: (c) {
              context = c;
              return const SizedBox.expand();
            },
          ),
        );
        final answer = showRemoveDestinationDialog(
          context,
          vault: _hosted,
          destination: _googleRow(),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(backupsRemoveDialogKey), findsOneWidget);

        // Tap the barrier, away from the dialog's buttons.
        await tester.tapAt(const Offset(2, 2));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(await answer, isFalse);
        expect(find.byKey(backupsRemoveDialogKey), findsNothing);
      },
    );
  });

  // ------------------------------------------------------------------
  // AC9. The one shared pump
  // ------------------------------------------------------------------
  group('pumpBackupsSheet', () {
    testWidgets(
      'pumpBackupsSheet opens the sheet over fakes with a fixed offset and held fonts',
      (tester) async {
        final view = VaultBackupsView(
          vault: _hosted,
          desktop: [_googleRow()],
          warningLine: String.fromCharCodes(
            'google drive backup failed'.codeUnits,
          ),
        );

        final h = await pumpBackupsSheet(
          tester,
          vault: _hosted,
          views: [view],
          surfaceSize: const Size(720, 800),
          textScale: 1.3,
        );

        // The sheet is up, the way the app opens it.
        expect(find.byKey(backupsSheetKey), findsOneWidget);
        expect(h.sheetClosed, isNotNull);
        expect(fontFetchesHeld, isTrue);
        // Board A4's window: 720 px at 1.3x text.
        final context = tester.element(find.byKey(backupsSheetKey));
        expect(MediaQuery.textScalerOf(context).scale(10), closeTo(13, 0.001));
        expect(MediaQuery.sizeOf(context), const Size(720, 800));
        // Every seam the sheet reads is a fake or fixed, seen from inside it.
        final container = ProviderScope.containerOf(context);
        expect(identical(container, h.container), isTrue);
        expect(
          identical(
            container.read(backupsControllerProvider.notifier),
            h.backups,
          ),
          isTrue,
        );
        expect(h.backups!.viewOf(_hosted), same(view));
        expect(container.read(backupsControllerProvider)[_hosted], same(view));
        expect(
          identical(container.read(desktopBackupQueueProvider), h.queue),
          isTrue,
        );
        expect(
          identical(container.read(hostedBackupApiProvider), h.hostedApi),
          isTrue,
        );
        expect(identical(container.read(clockProvider), h.clock), isTrue);
        final offsetAt = container.read(utcOffsetAtProvider);
        expect(backupHarnessUtcOffset, const Duration(hours: 1));
        for (final t in [
          DateTime.utc(2026, 1, 15, 12),
          DateTime.utc(2026, 7, 15, 12),
          DateTime.utc(2026, 3, 29, 1, 30),
        ]) {
          expect(offsetAt(t), backupHarnessUtcOffset, reason: '$t');
        }
      },
    );

    testWidgets('pumpBackupsSheet takes a test zone and the real controller', (
      tester,
    ) async {
      final h = await pumpBackupsSheet(
        tester,
        vault: const LocalVaultRef('/Volumes/vaults/work'),
        utcOffsetAt: (t) => Duration(hours: t.month < 6 ? -7 : -6),
        realBackupsController: true,
      );

      expect(h.backups, isNull);
      final offsetAt = h.read(utcOffsetAtProvider);
      expect(offsetAt(DateTime.utc(2026, 1, 1)), const Duration(hours: -7));
      expect(offsetAt(DateTime.utc(2026, 7, 1)), const Duration(hours: -6));
      expect(
        h.read(backupsControllerProvider.notifier),
        isNot(isA<FakeBackupsController>()),
      );
    });
  });

  // ------------------------------------------------------------------
  // D26. The #315 sheet primitives, moved and made public
  // ------------------------------------------------------------------
  group('D26 sheet primitives', () {
    // The #315 private name and the public name it moves to (D26: the leading
    // `_` dropped, bodies unchanged).
    const moved = <String, String>{
      'class _Pressable ': 'class Pressable ',
      'class _SheetButton ': 'class SheetButton ',
      'class _IconBtn ': 'class IconBtn ',
      'class _KeepStepper ': 'class KeepStepper ',
      'class _MenuPanel ': 'class MenuPanel ',
      'class _MenuItem ': 'class MenuItem ',
      'class _Switch ': 'class Switch ',
      'class _Radio ': 'class Radio ',
      'class _Spinner ': 'class Spinner ',
      'class _Disc ': 'class Disc ',
      'Widget _small(': 'Widget small(',
      'Widget _eyebrow(': 'Widget eyebrow(',
      'final _warnLine ': 'final warnLine ',
      'final _dangerLine ': 'final dangerLine ',
    };

    test('sheet primitives live in backup_sheet_primitives.dart under public names', () {
      final primitives = File(
        'lib/src/widgets/backups/backup_sheet_primitives.dart',
      );
      expect(primitives.existsSync(), isTrue);
      final source = primitives.readAsStringSync();
      // A library of its own, not a part of the #315 sheet.
      expect(source.contains('part of'), isFalse);
      final widgets = File('lib/src/widgets/backups/backups_sheet_widgets.dart')
          .readAsStringSync();
      for (final e in moved.entries) {
        expect(source.contains(e.value), isTrue, reason: e.value);
        expect(source.contains(e.key), isFalse, reason: e.key);
        expect(widgets.contains(e.key), isFalse, reason: e.key);
        expect(widgets.contains(e.value), isFalse, reason: e.value);
      }
      final sheet = File('lib/src/widgets/backups/backups_sheet.dart')
          .readAsStringSync();
      expect(sheet.contains("import 'backup_sheet_primitives.dart'"), isTrue);
    });
  });
}
