// WI #321 (A0, D19): the frozen backup models. Every app backup WI (#322-#328)
// builds on these names and shapes; they change only by lead ruling.
//
// Each contract below is pinned by `test/state/backup_seam_test.dart`.
//
// Times: every instant is a UTC [DateTime]. JSON carries unix milliseconds
// (`backup-state.json`, the hosted `GET .../backup` body, `memex restore`'s
// `created_at`), and `fromJson` converts with `isUtc: true`.

import 'backup_messages.dart';
import 'backup_schedule.dart';
import 'vault_ref.dart';

/// Smallest and largest `--keep` (Spec req 12) and its default.
const int backupKeepMin = 1;
const int backupKeepMax = 365;
const int backupKeepDefault = 30;

/// One vault's backup settings, stored in `AppSettings.vaultBackups` keyed by
/// the local vault path as opened (req 21, D22).
///
/// Defaults: backups off, no destination, keep [backupKeepDefault], automatic
/// on. A [keep] outside [backupKeepMin]..[backupKeepMax] is rejected: the
/// constructor throws an [AssertionError] (debug) and `fromJson` throws a
/// [FormatException] (always).
class VaultBackupSettings {
  const VaultBackupSettings({
    this.enabled = false,
    this.destination,
    this.keep = backupKeepDefault,
    this.automatic = true,
  }) : assert(
         keep >= backupKeepMin && keep <= backupKeepMax,
         'keep must be $backupKeepMin to $backupKeepMax',
       );

  /// Reads `{"enabled":bool,"destination":string|null,"keep":int,
  /// "automatic":bool}`. A missing key takes its default; a value of the
  /// wrong type, or a keep out of range, throws [FormatException].
  factory VaultBackupSettings.fromJson(Map<String, Object?> json) {
    final keep = _readInt(json, 'keep') ?? backupKeepDefault;
    if (keep < backupKeepMin || keep > backupKeepMax) {
      throw FormatException(
        'keep must be $backupKeepMin to $backupKeepMax, got $keep',
      );
    }
    return VaultBackupSettings(
      enabled: _readBool(json, 'enabled') ?? false,
      destination: _readString(json, 'destination'),
      keep: keep,
      automatic: _readBool(json, 'automatic') ?? true,
    );
  }

  /// Whether backups are on for this vault.
  final bool enabled;

  /// The destination folder, absolute and with symlinks resolved (the form
  /// `backup-state.json` keys it by); null before one is chosen.
  final String? destination;

  /// How many backups the destination keeps (1-365).
  final int keep;

  /// "Back up automatically".
  final bool automatic;

  /// `{"enabled":…,"destination":…,"keep":…,"automatic":…}`; a null
  /// destination is written as JSON null.
  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'destination': destination,
    'keep': keep,
    'automatic': automatic,
  };

  /// A copy with the given fields replaced. [destination] cannot be cleared
  /// through this method (pass a new settings value instead).
  VaultBackupSettings copyWith({
    bool? enabled,
    String? destination,
    int? keep,
    bool? automatic,
  }) => VaultBackupSettings(
    enabled: enabled ?? this.enabled,
    destination: destination ?? this.destination,
    keep: keep ?? this.keep,
    automatic: automatic ?? this.automatic,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is VaultBackupSettings &&
          other.enabled == enabled &&
          other.destination == destination &&
          other.keep == keep &&
          other.automatic == automatic;

  @override
  int get hashCode => Object.hash(enabled, destination, keep, automatic);

  @override
  String toString() => 'VaultBackupSettings(${toJson()})';
}

/// A cloud provider whose sync folder the destination picker can find.
enum BackupProvider {
  icloud,
  googleDrive,
  oneDrive;

  /// The id used in Keys and wire text: `icloud`, `google_drive`, `onedrive`.
  String get wireId => switch (this) {
    BackupProvider.icloud => 'icloud',
    BackupProvider.googleDrive => 'google_drive',
    BackupProvider.oneDrive => 'onedrive',
  };
}

/// One row of the destination picker (req 20): a provider's folder or
/// "Choose folder…".
class BackupDestinationOption {
  const BackupDestinationOption({
    this.provider,
    required this.label,
    this.path,
  });

  /// Null for "Choose folder…".
  final BackupProvider? provider;

  /// The row's text: the provider, or the account / name that tells two
  /// accounts apart.
  final String label;

  /// The destination this row makes (`<provider folder>/Open Memex Backups`);
  /// null for "Choose folder…", which asks the folder picker.
  final String? path;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BackupDestinationOption &&
          other.provider == provider &&
          other.label == label &&
          other.path == path;

  @override
  int get hashCode => Object.hash(provider, label, path);

  @override
  String toString() => 'BackupDestinationOption($provider, $label, $path)';
}

/// One destination's backup history (req 10a): a `backup-state.json` entry,
/// or the hosted `GET .../backup` body (req 30). A field the source doesn't
/// carry is null (or false for [inProgress]).
class BackupStatus {
  const BackupStatus({
    this.lastAttemptAt,
    this.lastSuccessAt,
    this.lastResult,
    this.lastError,
    this.lastFile,
    this.lastFileCreatedAt,
    this.lastBytes,
    this.lastFingerprint,
    this.enabled,
    this.keep,
    this.inProgress = false,
  });

