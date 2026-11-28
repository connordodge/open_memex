// WI #214 (U1b, Spec #197 R38-R42, rulings D25, D29, D32, D33): the
// destination row's copy, every string as the Sketch draws it (design pack
// 214.md, RULINGS-g4.md). Titles come from `destinationTitle`, the running
// labels from `destinationRunningLabel`, sizes from `backupSize` and #315's
// failure details from `backupFailureMessage` (A0/A1); the row only formats
// what its `DestinationView` gives. Every instant reads in the zone
// `utcOffsetAtProvider` gives, its offset taken per instant (D2, D32).
import '../../state/backup_messages.dart';
import '../../state/backup_models.dart';
import '../../state/backup_schedule.dart';
import '../../state/desktop_backup_queue.dart'
    show
        desktopBackupBinaryNotFoundCode,
        desktopBackupMemexTooOldCode,
        desktopBackupTimedOutCode,
        desktopBackupTimedOutMessage;
import '../../state/vault_ref.dart';

// ------------------------------------------------------------------ menu

const destinationMenuBackUpNow = 'back up now';
const destinationMenuBackingUp = 'backing up…';
const destinationMenuEdit = 'edit…';
const destinationMenuRemove = 'remove…';

/// The menu button's semantic label.
String destinationMenuLabel(BackupPlace place) =>
    'actions for ${destinationTitle(place)}';

// ----------------------------------------------------------------- codes

const _locationMissingCode = 'backup_location_missing';
const _unavailableCode = 'backup_destination_unavailable';
const _vaultNotFoundCode = 'vault_not_found';
const _serverTooOldCode = 'server_too_old';

/// D25: the server's stored location is gone (its last result, or the
/// failure's code, says so).
bool destinationLocationMissing(DestinationView d) =>
    d.status?.lastResult == _locationMissingCode ||
    d.failure?.code == _locationMissingCode;

// ------------------------------------------------------------------ time

const _months = [
  'jan',
  'feb',
  'mar',
  'apr',
  'may',
  'jun',
  'jul',
  'aug',
  'sep',
  'oct',
  'nov',
  'dec',
];

const _shortDays = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];

/// [t]'s wall time in the zone [offsetAt] gives at that instant, as a UTC
/// DateTime whose fields are the wall fields.
DateTime _wall(DateTime t, UtcOffsetAt offsetAt) {
  final utc = t.toUtc();
  return utc.add(offsetAt(utc));
}

String _clock(DateTime wall) =>
    '${wall.hour.toString().padLeft(2, '0')}:'
    '${wall.minute.toString().padLeft(2, '0')}';

/// "today at 14:03", "yesterday at 17:40", "tomorrow at 03:00" or "sun 22
/// nov at 21:00": [at] against [now], calendar days in the [offsetAt] zone.
String destinationWhen(DateTime at, DateTime now, UtcOffsetAt offsetAt) {
  final wall = _wall(at, offsetAt);
  final today = _wall(now, offsetAt);
  final clock = _clock(wall);
  // `DateTime.utc(y, m, d ± 1)` rolls over months and years.
  final day = DateTime.utc(wall.year, wall.month, wall.day);
  if (day == DateTime.utc(today.year, today.month, today.day)) {
    return 'today at $clock';
  }
  if (day == DateTime.utc(today.year, today.month, today.day - 1)) {
    return 'yesterday at $clock';
  }
  if (day == DateTime.utc(today.year, today.month, today.day + 1)) {
    return 'tomorrow at $clock';
  }
  return '${_shortDays[wall.weekday - 1]} ${wall.day} '
      '${_months[wall.month - 1]} at $clock';
}

/// [destinationWhen] without its leading "today ": "at 14:00", "yesterday
/// at 14:00".
String _atWhen(DateTime at, DateTime now, UtcOffsetAt offsetAt) {
  const today = 'today ';
  final when = destinationWhen(at, now, offsetAt);
  return when.startsWith(today) ? when.substring(today.length) : when;
}

/// [destinationWhen] with today's time alone: "09:00", "yesterday at 03:00".
String _sinceWhen(DateTime at, DateTime now, UtcOffsetAt offsetAt) {
  const today = 'today at ';
  final when = destinationWhen(at, now, offsetAt);
  return when.startsWith(today) ? when.substring(today.length) : when;
}

// -------------------------------------------------------------- schedule

const _weekdayNames = {
  BackupWeekday.mon: 'monday',
  BackupWeekday.tue: 'tuesday',
  BackupWeekday.wed: 'wednesday',
  BackupWeekday.thu: 'thursday',
  BackupWeekday.fri: 'friday',
  BackupWeekday.sat: 'saturday',
  BackupWeekday.sun: 'sunday',
};

