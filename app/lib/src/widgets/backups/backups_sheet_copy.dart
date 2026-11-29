// WI #213 (U1a, Spec #197 R35-R37, R41, R42, R45-R47; design pack 213): the
// Backups sheet's own copy, verbatim from the Sketch (design option A; D29:
// the Sketch wins over the WI's quoted strings). Destination labels, the
// running title, the failed-at line, the location-missing summary, times and
// sizes come from `backup_messages.dart` (A0, A1), never from here.
part of 'backups_sheet.dart';

const _docsPath = 'docs/backups.md';

/// Board A2 · 3's example command.
const _serveCommand =
    'memex serve --root /volume1/memex --backup-dir /volume2/backups';

const _backUpNow = 'back up now';
const _backingUpButton = 'backing up…';
const _addDestination = 'add destination';
const _addDestinationEllipsis = 'add destination…';
const _close = 'close';
const _copyCommand = 'copy the command';

const _emptyTitle = 'backups are off';
const _emptySub =
    'add a destination: a folder in iCloud Drive, Google Drive or OneDrive, '
    'whose app uploads each backup, or any folder, a nas share or an external '
    'disk. each one keeps its own schedule.';
const _neverTitle = 'no backup yet';

/// A failed card whose view names no failed destination (the controller
/// always names one; this only keeps the card from being empty).
const _placeFailedFallback = 'backup failed';
const _noDestinationsYet = 'no destinations yet.';
const _readOnly = 'READ-ONLY';

/// Board A5 · 2: beside a group's disabled "add destination".
const _limitLabel = '8 is the most a vault can have here';

const _desktopEyebrow = 'ON THIS COMPUTER';
const _localDesktopNote =
    'open memex writes these while it runs on this computer.';
const _localFootnote =
    "a backup is one .memex.zip file of this vault, made safely while it's "
    'open. vaults in the vault picker are backed up while open memex runs, '
    'open or not.';
const _emptyFootnote =
    'a backup is one .memex.zip file of this vault (notes, block ids, review '
    "state, smart folders, canvases and attachments) made safely while it's "
    'open.';
const _hostedFootnoteLead = 'to restore a hosted vault, see ';
const _notConfiguredFoot = 'backups on this computer work without it. ';
const _fullGuide = 'full guide: ';

String _sheetEyebrow(String vault) => 'BACKUPS · ${vault.toUpperCase()}';

String _hostedSheetEyebrow(String vault, String server) =>
    'BACKUPS · ${vault.toUpperCase()} · ${server.toUpperCase()}';

String _serverEyebrow(String server) => 'ON ${server.toUpperCase()}';

String _hostedDesktopNote(String server) =>
    'open memex writes these while it runs here; $server makes each backup '
    'and sends it over.';

String _serverNote(String server) =>
    '$server writes these on its own disks, even while this computer is off.';

String _waitingTitle(String server) => 'waiting for $server to answer';

/// Board A5 · 1 "nas away". [desktop] counts the vault's desktop
/// destinations; [heard] is "at 08:55" (or "yesterday at 08:55"), null when
/// nothing was heard yet.
String _waitingSub(String server, int desktop, String? heard) {
  final parts = <String>['$server keeps its own backups going'];
  if (desktop == 1) {
    parts.add('the one for this computer runs once as soon as $server answers');
  } else if (desktop > 1) {
    parts.add('the ones for this computer run once as soon as $server answers');
  }
  final head = '${parts.join('; ')}.';
  return heard == null ? head : '$head last heard from $server $heard.';
}

/// The fallback beside a disabled "back up now" when the view gives none.
String _notAnswering(String server) => "$server isn't answering";

String _unreachableBody(String server) =>
    'its backups show as soon as $server answers.';

/// No board (#315's copy): the server's destinations aren't known yet.
String _checkingTitle(String server) => 'checking backups on $server…';

String _notConfiguredBody(String server, String vault) =>
    "$server wasn't started with a backup folder, so it can't keep backups of "
    '$vault on its own disks. add --backup-dir to memex serve on $server, '
    'once for each folder, and restart it:';

String _tooOldTitle(String server) => 'set on $server with --backup-dir';

String _tooOldMeta(String vault, int keep) =>
    'once a day when $vault changed · keep $keep';