  /// One `backup-state.json` destination entry (all keys of req 10a). A
  /// missing key is null; a wrong-typed value throws [FormatException].
  factory BackupStatus.fromStateJson(Map<String, Object?> json) => BackupStatus(
    lastAttemptAt: _readInstant(json, 'last_attempt_at'),
    lastSuccessAt: _readInstant(json, 'last_success_at'),
    lastResult: _readString(json, 'last_result'),
    lastError: _readString(json, 'last_error'),
    lastFile: _readString(json, 'last_file'),
    lastFileCreatedAt: _readInstant(json, 'last_file_created_at'),
    lastBytes: _readInt(json, 'last_bytes'),
    lastFingerprint: _readString(json, 'last_fingerprint'),
  );

  /// The hosted `GET .../backup` body (D17): the state keys except
  /// `last_fingerprint`, plus `enabled`, `keep` and `in_progress`. A missing
  /// key is null (`in_progress` false); a wrong-typed value throws
  /// [FormatException].
  factory BackupStatus.fromHostedJson(Map<String, Object?> json) =>
      BackupStatus(
        lastAttemptAt: _readInstant(json, 'last_attempt_at'),
        lastSuccessAt: _readInstant(json, 'last_success_at'),
        lastResult: _readString(json, 'last_result'),
        lastError: _readString(json, 'last_error'),
        lastFile: _readString(json, 'last_file'),
        lastFileCreatedAt: _readInstant(json, 'last_file_created_at'),
        lastBytes: _readInt(json, 'last_bytes'),
        enabled: _readBool(json, 'enabled'),
        keep: _readInt(json, 'keep'),
        inProgress: _readBool(json, 'in_progress') ?? false,
      );

  final DateTime? lastAttemptAt;
  final DateTime? lastSuccessAt;

  /// `created`, `unchanged` or the error code.
  final String? lastResult;
  final String? lastError;

  /// The last file a backup wrote there (a name, not a path).
  final String? lastFile;
  final DateTime? lastFileCreatedAt;
  final int? lastBytes;
  final String? lastFingerprint;

  /// Hosted only: whether the server has `--backup-dir`. Null for a local
  /// state entry.
  final bool? enabled;

  /// Hosted only: the server's `--backup-keep`.
  final int? keep;

  /// Hosted only: a backup is running on the server.
  final bool inProgress;

  /// True when the last attempt ended in an error code: [lastResult] is set
  /// and is neither `created` nor `unchanged` (req 24's warning rule).
  bool get lastAttemptFailed {
    final result = lastResult;
    return result != null && result != 'created' && result != 'unchanged';
  }

  /// True when a backup file was ever written there ([lastFile] is set).
  /// False reads as "Never" in the sheet.
  bool get hasBackup => lastFile != null;

  /// The `backup-state.json` entry shape (req 10a), times as unix ms.
  Map<String, Object?> toStateJson() => {
    'last_attempt_at': lastAttemptAt?.millisecondsSinceEpoch,
    'last_success_at': lastSuccessAt?.millisecondsSinceEpoch,
    'last_result': lastResult,
    'last_error': lastError,
    'last_file': lastFile,
    'last_file_created_at': lastFileCreatedAt?.millisecondsSinceEpoch,
    'last_bytes': lastBytes,
    'last_fingerprint': lastFingerprint,
  };

  /// The hosted `GET` body shape (D17), times as unix ms. A null [enabled] is
  /// written false.
  Map<String, Object?> toHostedJson() => {
    'enabled': enabled ?? false,
    'keep': keep,
    'in_progress': inProgress,
    'last_attempt_at': lastAttemptAt?.millisecondsSinceEpoch,
    'last_success_at': lastSuccessAt?.millisecondsSinceEpoch,
    'last_result': lastResult,
    'last_error': lastError,
    'last_file': lastFile,
    'last_file_created_at': lastFileCreatedAt?.millisecondsSinceEpoch,
    'last_bytes': lastBytes,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BackupStatus &&
          other.lastAttemptAt == lastAttemptAt &&
          other.lastSuccessAt == lastSuccessAt &&
          other.lastResult == lastResult &&
          other.lastError == lastError &&
          other.lastFile == lastFile &&
          other.lastFileCreatedAt == lastFileCreatedAt &&
          other.lastBytes == lastBytes &&
          other.lastFingerprint == lastFingerprint &&
          other.enabled == enabled &&
          other.keep == keep &&
          other.inProgress == inProgress;

  @override
  int get hashCode => Object.hash(
    lastAttemptAt,
    lastSuccessAt,
    lastResult,
    lastError,
    lastFile,
    lastFileCreatedAt,
    lastBytes,
    lastFingerprint,
    enabled,
    keep,
    inProgress,
  );

  @override
  String toString() =>
      'BackupStatus(${toStateJson()}, enabled: $enabled, '
      'keep: $keep, inProgress: $inProgress)';
}

/// The outcome of one `memex backup` run (D20).
sealed class BackupRunResult {
  const BackupRunResult();
}

/// Exit 0, `{"result":"created",...}`.
final class BackupCreated extends BackupRunResult {
  const BackupCreated({
    required this.file,
    required this.bytes,
    required this.fingerprint,
    this.removed = const [],
  });