/// The row's schedule line (R39, R41): "every 6 hours · when changed · keep
/// 14", "daily at 03:00 nas time (UTC) · keep 30", "weekly on sunday at
/// 21:00 · keep 52", "off · only when I press back up now · keep 10".
String destinationScheduleLine(DestinationView d) {
  final schedule = d.schedule;
  final zone = _serverZone(d);
  final when = switch (schedule) {
    BackupScheduleOff() => 'off · only when I press back up now',
    BackupScheduleEveryHours(hours: 1) => 'every hour',
    BackupScheduleEveryHours(:final hours) => 'every $hours hours',
    BackupScheduleDaily(:final at) => 'daily at ${at.format()}$zone',
    BackupScheduleWeekly(:final day, :final at) =>
      'weekly on ${_weekdayNames[day]} at ${at.format()}$zone',
  };
  return [
    when,
    if (d.onlyWhenChanged && schedule is! BackupScheduleOff) 'when changed',
    'keep ${d.keep}',
  ].join(' · ');
}

/// " nas time (UTC)" for a server destination whose zone differs from this
/// computer's (the view sets [DestinationView.serverTimeZone] only then).
String _serverZone(DestinationView d) {
  final zone = d.serverTimeZone;
  final place = d.place;
  if (zone == null || place is! ServerPlace) return '';
  return ' ${place.serverName} time (${zone.name ?? _offsetName(zone)})';
}

/// "UTC", "UTC+05:30", "UTC-07:00".
String _offsetName(HostedTimeZone zone) {
  final minutes = zone.utcOffsetMinutes;
  if (minutes == 0) return 'UTC';
  final sign = minutes < 0 ? '-' : '+';
  final abs = minutes.abs();
  final hours = (abs ~/ 60).toString().padLeft(2, '0');
  final rest = (abs % 60).toString().padLeft(2, '0');
  return 'UTC$sign$hours:$rest';
}

// ------------------------------------------------------------------ path

/// The row's mono path line: "iCloud Drive/Open Memex Backups", "My
/// Drive/Open Memex Backups", a chosen folder's full path, or a server
/// location with the vault's folder ("/mnt/archive/work").
String destinationPathLine(BackupPlace place, VaultRef vault) =>
    switch (place) {
      ServerPlace(:final locationPath) => _join(
        locationPath,
        _vaultName(vault),
      ),
      CloudPlace(provider: BackupProvider.icloud, :final path) =>
        'iCloud Drive/${_last(path)}',
      CloudPlace(:final path) => _lastTwo(path),
      FolderPlace(:final path) => path,
    };

List<String> _parts(String path) =>
    path.split('/').where((p) => p.isNotEmpty).toList();

String _last(String path) {
  final parts = _parts(path);
  return parts.isEmpty ? path : parts.last;
}

String _lastTwo(String path) {
  final parts = _parts(path);
  return parts.length < 2
      ? _last(path)
      : parts.sublist(parts.length - 2).join('/');
}

String _join(String dir, String name) =>
    dir.endsWith('/') ? '$dir$name' : '$dir/$name';

String _vaultName(VaultRef vault) => switch (vault) {
  HostedVaultRef(:final vaultName) => vaultName,
  LocalVaultRef(:final path) => _last(path),
};

// ----------------------------------------------------------- last attempt

/// What the row's right side shows (board A4 · 2).
enum DestinationAttempt { running, waiting, failed, ok, never }

/// The right side's state and text: "backing up…", "waiting", "failed at
/// 14:00", "today at 03:00" or "no backup yet". A missing server location
/// reads as waiting, never "failed at" (D25, D29).
(DestinationAttempt, String) destinationLastAttempt(
  DestinationView d,
  DateTime now,
  UtcOffsetAt offsetAt,
) {
  if (d.inProgress) return (DestinationAttempt.running, 'backing up…');
  if (d.waiting != null || destinationLocationMissing(d)) {
    return (DestinationAttempt.waiting, 'waiting');
  }
  final failure = d.failure;
  if (failure != null) {
    final at = failure.at ?? d.status?.lastAttemptAt;
    return (
      DestinationAttempt.failed,
      at == null ? 'failed' : 'failed ${_atWhen(at, now, offsetAt)}',
    );
  }
  final success = d.status?.lastSuccessAt;
  if (success != null) {
    return (DestinationAttempt.ok, destinationWhen(success, now, offsetAt));
  }
  return (DestinationAttempt.never, 'no backup yet');
}

