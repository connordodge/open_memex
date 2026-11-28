// WI #321 (A0, D19): the frozen Keys of the backup UI (architecture.md,
// "Frozen Keys"). Robot and widget tests find controls by these Keys; they
// change only by lead ruling. Design-added Keys stay local to the UI WI's own
// file. Each Key is a `ValueKey<String>` and wraps the named box, so a tap
// anywhere in the box lands on the Key's widget.
import 'package:flutter/widgets.dart';

import '../../state/backup_models.dart';

/// `backups-entry`: the sidebar entry's whole tappable box, padding included.
const backupsEntryKey = Key('backups-entry');

/// `backups-entry-warning`: the warning badge only. The badge takes no press.
const backupsEntryWarningKey = Key('backups-entry-warning');

/// `backups-sheet`: the 620-wide panel (as `setup-sheet` in setup_sheet.dart),
/// not the barrier.
const backupsSheetKey = Key('backups-sheet');

/// `backups-toggle`: the on/off control widget.
const backupsToggleKey = Key('backups-toggle');

/// `backups-automatic`: the "Back up automatically" control widget.
const backupsAutomaticKey = Key('backups-automatic');

/// `backups-keep`: the keep-count control widget.
const backupsKeepKey = Key('backups-keep');

/// `backups-destination-choose`: the "Choose folder…" row's full tap box.
const backupsDestinationChooseKey = Key('backups-destination-choose');

/// `backups-now`: the "Back up now" button.
const backupsNowKey = Key('backups-now');

/// `backups-retry`: the Retry button.
const backupsRetryKey = Key('backups-retry');

/// `vault-picker-restore`: the vault picker's "Restore from backup…" button,
/// next to `vault-picker-create`.
const vaultPickerRestoreKey = Key('vault-picker-restore');

/// `restore-folder`: the Restore dialog's parent-folder button.
const restoreFolderKey = Key('restore-folder');

/// `restore-submit`: a `KeyedSubtree` around the whole Restore button
/// (the `vault-picker-create` pattern, vault_picker.dart:243-254).
const restoreSubmitKey = Key('restore-submit');

/// `backups-status`: the sheet's status text column.
const backupsStatusKey = Key('backups-status');

/// `restore-dialog`: the Restore dialog's AlertDialog.
const restoreDialogKey = Key('restore-dialog');

/// `restore-name`: the Restore dialog's vault-name TextField.
const restoreNameKey = Key('restore-name');

/// `restore-error`: the Restore dialog's error text.
const restoreErrorKey = Key('restore-error');

/// `backups-destination-<provider wire id>-<index>`, for example
/// `backups-destination-google_drive-1`: one destination row's full tap box.
/// [index] counts from zero among the listed options of the same [provider],
/// in list order (the second Google Drive account is `google_drive-1`).
Key backupDestinationKey(BackupProvider provider, int index) =>
    Key('backups-destination-${provider.wireId}-$index');

// ---------------------------------------------------------------------------
// WI #206 (A0, Spec #197 R48, ruling D13, D18): the Keys of the destinations
// sheet (design option A). Added after A0 only by ruling: the guard in
// `test/state/backup_seam_test.dart` lists every one. The card's "back up
// now" keeps `backupsNowKey`, the keep stepper `backupsKeepKey`, the kind
// picker's cloud rows `backupDestinationKey` and "choose folder…"
// `backupsDestinationChooseKey`.
// ---------------------------------------------------------------------------

/// `backups-card`: the status card's box (R36).
const backupsCardKey = Key('backups-card');

/// `backups-now-reason`: the text beside a disabled "back up now" ("nas isn't
/// answering", R42).
const backupsNowReasonKey = Key('backups-now-reason');

/// `backups-group-server`: the "on `<server>`" group's box, header included.
const backupsServerGroupKey = Key('backups-group-server');

/// `backups-group-desktop`: the "on this computer" group's box, header
/// included.
const backupsDesktopGroupKey = Key('backups-group-desktop');

/// `backups-add-server`: the "on `<server>`" group's "add destination…" hit box.
const backupsAddServerKey = Key('backups-add-server');