/// The read-only row's last attempt failed: "failed at 14:00".
String _tooOldFailed(DateTime? at, DateTime now) =>
    at == null ? 'failed' : 'failed ${_failedAt(at, now)}';

String _tooOldStrip(String server) =>
    'update memex on $server to choose its backup folders and schedules here.';

String _backedUpTitle(DateTime? at, DateTime now) =>
    at == null ? 'backed up' : 'backed up ${backupWhen(at, now)}';

String _ofDestinations(int backedUp, int total) =>
    '$backedUp of $total destinations backed up';

String _destinations(int n) => n == 1 ? '1 destination' : '$n destinations';

/// "3 destinations added; the first run is today at 15:00".
String _neverSub(int total, DateTime? firstRun, DateTime now) {
  final head = '${_destinations(total)} added';
  return firstRun == null
      ? head
      : '$head; the first run is ${backupWhen(firstRun, now)}';
}

/// "started 14:20 · 1 of 3 done". [done] is null when the run's start is
/// unknown.
String? _runningSub(DateTime? startedAt, int? done, int total) {
  final parts = <String>[
    if (startedAt != null) 'started ${_clock(startedAt)}',
    if (total > 1 && done != null) '$done of $total done',
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

String _notRunYet(BackupPlace place) => "${_cardLabel(place)} hasn't run yet";

String _notRunYetMany(int n) => "$n destinations haven't run yet";

String _severalFailed(int n, DateTime? at, DateTime now) => at == null
    ? '$n destinations failed'
    : '$n destinations failed ${_failedAt(at, now)}';

String _placeFailed(BackupPlace place) => '${_cardLabel(place)} failed';

/// "nas failed at 14:00", for a place [destinationFailedAtLine] can't name
/// (a too-old server's legacy destination).
String _placeFailedAt(BackupPlace place, DateTime at, DateTime now) =>
    '${_cardLabel(place)} failed ${_failedAt(at, now)}';

/// "newest backup today at 12:00 in Google Drive" or "… on nas".
String _newestLine(DateTime at, BackupPlace place, DateTime now) {
  final where = switch (place) {
    ServerPlace(:final serverName) => 'on $serverName',
    _ => 'in ${_cardLabel(place)}',
  };
  return 'newest backup ${backupWhen(at, now)} $where';
}

/// "Google Drive · 18.6 MB" (no size when it is unknown).
String _placeAndSize(BackupPlace? place, int? bytes) => [
  if (place != null) _cardLabel(place),
  if (bytes != null) backupSize(bytes),
].join(' · ');

/// "1 destination · Google Drive · 18.6 MB" or "all 3 destinations backed
/// up · newest: Google Drive · 41.2 MB".
String _successSub(int total, BackupPlace? place, int? bytes) {
  final what = _placeAndSize(place, bytes);
  if (total <= 1) {
    return what.isEmpty ? '1 destination' : '1 destination · $what';
  }
  final head = 'all $total destinations backed up';
  return what.isEmpty ? head : '$head · newest: $what';
}

/// "as of 08:55" today, "as of yesterday at 08:55" before.
String _asOf(DateTime at, DateTime now) {
  final when = backupWhen(at, now);
  return 'as of ${when.startsWith(_todayAt) ? when.substring(_todayAt.length) : when}';
}

const _todayAt = 'today at ';

/// [backupWhen] without its leading "today ": "at 09:00", "yesterday at
/// 09:00", "9 nov at 09:00".
String _failedAt(DateTime at, DateTime now) {
  const today = 'today ';
  final when = backupWhen(at, now);
  return when.startsWith(today) ? when.substring(today.length) : when;
}

/// "14:20", local.
String _clock(DateTime at) {
  final local = at.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(local.hour)}:${two(local.minute)}';
}

/// The card's label of [place] (as [destinationFailedAtLine] writes it):
/// [destinationTitle] without a cloud account; a too-old server's legacy
/// destination is the server's name.
String _cardLabel(BackupPlace place) => switch (place) {
  ServerPlace(:final serverName) when _isLegacyPlace(place) => serverName,
  CloudPlace(:final provider, :final path) => destinationTitle(
    CloudPlace(provider: provider, path: path),
  ),
  _ => destinationTitle(place),
};