  /// The new backup's absolute path.
  final String file;
  final int bytes;
  final String fingerprint;

  /// Absolute paths retention deleted.
  final List<String> removed;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BackupCreated &&
          other.file == file &&
          other.bytes == bytes &&
          other.fingerprint == fingerprint &&
          _listEquals(other.removed, removed);

  @override
  int get hashCode =>
      Object.hash(file, bytes, fingerprint, Object.hashAll(removed));

  @override
  String toString() => 'BackupCreated($file, $bytes, $fingerprint, $removed)';
}

/// Exit 0, `{"result":"unchanged",...}`: `--if-changed` found nothing new.
final class BackupUnchanged extends BackupRunResult {
  const BackupUnchanged({this.lastFile});

  /// The absolute path of the last backup, or null when there never was one.
  final String? lastFile;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BackupUnchanged && other.lastFile == lastFile;

  @override
  int get hashCode => Object.hash(BackupUnchanged, lastFile);

  @override
  String toString() => 'BackupUnchanged($lastFile)';
}

/// A C1 failure (exit 1): [code] is the C1 error code, [message] its raw
/// message.
final class BackupFailure extends BackupRunResult {
  const BackupFailure({required this.code, required this.message});

  final String code;
  final String message;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BackupFailure && other.code == code && other.message == message;

  @override
  int get hashCode => Object.hash(BackupFailure, code, message);

  @override
  String toString() => 'BackupFailure($code, $message)';
}

/// Exit 2: this `memex` predates `backup` (whatever stderr says).
final class BackupTooOld extends BackupRunResult {
  const BackupTooOld();

  @override
  bool operator ==(Object other) => other is BackupTooOld;

  @override
  int get hashCode => (BackupTooOld).hashCode;

  @override
  String toString() => 'BackupTooOld()';
}

/// The `memex` binary could not be started (`ProcessException`).
final class BackupBinaryNotFound extends BackupRunResult {
  const BackupBinaryNotFound();

  @override
  bool operator ==(Object other) => other is BackupBinaryNotFound;

  @override
  int get hashCode => (BackupBinaryNotFound).hashCode;

  @override
  String toString() => 'BackupBinaryNotFound()';
}

/// The outcome of one `memex restore` run (D20).
sealed class RestoreRunResult {
  const RestoreRunResult();
}

/// Exit 0, `{"vault_id":…,"path":…,"created_at":…}`.
final class RestoreOk extends RestoreRunResult {
  const RestoreOk({
    required this.vaultId,
    required this.path,
    required this.createdAt,
  });

  final String vaultId;

  /// The restored vault's absolute path.
  final String path;

  /// When the backup was made (UTC).
  final DateTime createdAt;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RestoreOk &&
          other.vaultId == vaultId &&
          other.path == path &&
          other.createdAt == createdAt;

  @override
  int get hashCode => Object.hash(vaultId, path, createdAt);

  @override
  String toString() => 'RestoreOk($vaultId, $path, $createdAt)';
}

/// A C1 failure (exit 1): [fields] are the C1 object's keys other than
/// `code` and `message` (`backup_too_new` carries `schema_version` and
/// `supported_schema_version`).
final class RestoreFailure extends RestoreRunResult {
  const RestoreFailure({
    required this.code,
    required this.message,
    this.fields = const {},
  });

  final String code;
  final String message;
  final Map<String, Object?> fields;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RestoreFailure &&
          other.code == code &&
          other.message == message &&
          _mapEquals(other.fields, fields);

  @override
  int get hashCode => Object.hash(
    code,
    message,
    // Order-independent, as map equality is.
    Object.hashAllUnordered(
      fields.entries.map((e) => Object.hash(e.key, e.value)),
    ),
  );

  @override
  String toString() => 'RestoreFailure($code, $message, $fields)';
}

/// Exit 2: this `memex` predates `restore`.
final class RestoreTooOld extends RestoreRunResult {
  const RestoreTooOld();

  @override
  bool operator ==(Object other) => other is RestoreTooOld;

  @override
  int get hashCode => (RestoreTooOld).hashCode;

  @override
  String toString() => 'RestoreTooOld()';
}

/// The `memex` binary could not be started.
final class RestoreBinaryNotFound extends RestoreRunResult {
  const RestoreBinaryNotFound();

  @override
  bool operator ==(Object other) => other is RestoreBinaryNotFound;

  @override
  int get hashCode => (RestoreBinaryNotFound).hashCode;