/// The meta row's right side: "started 14:20" while running, "last: today at
/// 03:00" while waiting, "next: when open memex next runs" for an overdue
/// desktop destination, "next: today at 15:00", or null when the view has
/// no next run (D32).
String? destinationNextText(
  DestinationView d,
  DateTime now,
  UtcOffsetAt offsetAt,
) {
  if (d.inProgress) {
    final started = d.startedAt;
    return started == null
        ? null
        : 'started ${_sinceWhen(started, now, offsetAt)}';
  }
  if (d.waiting != null || destinationLocationMissing(d)) {
    final success = d.status?.lastSuccessAt;
    return success == null
        ? null
        : 'last: ${destinationWhen(success, now, offsetAt)}';
  }
  if (d.overdue) return 'next: when open memex next runs';
  final next = d.nextRunAt;
  return next == null ? null : 'next: ${destinationWhen(next, now, offsetAt)}';
}

// ----------------------------------------------------------------- strip

/// A strip's tint: failure (danger) or waiting (warn, never a failure).
enum DestinationStripTone { failure, waiting }

/// The strip under a row (R23-R26, P4, D25, D29, D33), or null when there
/// is none. [serverName] is the vault's server (`nas`), for the strips that
/// name it.
(DestinationStripTone, String)? destinationStrip(
  DestinationView d, {
  required VaultRef vault,
  required String serverName,
  required DateTime now,
  required UtcOffsetAt offsetAt,
}) {
  if (d.inProgress) return null;
  final waiting = d.waiting;
  if (waiting != null) {
    final base = switch (waiting) {
      DestinationWaiting.serverUnreachable =>
        'waiting for $serverName to answer',
      DestinationWaiting.vaultFolderMissing => 'vault folder not found',
    };
    final due = d.dueSince;
    return (
      DestinationStripTone.waiting,
      due == null
          ? base
          : '$base · due since ${_sinceWhen(due, now, offsetAt)}',
    );
  }
  if (destinationLocationMissing(d)) {
    final place = d.place;
    final where = place is ServerPlace ? ' ${place.locationPath}' : '';
    return (
      DestinationStripTone.waiting,
      "$serverName can't find its backup location$where",
    );
  }
  final failure = d.failure;
  if (failure == null) return null;
  final retry = d.retryAt;
  final retries =
      retry != null && d.schedule is! BackupScheduleOff && d.asOf == null;
  final retryText = retries
      ? 'tries again ${_atWhen(retry, now, offsetAt)}'
      : null;
  if (failure.code == _vaultNotFoundCode) {
    final base = '$serverName has no vault named ${_vaultName(vault)} any more';
    return (
      DestinationStripTone.failure,
      retryText == null ? base : '$base · $retryText',
    );
  }
  return (
    DestinationStripTone.failure,
    [
      _failureLead(d, failure, vault, serverName),
      if (d.asOf == null) _lastGood(d, now, offsetAt),
      if (retryText != null) '$retryText.',
    ].join(' '),
  );
}

/// The strip's first sentences for [failure]'s code.
String _failureLead(
  DestinationView d,
  DestinationFailure failure,
  VaultRef vault,
  String serverName,
) {
  final place = d.place;
  switch (failure.code) {
    case _serverTooOldCode:
      return 'update memex on $serverName to back up to this computer.';
    case desktopBackupBinaryNotFoundCode:
      return '${backupBinaryNotFoundMessage().short}.';
    case desktopBackupMemexTooOldCode:
      return '${backupTooOldMessage().short}.';
    case desktopBackupTimedOutCode:
      return '$desktopBackupTimedOutMessage.';
    case _unavailableCode:
      return switch (place) {
        ServerPlace(:final serverName, :final locationPath) =>
          "$serverName can't write to "
              '${_join(locationPath, _vaultName(vault))}. check that the disk '
              'is mounted on $serverName and writable.',
        CloudPlace(:final path) =>
          "can't write to ${_last(path)} in ${destinationRunningLabel(place)}. "
              "check that it's still there and connected.",
        FolderPlace(:final path) =>
          "can't write to $path. check that the disk is connected.",
      };
  }
  // Any other code: #315's detail for it.
  final (destination, provider) = switch (place) {
    CloudPlace(:final path, :final provider) => (path, provider),
    FolderPlace(:final path) => (path, null),
    ServerPlace(:final locationPath) => (locationPath, null),
  };
  return backupFailureMessage(
    code: failure.code,
    message: failure.message,
    automatic: true,
    failedAt: failure.at ?? DateTime.utc(1970),
    now: failure.at ?? DateTime.utc(1970),
    destination: destination,
    provider: provider,
    serverName: place is ServerPlace ? place.serverName : null,
  ).detail;
}

/// "last good backup: today at 03:00 · 41.0 MB." or "no good backup here
/// yet.".
String _lastGood(DestinationView d, DateTime now, UtcOffsetAt offsetAt) {
  final status = d.status;
  final success = status?.lastSuccessAt;
  if (status == null || success == null) return 'no good backup here yet.';
  final bytes = status.lastBytes;
  final size = bytes == null ? '' : ' · ${backupSize(bytes)}';
  return 'last good backup: ${destinationWhen(success, now, offsetAt)}$size.';
}