/// `backups-add-desktop`: the "on this computer" group's "add destination…"
/// hit box.
const backupsAddDesktopKey = Key('backups-add-desktop');

/// `backups-server-state`: the server group's state box in place of its rows
/// (not configured, too old, can't reach).
const backupsServerStateKey = Key('backups-server-state');

/// `backups-server-as-of`: the server group's "as of <time>" text (R42).
const backupsServerAsOfKey = Key('backups-server-as-of');

/// `backups-menu-now`: the row menu's "back up now" item's hit box.
const backupsMenuNowKey = Key('backups-menu-now');

/// `backups-menu-edit`: the row menu's "edit…" item's hit box.
const backupsMenuEditKey = Key('backups-menu-edit');

/// `backups-menu-remove`: the row menu's "remove…" item's hit box.
const backupsMenuRemoveKey = Key('backups-menu-remove');

/// `backups-add-page`: the add page's whole box inside the sheet.
const backupsAddPageKey = Key('backups-add-page');

/// `backups-edit-page`: the edit page's whole box inside the sheet.
const backupsEditPageKey = Key('backups-edit-page');

/// `backups-page-back`: a page's back arrow hit box.
const backupsPageBackKey = Key('backups-page-back');

/// `backups-page-save`: a page's "add" / "save" button.
const backupsPageSaveKey = Key('backups-page-save');

/// `backups-page-cancel`: a page's "cancel" button.
const backupsPageCancelKey = Key('backups-page-cancel');

/// `backups-page-error`: a page's inline refusal text (limit, duplicate).
const backupsPageErrorKey = Key('backups-page-error');

/// `backups-conflict`: the edit page's "these settings changed on another
/// computer" notice (P6).
const backupsConflictKey = Key('backups-conflict');

/// `backups-schedule-hours`: the "every N hours" dropdown.
const backupsScheduleHoursKey = Key('backups-schedule-hours');

/// `backups-schedule-day`: the weekly day dropdown.
const backupsScheduleDayKey = Key('backups-schedule-day');

/// `backups-schedule-time`: the HH:MM field.
const backupsScheduleTimeKey = Key('backups-schedule-time');

/// `backups-only-when-changed`: the "only when changed" control.
const backupsOnlyWhenChangedKey = Key('backups-only-when-changed');

/// `backups-remove-dialog`: the remove confirm dialog.
const backupsRemoveDialogKey = Key('backups-remove-dialog');

/// `backups-remove-confirm`: the remove dialog's "remove" button.
const backupsRemoveConfirmKey = Key('backups-remove-confirm');

/// `backups-remove-cancel`: the remove dialog's "cancel" button.
const backupsRemoveCancelKey = Key('backups-remove-cancel');

/// `vault-picker-backup-warning`: a vault picker row's backup warning line
/// (R50). It takes no presses.
const vaultPickerBackupWarningKey = Key('vault-picker-backup-warning');

/// `backups-row-<id>`: destination [id]'s row container, without its strip.
Key backupDestinationRowKey(String id) => Key('backups-row-$id');

/// `backups-row-<id>-strip`: the tinted strip under destination [id]'s row.
Key backupDestinationStripKey(String id) => Key('backups-row-$id-strip');

/// `backups-row-<id>-menu`: destination [id]'s menu button hit box.
Key backupDestinationMenuKey(String id) => Key('backups-row-$id-menu');

/// `backups-row-<id>-status`: destination [id]'s last attempt (right side).
Key backupDestinationStatusKey(String id) => Key('backups-row-$id-status');

/// `backups-row-<id>-next`: destination [id]'s next run text.
Key backupDestinationNextKey(String id) => Key('backups-row-$id-next');

/// `backups-schedule-<kind>`: the schedule editor's segment for the R52 wire
/// kind [kind] (`off`, `every_hours`, `daily`, `weekly`).
Key backupScheduleKindKey(String kind) => Key('backups-schedule-$kind');

/// `backups-location-<id>`: the kind picker's row for the server location
/// [locationId].
Key backupLocationOptionKey(String locationId) =>
    Key('backups-location-$locationId');