  @override
  String toString() => 'RestoreBinaryNotFound()';
}

/// Which Backups sheet state a vault is in (req 19-31b, design option B).
/// Combined with [BackupViewState.hosted]: the spec's "hosted backing up" is
/// [backingUp] with `hosted: true`, and a hosted vault that has a result
/// shows [neverBackedUp], [success] or [error] as a local one does.
enum BackupSheetMode {
  /// Backups are off for this vault (local), with a "turn on" action.
  off,

  /// Local: choosing the destination (the provider list plus "Choose
  /// folder…").
  pickingDestination,

  /// Backups are on and nothing was ever written ("Never").
  neverBackedUp,

  /// A backup of this vault is running ("Backing up…").
  backingUp,

  /// The last attempt succeeded and wrote a file (or found nothing new).
  success,

  /// The last attempt failed: the message and a Retry action.
  error,

  /// Local: exit 2, this `memex` is too old to back up.
  memexTooOld,

  /// Local: the `memex` binary was not found.
  binaryNotFound,

  /// Hosted: the server has no `--backup-dir` (or answered 409
  /// `backups_not_configured`).
  hostedNotConfigured,

  /// Hosted: the server cannot be reached.
  hostedUnreachable,

  /// Hosted: the server answered 404 `not_found` for `GET .../backup`.
  hostedServerTooOld,
}

/// Everything the Backups sheet and the sidebar entry show for one vault
/// (D19, D23). The controller builds it; the sheet, the entry and the
/// warning only read it.
class BackupViewState {
  const BackupViewState({
    required this.mode,
    this.hosted = false,
    this.settings,
    this.status,
    this.errorCode,
    this.message,
    this.automatic = false,
    this.failedAt,
    this.startedAt,
    this.options = const [],
    this.warning = false,
  });

  final BackupSheetMode mode;

  /// The vault is a hosted vault (settings are the server's, read-only).
  final bool hosted;

  /// A local vault's settings as stored; null for a hosted vault.
  final VaultBackupSettings? settings;

  /// The last known history; null when there is none.
  final BackupStatus? status;

  /// For [BackupSheetMode.error]: the error code (a C1 code, or the code of
  /// an unrecorded failure kept in memory).
  final String? errorCode;

  /// For [BackupSheetMode.error] and the too-old / not-found states: the
  /// card's title, detail and warning tail, as `backup_messages.dart` built
  /// them (req 22a). The controller builds it (it knows [automatic],
  /// [failedAt] and the destination), so the sheet and the entry only show
  /// it.
  final BackupMessage? message;

  /// For [BackupSheetMode.error]: the failed run was an automatic one (false:
  /// it came from "Back up now"). The card title differs ("the automatic
  /// backup failed ..." / "back up now failed ..."), and neither the state
  /// file nor [warning] records it.
  final bool automatic;

  /// For [BackupSheetMode.error]: when the failed run failed. For a recorded
  /// failure this is `status.lastAttemptAt`; an unrecorded one (exit 2,
  /// binary not found, `network_filesystem`, `internal` before the lock) is
  /// kept in memory (D23) and its time is only here.
  final DateTime? failedAt;

  /// For [BackupSheetMode.backingUp]: when the running backup started
  /// ("started 14:03"). `status.lastAttemptAt` is the previous attempt, as
  /// the state file is written only when a run finishes.
  final DateTime? startedAt;

  /// For [BackupSheetMode.pickingDestination]: the rows to list.
  final List<BackupDestinationOption> options;

  /// The entry's automatic-failure warning (req 24, 31a): on until a later
  /// backup to the destination succeeds; never on while backups are off.
  final bool warning;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BackupViewState &&
          other.mode == mode &&
          other.hosted == hosted &&
          other.settings == settings &&
          other.status == status &&
          other.errorCode == errorCode &&
          other.message == message &&
          other.automatic == automatic &&
          other.failedAt == failedAt &&
          other.startedAt == startedAt &&
          _listEquals(other.options, options) &&
          other.warning == warning;

  @override
  int get hashCode => Object.hash(
    mode,
    hosted,
    settings,
    status,
    errorCode,
    message,
    automatic,
    failedAt,
    startedAt,
    Object.hashAll(options),
    warning,
  );

  @override
  String toString() =>
      'BackupViewState($mode, hosted: $hosted, settings: $settings, '
      'status: $status, errorCode: $errorCode, message: $message, '
      'automatic: $automatic, failedAt: $failedAt, startedAt: $startedAt, '
      'options: $options, warning: $warning)';
}

// ---------------------------------------------------------------------------
// WI #206 (A0, Spec #197, ruling D13): the destinations seam. New names beside
// the #315 API above, which stays as it is until U5 (#220) deletes it. Every
// app filler of #196 (A2-A4b, U1a-U3) builds on these and changes them only
// by ruling. Pinned by `test/state/backup_destinations_seam_test.dart`.
// ---------------------------------------------------------------------------

/// The most server destinations, and the most desktop destinations, one vault
/// may have (R5).
const int maxDestinationsPerKind = 8;

/// Which group a destination belongs to (R1): written by the vault server, or
/// by the app on this computer.
enum DestinationKind { server, desktop }

/// What a desktop destination is (D14 `kind`): a provider's cloud folder, or
/// a folder chosen with "choose folder…". Wire ids `cloud` and `folder`.
enum DesktopDestinationKind { cloud, folder }

/// Where a destination writes, as the labels name it (R38): a server's backup
/// location, a cloud folder or a chosen folder. [destinationTitle],
/// [destinationRunningLabel] and [isDuplicateDestination] read it.
sealed class BackupPlace {
  const BackupPlace();
}

/// A server destination: [locationPath] on the server called [serverName],
/// found by [locationId] (R13).
final class ServerPlace extends BackupPlace {
  const ServerPlace({
    required this.serverName,
    required this.locationId,
    required this.locationPath,
  });

