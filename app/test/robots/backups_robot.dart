import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/backup_controller.dart';
import 'package:open_memex_app/src/state/backup_models.dart';
import 'package:open_memex_app/src/state/vault_ref.dart';
import 'package:open_memex_app/src/widgets/backups/backup_keys.dart';

import '../support/backup_harness.dart';

/// Robot for the backups journey (WI #220, Spec #197, ruling D13). It drives
/// the sidebar row and the destinations sheet over A0's harness and fakes,
/// and finds every control by an A0 Key (never a sibling's internals):
/// - the sidebar row: `backups-entry`, `backups-entry-warning`;
/// - the sheet: `backups-sheet`, `backups-card`, `backups-now`,
///   `backups-group-desktop`, `backups-add-desktop`;
/// - the add and edit pages: `backups-destination-icloud-0`,
///   `backups-schedule-every_hours`, `backups-schedule-hours`,
///   `backups-page-save`;
/// - a destination's row, strip, status, next run and menu
///   (`backups-row-<id>…`) and the menu's items (`backups-menu-…`);
/// - the remove dialog: `backups-remove-dialog`, `backups-remove-confirm`.
/// The sheet's close button is the sheet's own local Key `backups-close`.
class BackupsRobot {
  BackupsRobot(this.tester, this.harness, this.vault);

  final WidgetTester tester;
  final BackupHarness harness;
  final VaultRef vault;

  // ---------------------------------------------------------------- finders

  Finder key(String k) => find.byKey(Key(k));

  Finder get entry => find.byKey(backupsEntryKey);
  Finder get warning => find.byKey(backupsEntryWarningKey);
  Finder get sheet => find.byKey(backupsSheetKey);
  Finder get close => key('backups-close');
  Finder get card => find.byKey(backupsCardKey);
  Finder get cardNow => find.byKey(backupsNowKey);
  Finder get desktopGroup => find.byKey(backupsDesktopGroupKey);
  Finder get addInGroup => find.byKey(backupsAddDesktopKey);

  /// The empty card's own "add destination…" button (the group header shows
  /// none while the card offers it).
  Finder get addInCard =>
      find.descendant(of: card, matching: find.text('add destination…'));

  Finder get addPage => find.byKey(backupsAddPageKey);
  Finder get editPage => find.byKey(backupsEditPageKey);
  Finder get pageSave => find.byKey(backupsPageSaveKey);
  Finder get pageError => find.byKey(backupsPageErrorKey);
  Finder get removeDialog => find.byKey(backupsRemoveDialogKey);
  Finder get removeConfirm => find.byKey(backupsRemoveConfirmKey);

  Finder get icloudOption =>
      find.byKey(backupDestinationKey(BackupProvider.icloud, 0));
  Finder get everyHoursSegment =>
      find.byKey(backupScheduleKindKey('every_hours'));
  Finder get hoursSelect => find.byKey(backupsScheduleHoursKey);

  Finder row(String id) => find.byKey(backupDestinationRowKey(id));
  Finder strip(String id) => find.byKey(backupDestinationStripKey(id));
  Finder menu(String id) => find.byKey(backupDestinationMenuKey(id));
  Finder status(String id) => find.byKey(backupDestinationStatusKey(id));
  Finder next(String id) => find.byKey(backupDestinationNextKey(id));
  Finder get menuNow => find.byKey(backupsMenuNowKey);
  Finder get menuEdit => find.byKey(backupsMenuEditKey);
  Finder get menuRemove => find.byKey(backupsMenuRemoveKey);

  // ------------------------------------------------------------------ reads

  /// All text under [f], one paragraph per line.
  String textIn(Finder f) {
    expect(f, findsWidgets, reason: 'nothing to read: $f');
    return tester
        .widgetList<RichText>(
          find.descendant(of: f.first, matching: find.byType(RichText)),
        )
        .map((w) => w.text.toPlainText())
        .join('\n');
  }

  /// The sidebar row's text.
  String get entryText => textIn(entry);

  /// The vault's view as the controller publishes it.
  VaultBackupsView get view =>
      harness.read(backupsControllerProvider.notifier).viewOf(vault);

  /// The id of the one desktop destination the vault has.
  String get onlyDestinationId {
    final desktop = view.desktop;
    expect(desktop, hasLength(1), reason: 'one desktop destination');
    return desktop.single.id;
  }

  // ---------------------------------------------------------------- actions

  /// Lets the fakes' microtasks land and draws, in small steps (never
  /// `pumpAndSettle`: a running backup's spinner repeats).
  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> tap(Finder f) async {
    expect(f, findsWidgets, reason: 'nothing to tap: $f');
    await tester.ensureVisible(f.first);
    await tester.pump();
    await tester.tap(f.first);
    await settle();
  }

  /// Presses the sidebar row: the sheet opens.
  Future<void> openSheet() async {
    await tap(entry);
    expect(sheet, findsOneWidget, reason: 'the row opens the sheet');
  }

  /// Closes the sheet with its close button.
  Future<void> closeSheet() async {
    await tap(close);
    expect(sheet, findsNothing, reason: 'the sheet closed');
  }

  /// "add destination…" (the card's, or the group's once there are
  /// destinations), then iCloud Drive, "next" and "add destination".
  Future<void> addIcloud() async {
    await tap(addInCard.evaluate().isNotEmpty ? addInCard : addInGroup);
    expect(addPage, findsOneWidget, reason: 'the add page is up');
    await tap(icloudOption);
    await tap(find.text('next'));
    await tap(pageSave);
  }

  /// The row menu of destination [id], then its [item].
  Future<void> chooseFromMenu(String id, Finder item) async {
    await tap(menu(id));
    await tap(item);
  }

  /// The edit page: "every…" with [hours] hours, then "save".
  Future<void> editToEveryHours(String id, int hours) async {
    await chooseFromMenu(id, menuEdit);
    expect(editPage, findsOneWidget, reason: 'the edit page is up');
    await tap(everyHoursSegment);
    await tap(hoursSelect);
    await tap(find.text('$hours hours').last);
    await tap(pageSave);
  }

  /// The card's "back up now".
  Future<void> cardBackUpNow() => tap(cardNow);

  /// The row menu's "back up now" of destination [id].
  Future<void> rowBackUpNow(String id) => chooseFromMenu(id, menuNow);

  /// The row menu's "remove…" of destination [id], then the dialog's
  /// "remove".
  Future<void> remove(String id) async {
    await chooseFromMenu(id, menuRemove);
    expect(removeDialog, findsOneWidget, reason: 'the remove dialog is up');
    await tap(removeConfirm);
  }
}
