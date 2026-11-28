// WI #321 (A0, D19, D23): the backup controller's public API. The abstract
// class, the providers' types and the in-flight set are frozen.
// WI #212 (A4b, Spec #197, D16): `LiveBackupsController`, the destinations
// controller behind `backupsControllerProvider`, below the #315 one.
// WI #324 (A3, D12, D23): the live controller. The local schedule (a check
// on open and on every hourly tick), "Back up now", the app-wide in-flight
// set, the warning, the state re-read write-through and the hosted status
// with its 2 s sheet poll.
import 'dart:async';
import 'dart:io' show Directory;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cli/backup_cli.dart';
import '../memex_cli.dart' show MemexException;
import '../vault_access/errors.dart';
import '../vault_access/hosted/backup.dart';
import '../vault_access/hosted/hosted_client.dart';
import '../vault_access/hosted/hosted_vault_access.dart'
    show hostedHttpClientProvider, vaultNotFoundCode;
import 'app_support_dir.dart';
import 'backup_messages.dart';
import 'backup_models.dart';
import 'backup_schedule.dart';
import 'backup_settings_state.dart';
import 'backup_state_reader.dart';
import 'clock.dart';
import 'desktop_backup_queue.dart';
import 'hosted_connection_state.dart';
import 'hosted_identity.dart';
import 'settings.dart';
import 'token_store.dart';
import 'vault_state.dart';

/// 24 hours, the D12 due interval.
const _dueAfterMs = 86400000;

/// The due rule (D12, Spec req 23), the Dart port of Rust `state::is_due`:
/// a check backs up when there is no [lastSuccessAt], when [lastSuccessAt] is
/// after [now] (the clock went backwards), or when 24 hours (86 400 000 ms)
/// or more have passed. Compares instants, never calendar fields.
bool isBackupDue(DateTime? lastSuccessAt, DateTime now) {
  if (lastSuccessAt == null) return true;
  final last = lastSuccessAt.millisecondsSinceEpoch;
  final at = now.millisecondsSinceEpoch;
  if (last > at) return true;
  return at - last >= _dueAfterMs;
}

// The provider folders `discoverBackupDestinations` offers (Spec req 20):
// `<provider folder>/Open Memex Backups`.
final _iCloudFolder = RegExp(
  r'/Library/Mobile Documents/com~apple~CloudDocs/Open Memex Backups$',
);
final _googleDriveFolder = RegExp(
  r'/Library/CloudStorage/GoogleDrive-[^/]+/My Drive/Open Memex Backups$',
);
final _oneDriveFolder = RegExp(
  r'/Library/CloudStorage/OneDrive-[^/]+/Open Memex Backups$',
);