  /// The vault server's display name, e.g. `nas`.
  final String serverName;

  /// The location id the server lists (`loc_` + 16 hex).
  final String locationId;

  /// The location's path on the server, e.g. `/backups`.
  final String locationPath;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ServerPlace &&
          other.serverName == serverName &&
          other.locationId == locationId &&
          other.locationPath == locationPath;

  @override
  int get hashCode =>
      Object.hash(ServerPlace, serverName, locationId, locationPath);

  @override
  String toString() => 'ServerPlace($serverName, $locationId, $locationPath)';
}

/// A cloud folder of [provider] (R3, R4): [account] tells two Google Drive
/// or OneDrive accounts apart (the email, or the OneDrive name such as
/// `Personal`); null for iCloud Drive. [path] is the resolved folder the
/// backups go to (`<provider folder>/Open Memex Backups`).
final class CloudPlace extends BackupPlace {
  const CloudPlace({required this.provider, this.account, required this.path});

  final BackupProvider provider;
  final String? account;
  final String path;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CloudPlace &&
          other.provider == provider &&
          other.account == account &&
          other.path == path;

  @override
  int get hashCode => Object.hash(CloudPlace, provider, account, path);

  @override
  String toString() => 'CloudPlace(${provider.wireId}, $account, $path)';
}

/// A folder chosen with "choose folder…": its resolved [path].
final class FolderPlace extends BackupPlace {
  const FolderPlace(this.path);

  final String path;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is FolderPlace && other.path == path;

  @override
  int get hashCode => Object.hash(FolderPlace, path);

  @override
  String toString() => 'FolderPlace($path)';
}

/// One desktop destination as stored under A2's keys (D14):
/// `{id, kind ("cloud"|"folder"), provider?, account?, path, schedule,
/// only_when_changed, keep}`. `provider` is the [BackupProvider.wireId];
/// `provider` and `account` are left out when null.
class DesktopDestination {
  const DesktopDestination({
    required this.id,
    required this.kind,
    this.provider,
    this.account,
    required this.path,
    required this.schedule,
    required this.onlyWhenChanged,
    required this.keep,
  });

  /// Reads the stored shape. Throws [FormatException] for an unknown `kind`
  /// or `provider`, a cloud destination without a provider, a missing or
  /// wrong-typed `id`, `path`, `only_when_changed` or `keep`, a keep outside
  /// [backupKeepMin]..[backupKeepMax], or a bad `schedule` (R52).
  factory DesktopDestination.fromJson(Map<String, Object?> json) {
    final id = _requireString(json, 'id');
    final kindText = json['kind'];
    final kind = switch (kindText) {
      'cloud' => DesktopDestinationKind.cloud,
      'folder' => DesktopDestinationKind.folder,
      _ => throw FormatException('unknown destination kind', kindText),
    };
    final providerText = _readString(json, 'provider');
    BackupProvider? provider;
    if (providerText != null) {
      provider = BackupProvider.values
          .where((p) => p.wireId == providerText)
          .firstOrNull;
      if (provider == null) {
        throw FormatException('unknown provider', providerText);
      }
    }
    if (kind == DesktopDestinationKind.cloud && provider == null) {
      throw const FormatException('a cloud destination needs a provider');
    }
    final account = _readString(json, 'account');
    final path = _requireString(json, 'path');
    final scheduleJson = json['schedule'];
    if (scheduleJson is! Map) {
      throw FormatException('"schedule" must be an object', scheduleJson);
    }
    final schedule = BackupSchedule.fromJson(
      Map<String, Object?>.from(scheduleJson),
    );
    final onlyWhenChanged = _readBool(json, 'only_when_changed');
    if (onlyWhenChanged == null) {
      throw const FormatException('"only_when_changed" is missing');
    }
    final keep = _readInt(json, 'keep');
    if (keep == null) throw const FormatException('"keep" is missing');
    if (keep < backupKeepMin || keep > backupKeepMax) {
      throw FormatException(
        'keep must be $backupKeepMin to $backupKeepMax, got $keep',
      );
    }
    return DesktopDestination(
      id: id,
      kind: kind,
      provider: provider,
      account: account,
      path: path,
      schedule: schedule,
      onlyWhenChanged: onlyWhenChanged,
      keep: keep,
    );
  }

  /// Stable id, minted when the destination is added.
  final String id;
  final DesktopDestinationKind kind;

