// WI #215 (U2, Spec #197 R3-R8, R34, R43, R44; P6; ruling D18, D29): the
// copy of the add, edit and remove pages (design pack 215, board A3, A4 · 2,
// A6 · 5), lower case for running text, provider names in their case, and
// how a place's folder reads on them. Titles come from A0's
// `destinationTitle`, never from here.
import 'package:path/path.dart' as p;

import '../../state/backup_models.dart';
import '../../state/backup_schedule.dart';
import '../../state/vault_ref.dart';
import '../../vault_access/hosted/backup.dart';

/// The add, edit and remove pages' copy.
abstract final class DestinationPagesCopy {
  // ------------------------------------------------------------ the frame

  static const back = 'back';
  static const close = 'close';
  static const backToList = 'back to the destinations';
  static const cancel = 'cancel';
  static const next = 'next';
  static const addDestination = 'add destination';
  static const save = 'save';
  static const removeDestination = 'remove destination…';
  static const remove = 'remove';

  /// "BACKUPS · WORK · NAS" for a hosted vault, "BACKUPS · JOURNAL" for a
  /// local one.
  static String eyebrow(VaultRef vault, String? server) => [
    'BACKUPS',
    vaultName(vault).toUpperCase(),
    if (vault is HostedVaultRef && server != null) server.toUpperCase(),
  ].join(' · ');

  /// The vault's name: a hosted vault's, or a local vault folder's own name.
  static String vaultName(VaultRef vault) => switch (vault) {
    LocalVaultRef(:final path) => p.basename(path),
    HostedVaultRef(:final vaultName) => vaultName,
  };

  // ------------------------------------------------- add step 1 (A3 · 1)

  static const addTitle = 'add a destination';

  /// The add page's sub (hosted vaults; A3 · 6 drops it for a local one).
  static String addSub(String vault) => 'where should backups of $vault go?';

  /// "ON NAS".
  static String onServer(String server) => 'ON ${server.toUpperCase()}';

  /// The right side of the "ON NAS" header: `nas writes <folder>/work/`.
  static String serverWritesAny(String server, String vault) =>
      '$server writes <folder>/$vault/';

  static const onThisComputer = 'ON THIS COMPUTER';
  static const foundHere = 'found here';

  /// A location row's mono line: "nas writes /volume2/offsite/work".
  static String serverWrites(
    String server,
    String locationPath,
    String vault,
  ) => '$server writes ${join(locationPath, vault)}';

  static const chooseFolder = 'choose folder…';
  static const chooseFolderLine = 'a nas share, an external disk or any folder';
  static const chooseFolderDialog = 'Choose where backups go';

  /// A place already used by this vault (R5, R43).
  static const duplicate = 'already a backup destination of this vault';

  /// The limit of 8 (R5): a save refused by it.
  static const limit =
      '8 is the most a vault can have here; remove one to add another';

  static const pickNote =
      'a cloud folder gets an Open Memex Backups folder and its app uploads '
      'each backup. this computer may ask whether open memex can use it; '
      'choose allow.';

  // ------------------------------------------- add step 2, edit (A3 · 2)

  static const addScheduleEyebrow = 'ADD A DESTINATION';
  static const scheduleEyebrow = 'BACKUP SCHEDULE';

  /// The header's mono line: "iCloud Drive/Open Memex Backups · on this
  /// computer", "/mnt/archive/work · on nas".
  static String placeLine(BackupPlace place, VaultRef vault) => switch (place) {
    ServerPlace(:final serverName) =>
      '${pathLine(place, vault)} · on $serverName',
    _ => '${pathLine(place, vault)} · on this computer',
  };

  static const editSub =
      'to use another folder, remove this destination and add one.';

  static const backUp = 'back up';
  static const off = 'off';
  static const every = 'every…';
  static const daily = 'daily';
  static const weekly = 'weekly';
  static const offHint = 'only when I press back up now';
  static const at = 'at';
  static const on = 'on';
  static const timeLabel = 'time, HH:MM';
  static const hoursLabel = 'every how many hours';
  static const dayLabel = 'day of the week';

  /// "1 hour", "4 hours".
  static String hours(int n) => n == 1 ? '1 hour' : '$n hours';

  /// The day names, lower-case full words.
  static const days = {
    BackupWeekday.mon: 'monday',
    BackupWeekday.tue: 'tuesday',
    BackupWeekday.wed: 'wednesday',
    BackupWeekday.thu: 'thursday',
    BackupWeekday.fri: 'friday',
    BackupWeekday.sat: 'saturday',
    BackupWeekday.sun: 'sunday',
  };