/// The provider whose backup folder [destination] is, or null for a folder
/// chosen with "Choose folder…" (the card's `<where>` and `<provider>`).
BackupProvider? _providerOf(String destination) {
  var path = destination;
  while (path.length > 1 && path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  if (_iCloudFolder.hasMatch(path)) return BackupProvider.icloud;
  if (_googleDriveFolder.hasMatch(path)) return BackupProvider.googleDrive;
  if (_oneDriveFolder.hasMatch(path)) return BackupProvider.oneDrive;
  return null;
}

/// Backups for the open vault (D23): the automatic schedule, "Back up now",
/// the hosted status and its polling, and the per-vault view state the sheet
/// and the sidebar entry show. App-wide (not autoDispose), kept alive by
/// `Sidebar.build` watching [backupControllerProvider].
///
/// [state] holds the view state of each vault the controller has seen, so a
/// widget that watches the provider rebuilds when one changes.
abstract class BackupController
    extends StateNotifier<Map<VaultRef, BackupViewState>> {
  BackupController(super.state);

  /// [vault]'s current view state. A vault the controller hasn't seen reads
  /// as [BackupSheetMode.off] (`hosted` per the ref).
  BackupViewState viewStateOf(VaultRef vault);

  /// "Back up now" (without `--if-changed`) for a local vault, or the POST
  /// for a hosted one. Returns without any CLI or HTTP call while a backup of
  /// [vault] is in flight, however it started.
  Future<void> backUpNow(VaultRef vault);

  /// The Backups sheet opened on [vault]: re-reads the state, and for a
  /// hosted vault starts the 2 s poll while the server reports `in_progress`.
  void openSheet(VaultRef vault);

  /// The sheet closed: the hosted poll stops.
  void closeSheet(VaultRef vault);
}

const _hourly = Duration(hours: 1);
const _pollEvery = Duration(seconds: 2);

/// The last `backup-state.json` entry read for a vault, with the
/// destination it was read for.
class _StateEntry {
  const _StateEntry(this.destination, this.status);

  final String destination;
  final BackupStatus? status;
}

/// A failed run this controller started (`lastRunFailure`), kept in memory
/// because the CLI records some failures nowhere (exit 2, binary not found,
/// `network_filesystem`, `internal` before the lock).
class _RunFailure {
  const _RunFailure({
    required this.destination,
    required this.result,
    required this.at,
    required this.automatic,
    required this.warn,
    required this.seenAttemptAt,
  });

  final String destination;
  final BackupRunResult result;

  /// The state file's `lastAttemptAt` as read when the run ended (null: no
  /// entry). A later read with another attempt time is newer news; wall
  /// times are never compared, so a clock jump cannot keep the failure.
  final DateTime? seenAttemptAt;

  /// When the run ended (the card's `<failedAt>`).
  final DateTime at;

  /// The run was the scheduled one (false: "Back up now").
  final bool automatic;

  /// An automatic run failed since the last success: the entry warns.
  final bool warn;
}

/// A "Back up now" answered `backup_in_progress`.
class _BusyPress {
  const _BusyPress(this.destination, this.at, this.message);

  final String destination;
  final DateTime at;
  final String? message;
}

/// What the controller knows of one hosted vault's backups.
class _HostedEntry {
  /// The last answer of `GET` or `POST` (never [HostedBackupAlreadyRunning]).
  HostedBackupResult? last;

  /// The last call could not reach the server.
  bool unreachable = false;

  /// A `POST` is waiting for its answer.
  bool posting = false;

  /// The last `POST` answered 409 `backup_in_progress`; the next `GET` says.
  bool alreadyRunning = false;

  /// When this controller's `POST` started the running backup.
  DateTime? postedAt;

  /// This controller's `POST` started a backup whose result no answer has
  /// shown yet.
  bool pressed = false;

  /// `lastAttemptAt` of the result that backup left: a failure with this
  /// attempt time came from "Back up now", not the server's schedule.
  DateTime? manualAttemptAt;

  /// The number of requests sent; each request takes the next one.
  int sent = 0;

  /// A `GET` numbered at or below this was sent before the latest `POST`
  /// was sent or answered: its answer is older news and is dropped, so a
  /// slow `GET` cannot end the pressed backup or stop its poll.
  int staleUpTo = 0;

  BackupStatus? get status => switch (last) {
    HostedBackupOk(:final status) => status,
    _ => null,
  };

  bool get running =>
      posting || alreadyRunning || (status?.inProgress ?? false);
}

/// The real controller over A1's runner, state reader and hosted API and
/// A2's per-vault settings.
class LiveBackupController extends BackupController {
  LiveBackupController(this._ref) : super(const {}) {
    _clock = _ref.read(clockProvider);
    // Captured so a run that ends after dispose still clears the set.
    _inFlight = _ref.read(backupInFlightProvider.notifier);
    _ref.listen<Set<String>>(backupInFlightProvider, _onInFlightChanged);
    _ref.listen<VaultRef?>(
      currentVaultProvider,
      (_, next) => _onOpen(next),
      fireImmediately: true,
    );
    _tick = _clock.periodic(_hourly, (_) => _onTick());
  }

  final Ref _ref;
  late final AppClock _clock;
  late final StateController<Set<String>> _inFlight;
  late final Timer _tick;

  /// Local vault paths seen (their settings are listened to).
  final Set<String> _local = {};
  final Map<String, _StateEntry> _states = {};
  final Map<String, _RunFailure> _failures = {};

  /// When the run this controller started for a path began.
  final Map<String, DateTime> _startedAt = {};

  /// A "Back up now" answered `backup_in_progress`: the sheet says so until
  /// the next state read.
  final Map<String, _BusyPress> _busyPress = {};

  final Map<HostedVaultRef, _HostedEntry> _hosted = {};
  final Set<VaultRef> _sheets = {};
  final Map<HostedVaultRef, Timer> _polls = {};

  @override
  void dispose() {
    _tick.cancel();
    for (final t in _polls.values) {
      t.cancel();
    }
    _polls.clear();
    super.dispose();
  }

  // -------------------------------------------------------------------
  // Public API
  // -------------------------------------------------------------------

  @override
  BackupViewState viewStateOf(VaultRef vault) {
    if (!mounted) return state[vault] ?? _unseen(vault);
    return _compute(vault);
  }

  @override
  Future<void> backUpNow(VaultRef vault) async {
    switch (vault) {
      case LocalVaultRef(:final path):
        _see(path);
        final settings = _settingsOf(path);
        if (!settings.enabled || settings.destination == null) return;
        await _run(path, settings, automatic: false);
      case HostedVaultRef():
        await _hostedStart(vault);
    }
  }

  @override
  void openSheet(VaultRef vault) {
    _sheets.add(vault);
    switch (vault) {
      case LocalVaultRef(:final path):
        _see(path);
        final destination = _settingsOf(path).destination;
        if (destination == null) {
          _publish(vault);
          return;
        }
        unawaited(_readState(path, destination));
      case HostedVaultRef():
        unawaited(_hostedRead(vault));
    }
  }

  @override
  void closeSheet(VaultRef vault) {
    _sheets.remove(vault);
    _polls.remove(vault)?.cancel();
  }

  // -------------------------------------------------------------------
  // Schedule
  // -------------------------------------------------------------------

  void _onOpen(VaultRef? vault) {
    switch (vault) {
      case LocalVaultRef(:final path):
        unawaited(_check(path));
      case HostedVaultRef():
        unawaited(_hostedRead(vault));
      case null:
        break;
    }
  }

  /// The hourly tick checks the open vault only.
  void _onTick() {
    if (!mounted) return;
    _onOpen(_ref.read(currentVaultProvider));
  }

  /// Re-reads the state and, with backups and automatic on, backs up with
  /// `--if-changed` when due.
  Future<void> _check(String path) async {
    _see(path);
    final destination = _settingsOf(path).destination;
    if (destination == null) {
      _publish(LocalVaultRef(path));
      return;
    }
    await _readState(path, destination);
    if (!mounted) return;
    final settings = _settingsOf(path);
    if (!settings.enabled ||
        !settings.automatic ||
        settings.destination != destination) {
      return;
    }
    final last = _states[path]?.status?.lastSuccessAt;
    if (!isBackupDue(last, _clock.now())) return;
    // A vault closed while its state was read (an open-vault delete may be
    // moving its folder, Spec #357 Req 33) is not backed up.
    if (_ref.read(currentVaultProvider) != LocalVaultRef(path)) return;
    await _run(path, settings, automatic: true);
  }

  /// The one run path, automatic or "Back up now". Returns with no runner
  /// call while [path] is in flight.
  Future<void> _run(
    String path,
    VaultBackupSettings settings, {
    required bool automatic,
  }) async {
    final destination = settings.destination!;
    final busy = _inFlight.state;
    if (busy.contains(path)) return;
    final runner = _ref.read(backupRunnerProvider);
    final before = _attemptAt(path, destination);
    _startedAt[path] = _clock.now();
    _inFlight.state = {...busy, path};
    try {
      BackupRunResult result;
      try {
        result = await runner.backup(
          vaultPath: path,
          destination: destination,
          keep: settings.keep,
          ifChanged: automatic,
        );
      } catch (e) {
        result = BackupFailure(code: 'internal', message: '$e');
      }
      if (!mounted) return;
      await _readState(path, destination, publish: false);
      if (!mounted) return;
      _record(
        path,
        destination,
        result,
        automatic: automatic,
        // An unreadable file after the run keeps the attempt seen before it.
        seenAttemptAt: _attemptAt(path, destination) ?? before,
      );
    } finally {
      _startedAt.remove(path);
      _inFlight.state = {..._inFlight.state}..remove(path);
    }
  }

  void _record(
    String path,
    String destination,
    BackupRunResult result, {
    required bool automatic,
    required DateTime? seenAttemptAt,
  }) {
    switch (result) {
      case BackupCreated() || BackupUnchanged():
        _failures.remove(path);
      case BackupFailure(code: 'backup_in_progress', :final message):
        // Not a failure: no warning, state untouched, the next tick decides.
        if (!automatic) {
          _busyPress[path] = _BusyPress(destination, _clock.now(), message);
        }
      case BackupFailure() || BackupTooOld() || BackupBinaryNotFound():
        final previous = _failures[path];
        final warned =
            previous != null &&
            previous.destination == destination &&
            previous.warn;
        _failures[path] = _RunFailure(
          destination: destination,
          result: result,
          at: _clock.now(),
          automatic: automatic,
          warn: automatic || warned,
          seenAttemptAt: seenAttemptAt,
        );
    }
  }

  /// The write-through: re-reads `backup-state.json` for [destination].
  Future<void> _readState(
    String path,
    String destination, {
    bool publish = true,
  }) async {
    _busyPress.remove(path);
    BackupStatus? status;
    try {
      status = await _ref
          .read(backupStateReaderProvider)
          .read(vaultPath: path, destination: destination);
    } catch (_) {
      // An unreadable file reads as no entry.
      status = null;
    }
    if (!mounted) return;
    _states[path] = _StateEntry(destination, status);
    final failure = _failures[path];
    final attempted = status?.lastAttemptAt;
    if (failure != null &&
        failure.destination == destination &&
        attempted != null &&
        attempted != failure.seenAttemptAt) {
      // A later attempt (a scheduled `memex backup`) is newer news.
      _failures.remove(path);
    }
    if (publish) _publish(LocalVaultRef(path));
  }

  /// `lastAttemptAt` of the last state read for [path] at [destination].
  DateTime? _attemptAt(String path, String destination) {
    final entry = _states[path];
    if (entry == null || entry.destination != destination) return null;
    return entry.status?.lastAttemptAt;
  }

  // -------------------------------------------------------------------
  // Hosted
  // -------------------------------------------------------------------

  /// One `GET`; only for the open vault (the API is the open vault's).
  Future<void> _hostedRead(HostedVaultRef vault) async {
    if (!mounted) return;
    final api = _apiFor(vault);
    if (api == null) return;
    final entry = _hosted.putIfAbsent(vault, _HostedEntry.new);
    final id = ++entry.sent;
    try {
      final result = await api.status();
      if (!mounted) return;
      if (id <= entry.staleUpTo) return;
      _applyHosted(entry, result);
    } on VaultUnreachableException {
      if (!mounted || id <= entry.staleUpTo) return;
      entry.unreachable = true;
    } catch (_) {
      // Anything else leaves the last value as it was.
      if (!mounted) return;
    }
    _publish(vault);
    _schedulePoll(vault);
  }

  /// The hosted "Back up now": one `POST`, never while one is pending or the
  /// server reports a backup running.
  Future<void> _hostedStart(HostedVaultRef vault) async {
    final entry = _hosted.putIfAbsent(vault, _HostedEntry.new);
    if (entry.running) return;
    final api = _apiFor(vault);
    if (api == null) return;
    entry.posting = true;
    entry.postedAt = _clock.now();
    entry.staleUpTo = ++entry.sent;
    _publish(vault);
    try {
      final result = await api.start();
      if (!mounted) return;
      _applyHosted(entry, result, posted: true);
    } on VaultUnreachableException {
      if (!mounted) return;
      entry.unreachable = true;
    } catch (_) {
      if (!mounted) return;
    } finally {
      entry.posting = false;
      if (!entry.pressed) entry.postedAt = null;
      // A `GET` sent while the `POST` waited answers older news than it.
      entry.staleUpTo = entry.sent;
    }
    _publish(vault);
    _schedulePoll(vault);
  }

  HostedBackupApi? _apiFor(HostedVaultRef vault) {
    if (_ref.read(currentVaultProvider) != vault) return null;
    return _ref.read(hostedBackupApiProvider);
  }

  void _applyHosted(
    _HostedEntry entry,
    HostedBackupResult result, {
    bool posted = false,
  }) {
    entry.unreachable = false;
    if (result is HostedBackupAlreadyRunning) {
      // Someone else's backup, not this controller's press.
      entry.alreadyRunning = true;
      return;
    }
    entry.last = result;
    entry.alreadyRunning = false;
    if (result is! HostedBackupOk) {
      entry
        ..pressed = false
        ..postedAt = null;
      return;
    }
    if (posted) {
      entry.pressed = true;
      return;
    }
    if (!result.status.inProgress) {
      // The pressed backup has ended: its result carries this attempt time.
      if (entry.pressed) entry.manualAttemptAt = result.status.lastAttemptAt;
      entry
        ..pressed = false
        ..postedAt = null;
    }
  }

  /// The 2 s poll: one `GET` 2 s after the last answer while a sheet is open
  /// on [vault] and its backup runs; cancelled otherwise, and while the
  /// server cannot be reached (the hourly read and the next sheet open try
  /// again).
  void _schedulePoll(HostedVaultRef vault) {
    if (!mounted) return;
    final entry = _hosted[vault];
    final wanted =
        entry != null &&
        entry.running &&
        !entry.unreachable &&
        _sheets.contains(vault);
    if (!wanted) {
      _polls.remove(vault)?.cancel();
      return;
    }
    _polls[vault] ??= _clock.after(_pollEvery, () {
      _polls.remove(vault);
      unawaited(_hostedRead(vault));
    });
  }

  // -------------------------------------------------------------------
  // View state
  // -------------------------------------------------------------------

  VaultBackupSettings _settingsOf(String path) =>
      _ref.read(vaultBackupSettingsProvider(path));

  /// Starts following [path]'s settings, so turning backups off hides the
  /// warning at once.
  void _see(String path) {
    if (!_local.add(path)) return;
    _ref.listen<VaultBackupSettings>(
      vaultBackupSettingsProvider(path),
      (_, _) => _publish(LocalVaultRef(path)),
    );
  }

  void _onInFlightChanged(Set<String>? previous, Set<String> next) {
    if (!mounted) return;
    final before = previous ?? const <String>{};
    for (final path in {...before, ...next}) {
      if (before.contains(path) != next.contains(path) &&
          _local.contains(path)) {
        _publish(LocalVaultRef(path));
      }
    }
  }

  void _publish(VaultRef vault) {
    if (!mounted) return;
    final view = _compute(vault);
    if (state[vault] == view) return;
    state = {...state, vault: view};
  }

  BackupViewState _unseen(VaultRef vault) => BackupViewState(
    mode: BackupSheetMode.off,
    hosted: vault is HostedVaultRef,
  );

  BackupViewState _compute(VaultRef vault) => switch (vault) {
    LocalVaultRef(:final path) =>
      _local.contains(path) ? _localView(path) : _unseen(vault),
    HostedVaultRef() => _hostedView(vault),
  };

  BackupViewState _localView(String path) {
    final settings = _settingsOf(path);
    final destination = settings.destination;
    final entry = _states[path];
    final status = destination != null && entry?.destination == destination
        ? entry!.status
        : null;
    if (!settings.enabled || destination == null) {
      return BackupViewState(
        mode: BackupSheetMode.off,
        settings: settings,
        status: status,
      );
    }
    final stored = _failures[path];
    final failure = stored?.destination == destination ? stored : null;
    final warning =
        (failure?.warn ?? false) || (status?.lastAttemptFailed ?? false);
    final now = _clock.now();
    BackupViewState view(
      BackupSheetMode mode, {
      String? errorCode,
      BackupMessage? message,
      bool automatic = false,
      DateTime? failedAt,
      DateTime? startedAt,
    }) => BackupViewState(
      mode: mode,
      settings: settings,
      status: status,
      errorCode: errorCode,
      message: message,
      automatic: automatic,
      failedAt: failedAt,
      startedAt: startedAt,
      warning: warning,
    );
    BackupViewState failed(
      String code,
      String? raw, {
      required bool automatic,
      required DateTime failedAt,
    }) => view(
      BackupSheetMode.error,
      errorCode: code,
      automatic: automatic,
      failedAt: failedAt,
      message: backupFailureMessage(
        code: code,
        message: raw,
        automatic: automatic,
        failedAt: failedAt,
        now: now,
        destination: destination,
        provider: _providerOf(destination),
      ),
    );
    if (_inFlight.state.contains(path)) {
      return view(BackupSheetMode.backingUp, startedAt: _startedAt[path]);
    }
    final busy = _busyPress[path];
    if (busy != null && busy.destination == destination) {
      return failed(
        'backup_in_progress',
        busy.message,
        automatic: false,
        failedAt: busy.at,
      );
    }
    if (failure != null) {
      switch (failure.result) {
        case BackupTooOld():
          return view(
            BackupSheetMode.memexTooOld,
            message: backupTooOldMessage(),
            automatic: failure.automatic,
            failedAt: failure.at,
          );
        case BackupBinaryNotFound():
          return view(
            BackupSheetMode.binaryNotFound,
            message: backupBinaryNotFoundMessage(),
            automatic: failure.automatic,
            failedAt: failure.at,
          );
        case BackupFailure(:final code, :final message):
          return failed(
            code,
            message,
            automatic: failure.automatic,
            failedAt: failure.at,
          );
        case BackupCreated() || BackupUnchanged():
          break;
      }
    }
    if (status == null || status.lastResult == null) {
      return view(BackupSheetMode.neverBackedUp);
    }
    if (status.lastAttemptFailed) {
      // Recorded by a run this controller did not start (a scheduled
      // `memex backup`, or an earlier session).
      return failed(
        status.lastResult!,
        status.lastError,
        automatic: true,
        failedAt: status.lastAttemptAt ?? now,
      );
    }
    return view(BackupSheetMode.success);
  }

  BackupViewState _hostedView(HostedVaultRef vault) {
    final entry = _hosted[vault];
    if (entry == null) return _unseen(vault);
    final last = entry.last;
    final status = entry.status;
    final enabled = status?.enabled ?? false;
    final warning = enabled && (status?.lastAttemptFailed ?? false);
    BackupViewState view(BackupSheetMode mode, {DateTime? startedAt}) =>
        BackupViewState(
          mode: mode,
          hosted: true,
          status: status,
          startedAt: startedAt,
          warning: warning,
        );
    if (entry.unreachable && !entry.posting) {
      // The sheet's unreachable state, whatever was read before; the warning
      // stays as the last status left it (31a).
      return view(BackupSheetMode.hostedUnreachable);
    }
    if (last is HostedBackupServerTooOld) {
      return view(BackupSheetMode.hostedServerTooOld);
    }
    if (last is HostedBackupNotConfigured || (last != null && !enabled)) {
      return view(BackupSheetMode.hostedNotConfigured);
    }
    if (entry.running) {
      return view(BackupSheetMode.backingUp, startedAt: entry.postedAt);
    }
    if (status == null) return view(BackupSheetMode.off);
    if (status.lastResult == null) return view(BackupSheetMode.neverBackedUp);
    if (status.lastAttemptFailed) {
      final code = status.lastResult!;
      final attempted = status.lastAttemptAt;
      final now = _clock.now();
      // A failure left by this controller's "Back up now" carries the
      // attempt time the pressed backup ended with; any other is the
      // server's schedule.
      final automatic = attempted == null || attempted != entry.manualAttemptAt;
      final failedAt = attempted ?? now;
      return BackupViewState(
        mode: BackupSheetMode.error,
        hosted: true,
        status: status,
        errorCode: code,
        automatic: automatic,
        failedAt: failedAt,
        message: backupFailureMessage(
          code: code,
          message: status.lastError,
          automatic: automatic,
          failedAt: failedAt,
          now: now,
          serverName: _ref.read(hostedServerNameProvider(vault.serverId)),
        ),
        warning: warning,
      );
    }
    return view(BackupSheetMode.success);
  }
}

final backupControllerProvider =
    StateNotifierProvider<BackupController, Map<VaultRef, BackupViewState>>(
      (ref) => LiveBackupController(ref),
    );

/// The local vault paths with a backup running right now (manual or
/// automatic), app-wide. The "Back up now" button is disabled while the open
/// vault's path is in it, and an automatic check never starts for a path in
/// it.
final backupInFlightProvider = StateProvider<Set<String>>(
  (ref) => const <String>{},
);

// ---------------------------------------------------------------------------
// WI #206 (A0, Spec #197, ruling D13, D16): the destinations controller's
// public API, beside the #315 one above (which U5 deletes). A4b (#212) fills
// `LiveBackupsController`; U1a-U3 read only `backupsControllerProvider`.
// ---------------------------------------------------------------------------

/// Backups of every vault with destinations, open or not (R19-R26, R36-R50).
/// [state] holds each vault's [VaultBackupsView], so a widget watching the
/// provider rebuilds when one changes.
abstract class BackupsController
    extends StateNotifier<Map<VaultRef, VaultBackupsView>> {
  BackupsController(super.state);

  /// [vault]'s view. A vault the controller hasn't seen reads as a view with
  /// no destinations.
  VaultBackupsView viewOf(VaultRef vault);

  /// The card's "back up now" (R37): every destination of [vault], always
  /// writing a file. A destination already running or queued is skipped.
  Future<void> backUpNow(VaultRef vault);

  /// A row menu's "back up now" (R40): the destination [destinationId] only.
  Future<void> backUpDestinationNow(VaultRef vault, String destinationId);

  /// Saves [vault]'s server destinations as [entries] against [revision]
  /// (R53). A [DestinationsConflict] re-reads the list and sets the server
  /// group's `conflict` (P6); a [DestinationsSaved] body becomes the view.
  Future<SaveDestinationsResult> saveServerDestinations(
    HostedVaultRef vault, {
    required int revision,
    required List<HostedDestinationEntry> entries,
  });

  /// Adds [destination] to [vault]'s desktop destinations (through A2's
  /// save). False when the limit or the duplicate rule refuses it.
  Future<bool> addDesktopDestination(
    VaultRef vault,
    DesktopDestination destination,
  );

  /// Replaces the desktop destination with [destination]'s id (schedule,
  /// only-when-changed and keep, R6). False when refused.
  Future<bool> updateDesktopDestination(
    VaultRef vault,
    DesktopDestination destination,
  );

  /// Removes the desktop destination [destinationId]; deletes no backup file
  /// (R7).
  Future<void> removeDesktopDestination(VaultRef vault, String destinationId);

  /// The Backups sheet opened on [vault] (re-reads, and polls a hosted
  /// vault's destinations every 2 s while a run is in progress).
  void openSheet(VaultRef vault);

  /// The sheet closed: polling stops.
  void closeSheet(VaultRef vault);

  /// The vault picker opened listing [vaults] (P5: their warning lines).
  void pickerOpened(List<VaultRef> vaults);
}

/// The destinations controller (D16: A4b owns it; U1a-U3 only read it). The
/// app root keeps it alive (`_OpenMemexAppState.initState`).
final backupsControllerProvider =
    StateNotifierProvider<BackupsController, Map<VaultRef, VaultBackupsView>>(
      (ref) => LiveBackupsController(ref),
    );

// ---------------------------------------------------------------------------
// WI #212 (A4b, D16): the seams `LiveBackupsController` reaches vaults that
// aren't open through.
// ---------------------------------------------------------------------------

/// One `GET /api/v1/info` (`HostedClient.probeServer`) of the saved vault
/// server [serverId], with its saved access token. The controller compares
/// the kind `== ServerProbeKind.connected`, never switching on it.
typedef BackupServerProbe = Future<ServerProbe> Function(String serverId);

/// Probes a saved vault server for the destinations controller (R20, R23).
/// The access token of a server is read from the token store once and kept
/// until the server's saved settings change (the edit-server dialog saved a
/// token, name or URL) or the server refuses it, never per tick (residual
/// risk of #212). A server id with no saved server or no token answers
/// [ServerProbeKind.unauthorized] and sends nothing.
final backupServerProbeProvider = Provider<BackupServerProbe>((ref) {
  final tokens = ref.watch(_backupServerTokensProvider);
  return (serverId) async {
    final server = _savedServer(ref, serverId);
    if (server == null) return const ServerProbe(ServerProbeKind.unauthorized);
    final token = await tokens.of(server);
    if (token == null) return const ServerProbe(ServerProbeKind.unauthorized);
    final probe = await HostedClient(
      ref,
      serverId: server.id,
      serverName: server.name,
      serverUrl: server.url,
      accessToken: token,
      httpClient: ref.read(hostedHttpClientProvider),
    ).probeServer();
    if (probe.kind == ServerProbeKind.unauthorized) {
      tokens.refused(server, token);
    }
    return probe;
  };
});

/// The backup routes of hosted vault [vault], open or not (R50 picker
/// fetches, R51-R54). For the open hosted vault it answers
/// `hostedBackupApiProvider`'s api (the only one whose `vault_not_found`
/// turns the vault-gone flow on); for another vault on a saved server, an
/// api over that server's saved access token; null when [vault]'s server is
/// not saved.
final backupsHostedApiProvider =
    Provider.family<HostedBackupApi?, HostedVaultRef>((ref, vault) {
      if (ref.watch(currentVaultProvider) == vault) {
        final open = ref.watch(hostedBackupApiProvider);
        if (open != null) return open;
      }
      final saved = ref.watch(
        settingsProvider.select(
          (s) => s.savedServers.any((server) => server.id == vault.serverId),
        ),
      );
      if (!saved) return null;
      return _SavedServerBackupApi(
        ref,
        vault,
        ref.watch(_backupServerTokensProvider),
      );
    });

/// The saved server [serverId], or null.
SavedServer? _savedServer(Ref ref, String serverId) {
  for (final server in ref.read(settingsProvider).savedServers) {
    if (server.id == serverId) return server;
  }
  return null;
}

/// Each saved server's access token, read from the token store once per
/// saved-settings object of that server. Every in-app token write
/// (`SettingsController.saveServer` / `updateServer`) replaces the
/// [SavedServer], so a changed token is read again on the next use; so is a
/// token the server refused. A missing or unreadable token reads as null and
/// is not kept: the next use reads again.
class _ServerTokens {
  _ServerTokens(this._store);

  final TokenStore _store;
  final Map<String, (SavedServer, Future<String?>)> _tokens = {};

  /// [server]'s access token, or null.
  Future<String?> of(SavedServer server) async {
    final kept = _tokens[server.id];
    if (kept != null && identical(kept.$1, server)) return kept.$2;
    final read = _load(server.id);
    _tokens[server.id] = (server, read);
    final token = await read;
    if (token == null && identical(_tokens[server.id]?.$2, read)) {
      _tokens.remove(server.id);
    }
    return token;
  }

  /// [server] refused [token] (401): the next use reads the store again.
  void refused(SavedServer server, String token) {
    final kept = _tokens[server.id];
    if (kept == null || !identical(kept.$1, server)) return;
    // Only the entry that produced [token]; a newer read stays.
    unawaited(
      kept.$2.then((current) {
        if (current == token && identical(_tokens[server.id], kept)) {
          _tokens.remove(server.id);
        }
      }),
    );
  }

  Future<String?> _load(String serverId) async {
    try {
      final token = await _store.read(serverId);
      return token == null || token.isEmpty ? null : token;
    } catch (_) {
      return null;
    }
  }
}

final _backupServerTokensProvider = Provider<_ServerTokens>(
  (ref) => _ServerTokens(ref.watch(tokenStoreProvider)),
);

/// [HostedBackupApi] of a hosted vault that isn't open: a
/// [ClientHostedBackupApi] over its saved server and access token, made
/// again when either changes (an edited server, a replaced token). Without a
/// token the destinations routes answer [DestinationsUnauthorized] and the
/// legacy ones throw.
class _SavedServerBackupApi implements HostedBackupApi {
  _SavedServerBackupApi(this._ref, this._vault, this._tokens);

  final Ref _ref;
  final HostedVaultRef _vault;
  final _ServerTokens _tokens;
  _Made? _made;

  Future<_Made?> _client() async {
    final server = _savedServer(_ref, _vault.serverId);
    if (server == null) return null;
    final token = await _tokens.of(server);
    if (token == null) return null;
    final made = _made;
    if (made != null && identical(made.server, server) && made.token == token) {
      return made;
    }
    return _made = _Made(
      server,
      token,
      ClientHostedBackupApi(
        client: HostedClient(
          _ref,
          serverId: server.id,
          serverName: server.name,
          serverUrl: server.url,
          accessToken: token,
          httpClient: _ref.read(hostedHttpClientProvider),
        ),
        vaultName: _vault.vaultName,
      ),
    );
  }

  /// [result], after dropping a token the server refused.
  T _seen<T>(_Made made, T result) {
    if (result is DestinationsUnauthorized) {
      _tokens.refused(made.server, made.token);
    }
    return result;
  }

  Future<HostedBackupResult> _legacy(
    String operation,
    Future<HostedBackupResult> Function(ClientHostedBackupApi api) call,
  ) async {
    final made = await _client();
    if (made == null) {
      throw MemexException(
        '$operation failed: no access token is saved',
        code: 'unauthorized',
      );
    }
    try {
      return await call(made.api);
    } on MemexException catch (e) {
      if (e.code == 'unauthorized') _tokens.refused(made.server, made.token);
      rethrow;
    }
  }

  @override
  Future<HostedBackupResult> status() =>
      _legacy('backup status', (api) => api.status());

  @override
  Future<HostedBackupResult> start() =>
      _legacy('backup start', (api) => api.start());

  @override
  Future<DestinationsResult> destinations() async {
    final made = await _client();
    if (made == null) return const DestinationsUnauthorized();
    return _seen(made, await made.api.destinations());
  }

  @override
  Future<SaveDestinationsResult> saveDestinations(
    int revision,
    List<HostedDestinationEntry> entries,
  ) async {
    final made = await _client();
    if (made == null) return const DestinationsUnauthorized();
    return _seen(made, await made.api.saveDestinations(revision, entries));
  }

  @override
  Future<RunDestinationResult> runDestination(String id) async {
    final made = await _client();
    if (made == null) return const DestinationsUnauthorized();
    return _seen(made, await made.api.runDestination(id));
  }
}

/// A [ClientHostedBackupApi] with the saved server and token it was made
/// for.
class _Made {
  const _Made(this.server, this.token, this.api);

  final SavedServer server;
  final String token;
  final ClientHostedBackupApi api;
}

// ---------------------------------------------------------------------------
// WI #212 (A4b): the live destinations controller.
// ---------------------------------------------------------------------------

/// The desktop check interval (R20): it also covers waking from sleep.
const _checkEvery = Duration(minutes: 1);

const _locationMissingCode = 'backup_location_missing';

/// `backup_in_progress` (the vault is locked by another `memex backup`) is
/// not a failure (R23): the destination runs at the next check.
const _vaultLockedCode = 'backup_in_progress';

/// What the last answer of a hosted vault's destinations routes said.
enum _ListKind { unknown, listed, notConfigured, tooOld }

/// What the controller knows of one hosted vault's server destinations.
class _ServerList {
  /// The last list the server sent (GET, PUT or run body).
  HostedDestinations? listing;
  _ListKind kind = _ListKind.unknown;

  /// For [_ListKind.tooOld]: the legacy `GET …/backup` status.
  BackupStatus? legacy;

  /// When the last list or legacy status was read ("as of", R42).
  DateTime? readAt;

  /// A save met 409 `backup_settings_conflict` (P6); cleared by a save that
  /// succeeds and by closing the sheet.
  bool conflict = false;

  /// When a call first answered `vault_not_found` (R25, P4); cleared by any
  /// other answer from the server.
  DateTime? goneAt;

  /// The number of `GET`s sent; each takes the next one.
  int sent = 0;

  /// A `GET` numbered at or below this was sent before a PUT or run body
  /// was applied: its answer is older news and is dropped.
  int staleUpTo = 0;

  bool get running => switch (kind) {
    _ListKind.listed => listing?.destinations.any((d) => d.inProgress) ?? false,
    _ListKind.tooOld => legacy?.inProgress ?? false,
    _ => false,
  };
}

/// One desktop destination's state file entry, with the folder it was read
/// for (an edit keeps the id; a different folder has no history yet) and
/// how many of its run ends the controller had seen when the read started.
class _History {
  const _History(this.path, this.status, this.ends);

  final String path;
  final BackupStatus? status;
  final int ends;
}

/// The live [BackupsController] over A1's `evaluateSchedule`, A2's desktop
/// settings, A3's hosted api, A4a's queue and the state reader.
///
/// - Desktop checks run at launch, on a one-minute tick and when a hosted
///   server answers again, over every vault with desktop destinations, open
///   or not. A due destination is enqueued once: never while the queue has
///   it, never while its hosted server doesn't answer.
/// - Each check probes a hosted server at most once, and only when one of
///   its vaults has a due desktop destination.
/// - The open hosted vault's destinations are read on open and on every
///   tick, and every 2 s while its sheet is open and a run is in progress.
class LiveBackupsController extends BackupsController {
  LiveBackupsController(this._ref)
    : super(const <VaultRef, VaultBackupsView>{}) {
    _clock = _ref.read(clockProvider);
    _queue = _ref.read(desktopBackupQueueProvider);
    _runEnds = _queue.runEnds.listen(_onRunEnd);
    _ref.listen<Map<VaultRef, List<DesktopDestination>>>(
      allDesktopDestinationsProvider,
      (_, next) => _onDesktopChanged(next),
    );
    _ref.listen<VaultRef?>(
      currentVaultProvider,
      (_, next) => _onOpen(next),
      fireImmediately: true,
    );
    _tick = _clock.periodic(_checkEvery, (_) => _onTick());
    unawaited(_check());
  }

  final Ref _ref;
  late final AppClock _clock;
  late final DesktopBackupQueue _queue;
  late final StreamSubscription<DesktopRunEnd> _runEnds;
  late final Timer _tick;

  /// Every vault the controller publishes a view of.
  final Set<VaultRef> _known = {};
  final Set<String> _watchedServers = {};

  final Map<(VaultRef, String), _History> _history = {};

  /// When the queue last reported a run of a destination id ended.
  final Map<String, DateTime> _endedAt = {};

  /// How many run ends of each destination id the queue reported.
  final Map<String, int> _ends = {};

  /// When a check first found a hosted desktop destination due and not run.
  final Map<(VaultRef, String), DateTime> _firstDue = {};

  /// Local vault paths whose folder the last check did not find (R23).
  final Map<String, bool> _folderMissing = {};

  /// Whether each server answered last (null: not known yet).
  final Map<String, bool> _reach = {};

  /// This tick's probe of each server (cleared on every tick).
  final Map<String, Future<bool>> _probeMemo = {};
  final Set<String> _probing = {};

  final Map<HostedVaultRef, _ServerList> _lists = {};
  final Set<VaultRef> _sheets = {};
  final Map<HostedVaultRef, Timer> _polls = {};

  /// The vaults the picker listed last (until a vault opens).
  final List<VaultRef> _pickerVaults = [];

  bool _checking = false;
  bool _checkAgain = false;

  @override
  void dispose() {
    _tick.cancel();
    for (final poll in _polls.values) {
      poll.cancel();
    }
    _polls.clear();
    unawaited(_runEnds.cancel());
    super.dispose();
  }

  // -------------------------------------------------------------------
  // Public API
  // -------------------------------------------------------------------

  @override
  VaultBackupsView viewOf(VaultRef vault) {
    if (!mounted) return state[vault] ?? VaultBackupsView(vault: vault);
    return _compute(vault);
  }

  @override
  Future<void> backUpNow(VaultRef vault) async {
    if (!mounted) return;
    _see(vault);
    if (vault is HostedVaultRef) {
      // Disabled while the server doesn't answer (R42).
      if (_reach[vault.serverId] == false) return;
      await _serverBackUpNow(vault);
      if (!mounted) return;
      // The server side found it not answering: no desktop runs either.
      if (_reach[vault.serverId] == false) {
        _publishAll();
        return;
      }
    }
    for (final d in _desktopOf(vault)) {
      _enqueue(vault, d, manual: true);
    }
    _publishAll();
  }

  @override
  Future<void> backUpDestinationNow(
    VaultRef vault,
    String destinationId,
  ) async {
    if (!mounted) return;
    _see(vault);
    final desktop = _desktopOf(vault)
        .where((d) => d.id == destinationId)
        .firstOrNull;
    if (desktop != null) {
      if (vault is HostedVaultRef && _reach[vault.serverId] == false) return;
      _enqueue(vault, desktop, manual: true);
      _publishAll();
      return;
    }
    if (vault is! HostedVaultRef) return;
    final list = _lists[vault];
    final api = _ref.read(backupsHostedApiProvider(vault));
    final listed =
        list?.listing?.destinations.any((d) => d.id == destinationId) ?? false;
    if (list == null || api == null || !listed) return;
    await _runServer(vault, list, api, destinationId);
    if (!mounted) return;
    _publishAll();
    _schedulePoll(vault);
  }

  @override
  Future<SaveDestinationsResult> saveServerDestinations(
    HostedVaultRef vault, {
    required int revision,
    required List<HostedDestinationEntry> entries,
  }) async {
    final api = _ref.read(backupsHostedApiProvider(vault));
    if (api == null) return const DestinationsUnreachable();
    _see(vault);
    final list = _lists.putIfAbsent(vault, _ServerList.new);
    SaveDestinationsResult result;
    try {
      result = await api.saveDestinations(revision, entries);
    } catch (e) {
      result = DestinationsError('internal', '$e');
    }
    if (!mounted) return result;
    switch (result) {
      case DestinationsSaved(:final destinations):
        // The PUT body is the list (R53): no GET.
        list.staleUpTo = list.sent;
        _setListing(list, destinations);
        list.conflict = false;
        _setReach(vault.serverId, true);
      case DestinationsConflict():
        // P6: re-read once and say so.
        list.conflict = true;
        await _fetch(vault);
        if (!mounted) return result;
      case DestinationsUnreachable():
        _setReach(vault.serverId, false);
      case DestinationsVaultGone():
        list.goneAt ??= _clock.now();
      case DestinationsServerTooOld():
        list.kind = _ListKind.tooOld;
      case _:
        break;
    }
    _publishAll();
    _schedulePoll(vault);
    return result;
  }

  @override
  Future<bool> addDesktopDestination(
    VaultRef vault,
    DesktopDestination destination,
  ) async {
    final current = _desktopOf(vault);
    if (!canAddDesktopDestination(current)) return false;
    if (current.any((d) => d.id == destination.id)) return false;
    if (isDuplicateDestination(
      destination.place,
      current.map((d) => d.place),
    )) {
      return false;
    }
    return _saveDesktop(vault, [...current, destination]);
  }

  @override
  Future<bool> updateDesktopDestination(
    VaultRef vault,
    DesktopDestination destination,
  ) async {
    final current = _desktopOf(vault);
    final index = current.indexWhere((d) => d.id == destination.id);
    if (index < 0) return false;
    final others = [...current]..removeAt(index);
    if (isDuplicateDestination(destination.place, others.map((d) => d.place))) {
      return false;
    }
    final next = [...current];
    next[index] = destination;
    return _saveDesktop(vault, next);
  }

  @override
  Future<void> removeDesktopDestination(
    VaultRef vault,
    String destinationId,
  ) async {
    final current = _desktopOf(vault);
    if (!current.any((d) => d.id == destinationId)) return;
    final saved = await _saveDesktop(vault, [
      for (final d in current)
        if (d.id != destinationId) d,
    ]);
    if (!saved || !mounted) return;
    _history.remove((vault, destinationId));
    _firstDue.remove((vault, destinationId));
    _endedAt.remove(destinationId);
    _ends.remove(destinationId);
    _publishAll();
  }

  @override
  void openSheet(VaultRef vault) {
    if (!mounted) return;
    _sheets.add(vault);
    _see(vault);
    unawaited(_refresh(vault));
    if (vault is HostedVaultRef) unawaited(_fetch(vault));
  }

  @override
  void closeSheet(VaultRef vault) {
    _sheets.remove(vault);
    if (vault is HostedVaultRef) {
      _polls.remove(vault)?.cancel();
      // The next publish drops it; none here, as a sheet closes while the
      // tree is torn down.
      _lists[vault]?.conflict = false;
    }
  }

  @override
  void pickerOpened(List<VaultRef> vaults) {
    if (!mounted) return;
    _pickerVaults
      ..clear()
      ..addAll(vaults);
    for (final vault in vaults) {
      _see(vault);
      unawaited(_refresh(vault));
      if (vault is HostedVaultRef && _answering(vault.serverId)) {
        unawaited(_fetch(vault));
      }
    }
  }

  // -------------------------------------------------------------------
  // Desktop checks
  // -------------------------------------------------------------------

  void _onOpen(VaultRef? vault) {
    if (!mounted) return;
    for (final polled in _polls.keys.toList()) {
      if (polled != vault) _polls.remove(polled)?.cancel();
    }
    _sheets.removeWhere((v) => v != vault);
    if (vault == null) return;
    _pickerVaults.clear();
    _see(vault);
    unawaited(_refresh(vault));
    if (vault is HostedVaultRef) unawaited(_fetch(vault));
  }

  void _onTick() {
    if (!mounted) return;
    _probeMemo.clear();
    unawaited(_check());
    final open = _ref.read(currentVaultProvider);
    if (open is HostedVaultRef) unawaited(_fetch(open));
  }

  void _onDesktopChanged(Map<VaultRef, List<DesktopDestination>> all) {
    if (!mounted) return;
    all.keys.forEach(_see);
    _publishAll();
  }

  /// One check at a time; a check asked for while one runs runs after it.
  Future<void> _check() async {
    if (_checking) {
      _checkAgain = true;
      return;
    }
    _checking = true;
    try {
      do {
        _checkAgain = false;
        await _checkOnce();
      } while (_checkAgain && mounted);
    } finally {
      _checking = false;
    }
  }

  Future<void> _checkOnce() async {
    // Never publishes from inside the listener or build that asked.
    await Future<void>.value();
    if (!mounted) return;
    final all = _ref.read(allDesktopDestinationsProvider);
    all.keys.forEach(_see);
    for (final MapEntry(key: vault, value: list) in all.entries) {
      await _readHistory(vault, list);
      if (!mounted) return;
    }
    // A run that ended while later vaults were read left its history behind:
    // read it again before judging it due.
    for (final MapEntry(key: vault, value: list) in all.entries) {
      final stale = [
        for (final d in list)
          if (_stale(vault, d)) d,
      ];
      if (stale.isEmpty) continue;
      await _readHistory(vault, stale);
      if (!mounted) return;
    }
    final now = _clock.now();
    final offsetAt = _ref.read(utcOffsetAtProvider);
    final hostedDue = <String, List<(HostedVaultRef, DesktopDestination)>>{};
    for (final MapEntry(key: vault, value: list) in all.entries) {
      if (vault case LocalVaultRef(:final path)) {
        _folderMissing[path] = !_folderExists(path);
      }
      for (final d in list) {
        final key = (vault, d.id);
        // Still stale (it ended again): the next check judges it.
        if (_stale(vault, d)) continue;
        final due =
            !_queue.isQueuedOrRunning(d.id) &&
            _evaluate(vault, d, now, offsetAt).due;
        if (!due) {
          _firstDue.remove(key);
          continue;
        }
        switch (vault) {
          case LocalVaultRef(:final path):
            if (!(_folderMissing[path] ?? false)) {
              _enqueue(vault, d, manual: false);
            }
          case HostedVaultRef(:final serverId):
            _firstDue.putIfAbsent(key, () => now);
            (hostedDue[serverId] ??= []).add((vault, d));
        }
      }
    }
    _publishAll();
    for (final MapEntry(key: serverId, value: due) in hostedDue.entries) {
      final answers = await _probe(serverId);
      if (!mounted) return;
      if (!answers) continue;
      for (final (vault, d) in due) {
        // A run of it ended during the probe: the next check judges it.
        if (_stale(vault, d)) continue;
        if (_enqueue(vault, d, manual: false)) _firstDue.remove((vault, d.id));
      }
    }
    _publishAll();
  }

  /// This tick's probe of [serverId]: at most one per server per tick.
  Future<bool> _probe(String serverId) =>
      _probeMemo[serverId] ??= _sendProbe(serverId);

  Future<bool> _sendProbe(String serverId) async {
    _probing.add(serverId);
    ServerProbe probe;
    try {
      probe = await _ref.read(backupServerProbeProvider)(serverId);
    } catch (_) {
      probe = const ServerProbe(ServerProbeKind.unreachable);
    } finally {
      _probing.remove(serverId);
    }
    final answers = probe.kind == ServerProbeKind.connected;
    if (mounted) _reach[serverId] = answers;
    return answers;
  }

  /// Queues [d] unless the queue already has it. True when queued.
  bool _enqueue(VaultRef vault, DesktopDestination d, {required bool manual}) {
    if (_queue.isQueuedOrRunning(d.id)) return false;
    return _queue.enqueue(
      DesktopBackupJob(vault: vault, destination: d, manual: manual),
    );
  }

  /// A run ended: its state file is re-read into the view (the write-through
  /// for the sheet, the sidebar and the picker).
  void _onRunEnd(DesktopRunEnd end) {
    if (!mounted) return;
    final vault = end.job.vault;
    final id = end.job.destination.id;
    _endedAt[id] = end.at;
    _ends[id] = (_ends[id] ?? 0) + 1;
    _firstDue.remove((vault, id));
    final current =
        _desktopOf(vault).where((d) => d.id == id).firstOrNull ??
        end.job.destination;
    unawaited(_readHistory(vault, [current]).then((_) => _publishAll()));
  }

  /// Re-reads [vault]'s desktop histories and publishes.
  Future<void> _refresh(VaultRef vault) async {
    // Never publishes from inside the listener or build that asked.
    await Future<void>.value();
    await _readHistory(vault, _desktopOf(vault));
    _publishAll();
  }

  Future<void> _readHistory(
    VaultRef vault,
    List<DesktopDestination> list,
  ) async {
    if (list.isEmpty || !mounted) return;
    final reader = _ref.read(backupStateReaderProvider);
    String? stateFile;
    if (vault is HostedVaultRef) {
      final support = _supportDir();
      if (support == null) return;
      stateFile = hostedBackupStateFile(support, vault);
    }
    for (final d in list) {
      final ends = _ends[d.id] ?? 0;
      BackupStatus? status;
      try {
        status = switch (vault) {
          LocalVaultRef(:final path) => await reader.read(
            vaultPath: path,
            destination: d.path,
          ),
          HostedVaultRef() => await reader.readFile(
            stateFile: stateFile!,
            destination: d.path,
          ),
        };
      } catch (_) {
        status = null;
      }
      if (!mounted) return;
      final key = (vault, d.id);
      // A read started after a later run end already landed: keep it.
      if ((_history[key]?.ends ?? 0) > ends) continue;
      _history[key] = _History(d.path, status, ends);
    }
  }

  /// Whether a run of [d] ended after its history was read.
  bool _stale(VaultRef vault, DesktopDestination d) {
    final history = _history[(vault, d.id)];
    return history != null && history.ends < (_ends[d.id] ?? 0);
  }

  /// The app-support folder, read only when a hosted vault's history is
  /// needed; null where it is not set up.
  String? _supportDir() {
    try {
      return _ref.read(appSupportDirProvider);
    } catch (_) {
      return null;
    }
  }

  static bool _folderExists(String path) {
    try {
      return Directory(path).existsSync();
    } catch (_) {
      return true;
    }
  }

  // -------------------------------------------------------------------
  // History and schedule
  // -------------------------------------------------------------------

  List<DesktopDestination> _desktopOf(VaultRef vault) =>
      _ref.read(desktopDestinationsProvider(vault));

  BackupStatus? _fileStatus(VaultRef vault, DesktopDestination d) {
    final history = _history[(vault, d.id)];
    return history != null && history.path == d.path ? history.status : null;
  }

  /// The newest failure kept in memory for [d] (R26: A4a's queue; R25: the
  /// vault gone from its server) that is not older than [file]'s last
  /// attempt, or null.
  DestinationFailure? _memoryFailure(
    VaultRef vault,
    DesktopDestination d,
    BackupStatus? file,
  ) {
    final candidates = <DestinationFailure>[];
    final kept = _queue.failureOf(d.id);
    if (kept != null && kept.code != _vaultLockedCode) {
      final ended = _endedAt[d.id];
      candidates.add(
        kept.at != null || ended == null
            ? kept
            : DestinationFailure(
                code: kept.code,
                message: kept.message,
                at: ended,
                recorded: kept.recorded,
              ),
      );
    }
    if (vault is HostedVaultRef) {
      final gone = _lists[vault]?.goneAt;
      if (gone != null) {
        candidates.add(DestinationFailure(code: vaultNotFoundCode, at: gone));
      }
    }
    final attempted = file?.lastAttemptAt;
    DestinationFailure? newest;
    for (final failure in candidates) {
      final at = failure.at;
      if (attempted != null && (at == null || at.isBefore(attempted))) {
        continue;
      }
      final best = newest?.at;
      if (newest == null ||
          (at != null && (best == null || at.isAfter(best)))) {
        newest = failure;
      }
    }
    return newest;
  }

  /// [file] with [memory] as its last attempt, for the schedule.
  static BackupStatus? _withFailure(
    BackupStatus? file,
    DestinationFailure? memory,
  ) {
    final at = memory?.at;
    if (memory == null || at == null) return file;
    return BackupStatus(
      lastAttemptAt: at,
      lastSuccessAt: file?.lastSuccessAt,
      lastResult: memory.code,
      lastError: memory.message,
      lastFile: file?.lastFile,
      lastFileCreatedAt: file?.lastFileCreatedAt,
      lastBytes: file?.lastBytes,
      lastFingerprint: file?.lastFingerprint,
    );
  }

  ScheduleEvaluation _evaluate(
    VaultRef vault,
    DesktopDestination d,
    DateTime now,
    UtcOffsetAt offsetAt,
  ) {
    final file = _fileStatus(vault, d);
    return evaluateSchedule(
      d.schedule,
      _withFailure(file, _memoryFailure(vault, d, file)),
      now,
      offsetAt,
    );
  }

  /// The failure a state entry or a server status records, or null.
  static DestinationFailure? _recordedFailure(BackupStatus? status) {
    if (status == null || !status.lastAttemptFailed) return null;
    final code = status.lastResult!;
    if (code == _vaultLockedCode) return null;
    return DestinationFailure(
      code: code,
      message: status.lastError,
      // D25: a missing location never reads "failed at <time>".
      at: code == _locationMissingCode ? null : status.lastAttemptAt,
    );
  }

  // -------------------------------------------------------------------
  // Server destinations
  // -------------------------------------------------------------------

  /// One `GET …/backup/destinations` of [vault], and the legacy status when
  /// the server is too old for it.
  Future<void> _fetch(HostedVaultRef vault) async {
    if (!mounted) return;
    final api = _ref.read(backupsHostedApiProvider(vault));
    if (api == null) return;
    _see(vault);
    final list = _lists.putIfAbsent(vault, _ServerList.new);
    final id = ++list.sent;
    DestinationsResult result;
    try {
      result = await api.destinations();
    } catch (e) {
      result = DestinationsError('internal', '$e');
    }
    if (!mounted || id <= list.staleUpTo) return;
    switch (result) {
      case DestinationsOk(:final destinations):
        _setListing(list, destinations);
        list.goneAt = null;
        _setReach(vault.serverId, true);
      case DestinationsServerTooOld():
        list
          ..kind = _ListKind.tooOld
          ..listing = null
          ..goneAt = null;
        _setReach(vault.serverId, true);
        await _readLegacy(vault, list, api);
        if (!mounted) return;
      case DestinationsVaultGone():
        list.goneAt ??= _clock.now();
        _setReach(vault.serverId, true);
      case DestinationsUnreachable():
        _setReach(vault.serverId, false);
      case _:
        // Unauthorized or an error: the last answer stands.
        break;
    }
    _publishAll();
    _schedulePoll(vault);
  }

  Future<void> _readLegacy(
    HostedVaultRef vault,
    _ServerList list,
    HostedBackupApi api,
  ) async {
    try {
      final result = await api.status();
      if (!mounted) return;
      if (result is HostedBackupOk) {
        list
          ..legacy = result.status
          ..readAt = _clock.now();
      }
    } on VaultUnreachableException {
      if (mounted) _setReach(vault.serverId, false);
    } catch (_) {
      // The last legacy status stands.
    }
  }

  void _setListing(_ServerList list, HostedDestinations destinations) {
    list
      ..listing = destinations
      // A server restarted without its `--backup-dir` still lists the saved
      // destinations, each location-missing (R16, D25): keep those rows.
      ..kind =
          destinations.locations.isEmpty && destinations.destinations.isEmpty
          ? _ListKind.notConfigured
          : _ListKind.listed
      ..legacy = null
      ..readAt = _clock.now();
  }

  /// Records whether [serverId] answered. A server that answers again gets
  /// a desktop check (R20).
  void _setReach(String serverId, bool answers) {
    final before = _reach[serverId];
    _reach[serverId] = answers;
    if (answers && before == false) {
      _probeMemo.remove(serverId);
      unawaited(_check());
    }
  }

  bool _answering(String serverId) =>
      _reach[serverId] ??
      _ref.read(hostedConnectionStatusProvider(serverId)) ==
          HostedConnectionStatus.connected;

  /// The card's "back up now" on the server side (R37, P7).
  Future<void> _serverBackUpNow(HostedVaultRef vault) async {
    if (_lists[vault]?.kind case null || _ListKind.unknown) {
      await _fetch(vault);
      if (!mounted) return;
    }
    final list = _lists[vault];
    final api = _ref.read(backupsHostedApiProvider(vault));
    if (list == null || api == null) return;
    switch (list.kind) {
      case _ListKind.tooOld:
        // P7: the legacy POST for the server side.
        try {
          final result = await api.start();
          if (mounted && result is HostedBackupOk) {
            list
              ..legacy = result.status
              ..readAt = _clock.now();
          }
        } on VaultUnreachableException {
          if (mounted) _setReach(vault.serverId, false);
        } catch (_) {
          // The next read shows the server's state.
        }
      case _ListKind.listed:
        final idle = [
          for (final d in list.listing?.destinations ?? const [])
            if (!d.inProgress) d.id,
        ];
        for (final id in idle) {
          await _runServer(vault, list, api, id);
          if (!mounted) return;
        }
      case _ListKind.notConfigured || _ListKind.unknown:
        break;
    }
    _schedulePoll(vault);
  }

  /// One `POST …/run` (R54). 409 `backup_in_progress` is not an error (R37).
  Future<void> _runServer(
    HostedVaultRef vault,
    _ServerList list,
    HostedBackupApi api,
    String id,
  ) async {
    RunDestinationResult result;
    try {
      result = await api.runDestination(id);
    } catch (e) {
      result = DestinationsError('internal', '$e');
    }
    if (!mounted) return;
    switch (result) {
      case DestinationRunStarted(:final destinations):
        list.staleUpTo = list.sent;
        _setListing(list, destinations);
        _setReach(vault.serverId, true);
      case DestinationsUnreachable():
        _setReach(vault.serverId, false);
      case DestinationsVaultGone():
        list.goneAt ??= _clock.now();
      case DestinationsServerTooOld():
        list.kind = _ListKind.tooOld;
      case _:
        // Already running, not found, location missing (the next read shows
        // its overlay), unauthorized or an error.
        break;
    }
  }

  /// The 2 s poll: one `GET` 2 s after the last answer while a sheet is open
  /// on [vault], its server answers and a run is in progress.
  void _schedulePoll(HostedVaultRef vault) {
    if (!mounted) return;
    final list = _lists[vault];
    final wanted =
        list != null &&
        list.running &&
        _sheets.contains(vault) &&
        _reach[vault.serverId] != false;
    if (!wanted) {
      _polls.remove(vault)?.cancel();
      return;
    }
    _polls[vault] ??= _clock.after(_pollEvery, () {
      _polls.remove(vault);
      unawaited(_fetch(vault));
    });
  }

  // -------------------------------------------------------------------
  // View
  // -------------------------------------------------------------------

  /// Starts publishing [vault]'s view, and for a hosted vault follows its
  /// server's connection status.
  void _see(VaultRef vault) {
    _known.add(vault);
    if (vault is HostedVaultRef) _watchServer(vault.serverId);
  }

  void _watchServer(String serverId) {
    if (!_watchedServers.add(serverId)) return;
    _ref.listen<HostedConnectionStatus?>(
      hostedConnectionStatusProvider(serverId),
      (previous, next) {
        if (!mounted ||
            next != HostedConnectionStatus.connected ||
            previous == HostedConnectionStatus.connected ||
            _probing.contains(serverId)) {
          return;
        }
        // The server answers again (R20): check, and read the picker's
        // vaults on it.
        _probeMemo.remove(serverId);
        unawaited(_check());
        for (final vault in _pickerVaults) {
          if (vault is HostedVaultRef && vault.serverId == serverId) {
            unawaited(_fetch(vault));
          }
        }
      },
    );
  }

  Future<bool> _saveDesktop(
    VaultRef vault,
    List<DesktopDestination> list,
  ) async {
    _see(vault);
    bool saved;
    try {
      saved = await _ref.read(saveDesktopDestinationsProvider)(vault, list);
    } catch (_) {
      saved = false;
    }
    _publishAll();
    return saved;
  }

  void _publishAll() {
    if (!mounted) return;
    final open = _ref.read(currentVaultProvider);
    if (open != null) _see(open);
    state = {for (final vault in _known) vault: _compute(vault)};
  }

  VaultBackupsView _compute(VaultRef vault) {
    final now = _clock.now();
    final offsetAt = _ref.read(utcOffsetAtProvider);
    final desktop = [
      for (final d in _desktopOf(vault)) _desktopRow(vault, d, now, offsetAt),
    ];
    ServerGroupView? server;
    String? disabled;
    if (vault is HostedVaultRef) {
      final name = _ref.read(hostedServerNameProvider(vault.serverId));
      server = _serverGroup(vault, name, now, offsetAt);
      if (_reach[vault.serverId] == false) disabled = '$name isn’t answering';
    }
    final rows = [...?server?.destinations, ...desktop];
    return VaultBackupsView(
      vault: vault,
      card: _card(rows),
      server: server,
      desktop: desktop,
      backUpNowDisabledReason: disabled,
      warningLine: backupWarningLine(rows),
    );
  }

  DestinationView _desktopRow(
    VaultRef vault,
    DesktopDestination d,
    DateTime now,
    UtcOffsetAt offsetAt,
  ) {
    final file = _fileStatus(vault, d);
    final memory = _memoryFailure(vault, d, file);
    final eval = evaluateSchedule(
      d.schedule,
      _withFailure(file, memory),
      now,
      offsetAt,
    );
    final running = _queue.isQueuedOrRunning(d.id);
    DestinationWaiting? waiting;
    DateTime? dueSince;
    switch (vault) {
      case LocalVaultRef(:final path) when _folderMissing[path] ?? false:
        waiting = DestinationWaiting.vaultFolderMissing;
      case HostedVaultRef(:final serverId)
          when !running && eval.due && _reach[serverId] == false:
        waiting = DestinationWaiting.serverUnreachable;
        dueSince = _earliest(
          eval.retryAt ?? eval.nextRunAt,
          _firstDue[(vault, d.id)],
        );
      case _:
        break;
    }
    return DestinationView(
      id: d.id,
      place: d.place,
      schedule: d.schedule,
      onlyWhenChanged: d.onlyWhenChanged,
      keep: d.keep,
      status: file,
      failure: memory ?? _recordedFailure(file),
      waiting: waiting,
      dueSince: dueSince,
      nextRunAt: running ? null : eval.nextRunAt,
      retryAt: eval.retryAt,
      overdue: eval.due && !running && waiting == null,
      inProgress: running,
    );
  }

  static DateTime? _earliest(DateTime? a, DateTime? b) {
    if (a == null) return b;
    if (b == null) return a;
    return b.isBefore(a) ? b : a;
  }

  ServerGroupView _serverGroup(
    HostedVaultRef vault,
    String serverName,
    DateTime now,
    UtcOffsetAt offsetAt,
  ) {
    final list = _lists[vault];
    final listing = list?.listing;
    final down = _reach[vault.serverId] == false;
    final asOf = down ? list?.readAt : null;
    final ServerGroupState state;
    if (down) {
      state = asOf != null
          ? ServerGroupState.offline
          : ServerGroupState.nothingKnownYet;
    } else {
      state = switch (list?.kind) {
        _ListKind.notConfigured => ServerGroupState.notConfigured,
        _ListKind.tooOld => ServerGroupState.tooOld,
        _ => ServerGroupState.listed,
      };
    }
    final showRows =
        listing != null &&
        list?.kind == _ListKind.listed &&
        (state == ServerGroupState.listed || state == ServerGroupState.offline);
    final zone = listing?.timeZone;
    final serverZone =
        zone != null && zone.utcOffsetMinutes != offsetAt(now).inMinutes
        ? zone
        : null;
    return ServerGroupView(
      serverName: serverName,
      state: state,
      destinations: [
        if (showRows)
          for (final d in listing.destinations)
            _serverRow(serverName, listing, d, asOf, serverZone),
      ],
      locations: listing?.locations ?? const <HostedBackupLocation>[],
      defaultKeep: listing?.defaultKeep ?? backupKeepDefault,
      revision: listing?.revision ?? 0,
      timeZone: zone,
      asOf: state == ServerGroupState.offline ? asOf : null,
      legacyStatus: list?.legacy,
      conflict: list?.conflict ?? false,
    );
  }

  static DestinationView _serverRow(
    String serverName,
    HostedDestinations listing,
    HostedServerDestination d,
    DateTime? asOf,
    HostedTimeZone? serverZone,
  ) {
    final location = listing.locations
        .where((l) => l.id == d.locationId)
        .firstOrNull;
    return DestinationView(
      id: d.id,
      place: ServerPlace(
        serverName: serverName,
        locationId: d.locationId,
        locationPath: location?.path ?? _parentOf(d.path),
      ),
      schedule: d.schedule,
      onlyWhenChanged: d.onlyWhenChanged,
      keep: d.keep,
      serverTimeZone: serverZone,
      status: d.status,
      failure: _recordedFailure(d.status),
      nextRunAt: d.inProgress ? null : d.nextRunAt,
      retryAt: d.retryAt,
      inProgress: d.inProgress,
      asOf: asOf,
    );
  }

  /// [path] without its last component (`/backups/work` → `/backups`).
  static String _parentOf(String path) {
    final cut = path.lastIndexOf('/');
    return cut <= 0 ? '/' : path.substring(0, cut);
  }

  /// The card (R36) over every row of the vault.
  static BackupCardView _card(List<DestinationView> rows) {
    if (rows.isEmpty) return const BackupCardView();
    final failed = [
      for (final r in rows)
        if (r.failure != null && r.waiting == null) r,
    ];
    DestinationView? newest;
    for (final r in rows) {
      final at = r.status?.lastSuccessAt;
      final best = newest?.status?.lastSuccessAt;
      if (at != null && (best == null || at.isAfter(best))) newest = r;
    }
    final backedUp = rows
        .where((r) => r.failure == null && r.status?.lastSuccessAt != null)
        .length;
    final running = rows.where((r) => r.inProgress).toList();
    DateTime? startedAt;
    for (final r in running) {
      startedAt = _earliest(startedAt, r.startedAt);
    }
    final BackupCardState state;
    if (running.isNotEmpty) {
      state = BackupCardState.backingUp;
    } else if (failed.isNotEmpty) {
      state = BackupCardState.failed;
    } else if (newest != null) {
      state = BackupCardState.success;
    } else {
      state = BackupCardState.neverBackedUp;
    }
    return BackupCardView(
      state: state,
      newestSuccessAt: newest?.status?.lastSuccessAt,
      newestSuccessPlace: newest?.place,
      newestBytes: newest?.status?.lastBytes,
      backedUp: backedUp,
      total: rows.length,
      failed: failed,
      startedAt: startedAt,
    );
  }
}

/// The page the open Backups sheet shows. It starts on the list, and resets
/// when no sheet watches it.
final backupSheetRouteProvider = StateProvider.autoDispose<BackupSheetRoute>(
  (ref) => const BackupSheetList(),
);