  /// Cloud destinations only.
  final BackupProvider? provider;

  /// Cloud destinations only: the account or name that tells two accounts of
  /// [provider] apart; null for iCloud Drive.
  final String? account;

  /// The resolved folder (symlinks resolved), the `backup-state.json`
  /// destination key.
  final String path;
  final BackupSchedule schedule;
  final bool onlyWhenChanged;

  /// 1-365.
  final int keep;

  /// The stored shape (see the class doc).
  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.name,
    if (provider != null) 'provider': provider!.wireId,
    if (account != null) 'account': account,
    'path': path,
    'schedule': schedule.toJson(),
    'only_when_changed': onlyWhenChanged,
    'keep': keep,
  };

  /// [CloudPlace] for a cloud destination, [FolderPlace] for a folder.
  BackupPlace get place => switch (kind) {
    DesktopDestinationKind.cloud => CloudPlace(
      // fromJson refuses a cloud destination without a provider.
      provider: provider!,
      account: account,
      path: path,
    ),
    DesktopDestinationKind.folder => FolderPlace(path),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DesktopDestination &&
          other.id == id &&
          other.kind == kind &&
          other.provider == provider &&
          other.account == account &&
          other.path == path &&
          other.schedule == schedule &&
          other.onlyWhenChanged == onlyWhenChanged &&
          other.keep == keep;

  @override
  int get hashCode => Object.hash(
    id,
    kind,
    provider,
    account,
    path,
    schedule,
    onlyWhenChanged,
    keep,
  );

  @override
  String toString() => 'DesktopDestination(${toJson()})';
}

/// A destination's last attempt failed (R24-R26, D25): recorded in a state
/// file or by the server, or kept in memory because the CLI recorded nothing
/// (binary not found, exit 2, `network_filesystem`, `internal` before the
/// lock, the 45-minute stop).
class DestinationFailure {
  const DestinationFailure({
    required this.code,
    this.message,
    this.at,
    this.recorded = true,
  });

  /// The C1 code, e.g. `backup_destination_unavailable`,
  /// `backup_location_missing`, `vault_not_found`.
  final String code;

  /// The raw message, when there is one.
  final String? message;

  /// When it failed. Null for `backup_location_missing` (D25: never "failed
  /// at <time>").
  final DateTime? at;

  /// False for a failure kept only in memory (R26).
  final bool recorded;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DestinationFailure &&
          other.code == code &&
          other.message == message &&
          other.at == at &&
          other.recorded == recorded;

  @override
  int get hashCode => Object.hash(code, message, at, recorded);

  @override
  String toString() =>
      'DestinationFailure($code, $message, $at, '
      'recorded: $recorded)';
}

/// Why a destination is waiting instead of failing (R23). Waiting never warns.
enum DestinationWaiting {
  /// "waiting for `<server>` to answer · due since `<time>`".
  serverUnreachable,

  /// "vault folder not found".
  vaultFolderMissing,
}

/// One row of the Backups sheet (R38-R42): everything U1b's `DestinationRow`
/// shows. The controller (A4b) builds it.
class DestinationView {
  const DestinationView({
    required this.id,
    required this.place,
    required this.schedule,
    required this.onlyWhenChanged,
    required this.keep,
    this.serverTimeZone,
    this.status,
    this.failure,
    this.waiting,
    this.dueSince,
    this.nextRunAt,
    this.retryAt,
    this.overdue = false,
    this.inProgress = false,
    this.startedAt,
    this.asOf,
  });

  /// The destination id (`default` or a minted id on the server; a minted id
  /// on this computer).
  final String id;

  /// Where it writes; [ServerPlace] for a server destination.
  final BackupPlace place;

  /// Schedule text inputs (R39, R41).
  final BackupSchedule schedule;
  final bool onlyWhenChanged;

  /// Set for a server destination whose zone differs from this computer's:
  /// its schedule reads in server time ("daily at 03:00 nas time (UTC)").
  final HostedTimeZone? serverTimeZone;
  final int keep;

  /// The last known history (last success, last file, bytes).
  final BackupStatus? status;

  /// The last attempt failed; null when it did not (or there was none).
  final DestinationFailure? failure;

  /// Set while the destination waits (R23).
  final DestinationWaiting? waiting;

  /// For [waiting]: when it became due.
  final DateTime? dueSince;

  /// The next scheduled run; null for `off`, while running, and for a
  /// missing location.
  final DateTime? nextRunAt;

  /// When a pending failure is retried (R31); null when none is pending.
  final DateTime? retryAt;

  /// A desktop destination that is due and not yet run: "when open memex
  /// next runs".
  final bool overdue;
  final bool inProgress;

  /// For [inProgress]: when the run started.
  final DateTime? startedAt;

  /// While the server doesn't answer: when its last-known status was read
  /// ("as of 08:55", R42). Null otherwise.
  final DateTime? asOf;
}

/// The card's state (R36).
enum BackupCardState { empty, neverBackedUp, backingUp, success, failed }

/// The status card on top of the sheet (R36, R37).
class BackupCardView {
  const BackupCardView({
    this.state = BackupCardState.empty,
    this.newestSuccessAt,
    this.newestSuccessPlace,
    this.newestBytes,
    this.backedUp = 0,
    this.total = 0,
    this.failed = const <DestinationView>[],
    this.startedAt,
  });