  /// The edit page's note beside "every N hours": counted from the last
  /// backup "here" (this computer) or "there" (the server).
  static String countedFrom({required bool server}) =>
      'counted from the last backup ${server ? 'there' : 'here'}';

  /// "nas time (UTC)" beside a time the server keeps in another zone.
  static String serverTime(String server, HostedTimeZone zone) =>
      '$server time (${zone.name ?? _offsetName(zone)})';

  static const onlyWhenChanged = 'only when changed';

  static String onlyWhenChangedHint(String vault) =>
      "skip the run when $vault hasn't changed since the last backup here";

  static const keep = 'keep';
  static const keepHint = 'latest backups in this folder, 1–365';

  static const scheduleNote =
      'open memex makes these while it runs on this computer, open on this '
      'vault or not. a run missed while it was closed or asleep happens '
      'once, when it next runs.';

  /// P6 (board A6 · 5).
  static const conflict =
      'these settings changed on another computer — check them and save again';

  /// A desktop update the controller refused.
  static const updateRefused =
      "open memex couldn't save these settings. go back to the list and try "
      'again.';

  /// A desktop removal that failed (the destination is still listed).
  static const removeFailed =
      "open memex couldn't remove this destination. try again.";

  /// Why the server refused a save, for the inline line.
  static String serverRefused(SaveDestinationsResult result, String server) =>
      switch (result) {
        DestinationsSaved() => '',
        DestinationsConflict() => conflict,
        DestinationsInvalid(:final message) ||
        DestinationsError(:final message) => _couldNot(server, message),
        DestinationsServerTooOld() =>
          'update memex on $server to choose its backup folders and '
              'schedules here.',
        DestinationsVaultGone() => '$server no longer has this vault.',
        DestinationsUnreachable() =>
          "$server isn't answering. try again when it is.",
        DestinationsUnauthorized() =>
          '$server refused the access token. check it in the server '
              'settings.',
      };

  static String _couldNot(String server, String message) => message.isEmpty
      ? "$server didn't save it."
      : "$server didn't save it: $message.";

  // ------------------------------------------------ remove dialog (A3 · 5)

  /// "remove Google Drive · connor@example.com?".
  static String removeTitle(String title) => 'remove $title?';

  /// The body (R7: removing deletes no backup file). A server place names
  /// the location (L-215-1); any other place says "there".
  static String removeBody(BackupPlace place, VaultRef vault) {
    final name = vaultName(vault);
    return switch (place) {
      ServerPlace(:final serverName, :final locationPath) =>
        '$serverName stops backing up $name to $locationPath. the backups '
            'already in ${join(locationPath, name)} stay where they are: '
            'removing deletes none.',
      _ =>
        'open memex stops backing up $name there. the backups already in '
            '${pathLine(place, vault)} stay where they are: removing deletes '
            'none.',
    };
  }

  // ------------------------------------------------------------- folders

  /// A place's folder as the pages show it: "iCloud Drive/Open Memex
  /// Backups", "My Drive/Open Memex Backups", "OneDrive-Personal/Open Memex
  /// Backups", a chosen folder's full path, or a server location with the
  /// vault's folder ("/mnt/archive/work").
  static String pathLine(BackupPlace place, VaultRef vault) => switch (place) {
    ServerPlace(:final locationPath) => join(locationPath, vaultName(vault)),
    CloudPlace(provider: BackupProvider.icloud, :final path) =>
      'iCloud Drive/${p.posix.basename(path)}',
    CloudPlace(:final path) =>
      '${p.posix.basename(p.posix.dirname(path))}/${p.posix.basename(path)}',
    FolderPlace(:final path) => path,
  };

  /// [folder]/[name], with one slash between.
  static String join(String folder, String name) =>
      folder.endsWith('/') ? '$folder$name' : '$folder/$name';

  /// "UTC", "UTC+05:30", "UTC-07:00".
  static String _offsetName(HostedTimeZone zone) {
    final minutes = zone.utcOffsetMinutes;
    if (minutes == 0) return 'UTC';
    final sign = minutes < 0 ? '-' : '+';
    final abs = minutes.abs();
    final hours = (abs ~/ 60).toString().padLeft(2, '0');
    final rest = (abs % 60).toString().padLeft(2, '0');
    return 'UTC$sign$hours:$rest';
  }
}