  final BackupCardState state;

  /// The newest success across destinations, and where it went.
  final DateTime? newestSuccessAt;
  final BackupPlace? newestSuccessPlace;
  final int? newestBytes;

  /// "`<backedUp>` of `<total>` destinations backed up".
  final int backedUp;
  final int total;

  /// The destinations whose last attempt failed, in list order.
  final List<DestinationView> failed;

  /// For [BackupCardState.backingUp].
  final DateTime? startedAt;
}

/// The "on `<server>`" group's state (R42, R45, R46).
enum ServerGroupState {
  /// The destinations API answered: rows and "add destination…".
  listed,

  /// The server has no `--backup-dir` (R45).
  notConfigured,

  /// The server predates the destinations API (R46): #315's read-only status.
  tooOld,

  /// The server doesn't answer and its last-known status is shown "as of"
  /// (R42): rows without menus.
  offline,

  /// The server doesn't answer and nothing is known yet: #315's "can't reach
  /// `<server>`" (R42).
  nothingKnownYet,
}

/// The "on `<server>`" group of a hosted vault.
class ServerGroupView {
  const ServerGroupView({
    required this.serverName,
    required this.state,
    this.destinations = const <DestinationView>[],
    this.locations = const <HostedBackupLocation>[],
    this.defaultKeep = backupKeepDefault,
    this.revision = 0,
    this.timeZone,
    this.asOf,
    this.legacyStatus,
    this.conflict = false,
  });

  final String serverName;
  final ServerGroupState state;
  final List<DestinationView> destinations;

  /// The server's backup locations, for the add page's kind picker.
  final List<HostedBackupLocation> locations;
  final int defaultKeep;

  /// The revision a save must send (R53).
  final int revision;
  final HostedTimeZone? timeZone;

  /// For [ServerGroupState.offline]: when the last-known status was read.
  final DateTime? asOf;

  /// For [ServerGroupState.tooOld]: the legacy `GET …/backup` status.
  final BackupStatus? legacyStatus;

  /// A save met 409 `backup_settings_conflict` and the list was re-read (P6).
  final bool conflict;
}

/// Everything the Backups sheet, the sidebar row and the vault picker show for
/// one vault (D13). `backupsControllerProvider` holds one per vault.
class VaultBackupsView {
  const VaultBackupsView({
    required this.vault,
    this.card = const BackupCardView(),
    this.server,
    this.desktop = const <DestinationView>[],
    this.backUpNowDisabledReason,
    this.warningLine,
  });

  final VaultRef vault;
  final BackupCardView card;

  /// The "on `<server>`" group; null for a local vault.
  final ServerGroupView? server;

  /// The "on this computer" group's rows, in order.
  final List<DestinationView> desktop;

  /// Set when the card's "back up now" is disabled, with the text beside it
  /// ("nas isn't answering", R42).
  final String? backUpNowDisabledReason;

  /// [backupWarningLine] of every destination of the vault.
  final String? warningLine;
}

/// One backup location of a vault server (R51 `locations`).
class HostedBackupLocation {
  const HostedBackupLocation({required this.id, required this.path});

  final String id;
  final String path;
}

/// The vault server's zone (R51 `time_zone`).
class HostedTimeZone {
  const HostedTimeZone({this.name, required this.utcOffsetMinutes});

  /// `TZ` when the server has one, e.g. `America/Denver`.
  final String? name;
  final int utcOffsetMinutes;
}

/// One server destination as `GET …/backup/destinations` lists it (R51).
class HostedServerDestination {
  const HostedServerDestination({
    required this.id,
    required this.locationId,
    required this.path,
    required this.schedule,
    required this.onlyWhenChanged,
    required this.keep,
    this.inProgress = false,
    this.status = const BackupStatus(),
    this.nextRunAt,
    this.retryAt,
  });

  final String id;

  /// R51 `location`.
  final String locationId;

  /// `<location>/<vault folder name>`.
  final String path;
  final BackupSchedule schedule;
  final bool onlyWhenChanged;
  final int keep;
  final bool inProgress;

  /// The D17 status keys.
  final BackupStatus status;
  final DateTime? nextRunAt;
  final DateTime? retryAt;
}

/// The `GET …/backup/destinations` body (R51), also the PUT and run bodies.
class HostedDestinations {
  const HostedDestinations({
    this.locations = const <HostedBackupLocation>[],
    this.defaultKeep = backupKeepDefault,
    this.timeZone = const HostedTimeZone(utcOffsetMinutes: 0),
    this.saved = false,
    this.revision = 0,
    this.destinations = const <HostedServerDestination>[],
  });

  final List<HostedBackupLocation> locations;
  final int defaultKeep;
  final HostedTimeZone timeZone;
  final bool saved;
  final int revision;
  final List<HostedServerDestination> destinations;
}

/// One entry of a `PUT …/backup/destinations` (R53): [id] null for a new
/// destination (the server mints one).
class HostedDestinationEntry {
  const HostedDestinationEntry({
    this.id,
    required this.locationId,
    required this.schedule,
    required this.onlyWhenChanged,
    required this.keep,
  });

  final String? id;
  final String locationId;
  final BackupSchedule schedule;
  final bool onlyWhenChanged;
  final int keep;
}

/// Whether one more desktop destination may be added to a vault that has
/// [current] (R5: at most [maxDestinationsPerKind]).
bool canAddDesktopDestination(Iterable<DesktopDestination> current) =>
    current.length < maxDestinationsPerKind;

/// Whether one more server destination may be added to a vault that has
/// [current], by the same limit.
bool canAddServerDestination(Iterable<HostedServerDestination> current) =>
    current.length < maxDestinationsPerKind;

/// Whether [candidate] is already one of [existing] (R5, R43): two server
/// places by location id; two desktop places (cloud or folder) by resolved
/// path, ignoring a trailing slash. A server place never equals a desktop one.
/// The caller resolves symlinks first (the stored paths are resolved).
bool isDuplicateDestination(
  BackupPlace candidate,
  Iterable<BackupPlace> existing,
) => existing.any((e) => _samePlace(candidate, e));

bool _samePlace(BackupPlace a, BackupPlace b) => switch ((a, b)) {
  (ServerPlace(locationId: final x), ServerPlace(locationId: final y)) =>
    x == y,
  (ServerPlace(), _) || (_, ServerPlace()) => false,
  _ => _trimSlash(_desktopPath(a)) == _trimSlash(_desktopPath(b)),
};

String _desktopPath(BackupPlace place) => switch (place) {
  CloudPlace(:final path) || FolderPlace(:final path) => path,
  ServerPlace(:final locationPath) => locationPath,
};

/// [path] without trailing slashes; the root `/` stays `/`.
String _trimSlash(String path) {
  var end = path.length;
  while (end > 1 && path[end - 1] == '/') {
    end--;
  }
  return path.substring(0, end);
}

/// The page the Backups sheet shows (U1a/U2 navigate with
/// `backupSheetRouteProvider`).
sealed class BackupSheetRoute {
  const BackupSheetRoute();
}

/// The card and the destination groups.
final class BackupSheetList extends BackupSheetRoute {
  const BackupSheetList();

  @override
  bool operator ==(Object other) => other is BackupSheetList;

  @override
  int get hashCode => (BackupSheetList).hashCode;

  @override
  String toString() => 'BackupSheetList()';
}

/// The add page for a destination of [kind].
final class BackupSheetAdd extends BackupSheetRoute {
  const BackupSheetAdd(this.kind);

  final DestinationKind kind;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is BackupSheetAdd && other.kind == kind;

  @override
  int get hashCode => Object.hash(BackupSheetAdd, kind);

  @override
  String toString() => 'BackupSheetAdd(${kind.name})';
}

/// The edit page of the destination [destinationId].
final class BackupSheetEdit extends BackupSheetRoute {
  const BackupSheetEdit(this.destinationId);

  final String destinationId;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BackupSheetEdit && other.destinationId == destinationId;

  @override
  int get hashCode => Object.hash(BackupSheetEdit, destinationId);

  @override
  String toString() => 'BackupSheetEdit($destinationId)';
}

// JSON readers: a missing or null key is null; any other type is a
// FormatException.

String? _readString(Map<String, Object?> json, String key) {
  final v = json[key];
  if (v == null) return null;
  if (v is String) return v;
  throw FormatException('"$key" must be a string, got ${v.runtimeType}');
}

String _requireString(Map<String, Object?> json, String key) =>
    _readString(json, key) ?? (throw FormatException('"$key" is missing'));

int? _readInt(Map<String, Object?> json, String key) {
  final v = json[key];
  if (v == null) return null;
  if (v is int) return v;
  throw FormatException('"$key" must be an integer, got ${v.runtimeType}');
}

bool? _readBool(Map<String, Object?> json, String key) {
  final v = json[key];
  if (v == null) return null;
  if (v is bool) return v;
  throw FormatException('"$key" must be a boolean, got ${v.runtimeType}');
}

const _maxInstantMs = 8640000000000000;

DateTime? _readInstant(Map<String, Object?> json, String key) {
  final ms = _readInt(json, key);
  if (ms == null) return null;
  // DateTime holds +-8.64e15 ms; a wider value is malformed input, not a
  // RangeError for the caller to miss.
  // Not `ms.abs()`: it overflows for the int64 minimum.
  if (ms < -_maxInstantMs || ms > _maxInstantMs) {
    throw FormatException('"$key" is not a valid time: $ms');
  }
  return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _mapEquals(Map<String, Object?> a, Map<String, Object?> b) {
  if (a.length != b.length) return false;
  for (final e in a.entries) {
    if (!b.containsKey(e.key) || b[e.key] != e.value) return false;
  }
  return true;
}
