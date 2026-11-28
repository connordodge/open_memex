// WI #321 (A0, D19): the fakes of the backup seams. A0 only: A1-A6 use them
// and never edit this file (a missing capability goes to the lead-315-c
// ruling). Every fake reproduces the real failure modes: exit 2 ("too old")
// and a spawn failure ("binary not found") are distinct results, an
// unreachable vault server is thrown (never returned) as the real
// `VaultUnreachableException`, and a file-system refusal is a real
// `FileSystemException`.
//
// WI #206 (A0, Spec #197, D13): the destinations seam's fakes join them:
// `FakeBackupRunner.backupRemote`, `FakeBackupStateReader.readFile`, the
// destinations routes of `FakeHostedBackupApi` (which, like A3's client,
// answer an unreachable server with `DestinationsUnreachable` rather than
// throwing), `FakeBackupsController` and `FakeDesktopBackupQueue`. A0 only:
// the #196 fillers use them and never edit this file.
import 'dart:async';
import 'dart:io';

import 'package:open_memex_app/src/cli/backup_cli.dart';
import 'package:open_memex_app/src/state/backup_controller.dart';
import 'package:open_memex_app/src/state/backup_destinations.dart';
import 'package:open_memex_app/src/state/backup_models.dart';
import 'package:open_memex_app/src/state/backup_schedule.dart';
import 'package:open_memex_app/src/state/backup_state_reader.dart';
import 'package:open_memex_app/src/state/desktop_backup_queue.dart';
import 'package:open_memex_app/src/state/vault_ref.dart';
import 'package:open_memex_app/src/vault_access/errors.dart';
import 'package:open_memex_app/src/vault_access/hosted/backup.dart';
import 'package:path/path.dart' as p;

// ---------------------------------------------------------------------------
// FakeBackupRunner
// ---------------------------------------------------------------------------

/// One recorded runner call, in call order.
sealed class FakeRunnerCall {
  const FakeRunnerCall();
}

/// A recorded `backup` call and its arguments.
class FakeBackupCall extends FakeRunnerCall {
  const FakeBackupCall({
    required this.vaultPath,
    required this.destination,
    required this.keep,
    required this.ifChanged,
  });

  final String vaultPath;
  final String destination;
  final int keep;
  final bool ifChanged;

  @override
  String toString() =>
      'FakeBackupCall($vaultPath, $destination, keep: $keep, '
      'ifChanged: $ifChanged)';
}

/// A recorded `backupRemote` call and its arguments (WI #206).
class FakeBackupRemoteCall extends FakeRunnerCall {
  const FakeBackupRemoteCall({
    required this.serverUrl,
    required this.vaultName,
    required this.accessToken,
    required this.destination,
    required this.keep,
    required this.ifChanged,
    required this.stateFile,
  });

  final String serverUrl;
  final String vaultName;
  final String accessToken;
  final String destination;
  final int keep;
  final bool ifChanged;
  final String stateFile;

  // Never prints the token.
  @override
  String toString() =>
      'FakeBackupRemoteCall($serverUrl, $vaultName, $destination, '
      'keep: $keep, ifChanged: $ifChanged, stateFile: $stateFile)';
}

/// A recorded `restore` call and its arguments.
class FakeRestoreCall extends FakeRunnerCall {
  const FakeRestoreCall({required this.from, required this.to});

  final String from;
  final String to;

  @override
  String toString() => 'FakeRestoreCall($from, $to)';
}

/// A [BackupRunner] that records every call with its arguments, in order,
/// and answers from scripted results. A test holds a run open with
/// [holdRuns] to test "in flight".
class FakeBackupRunner implements BackupRunner {
  /// Every `backup` and `restore` call, in call order.
  final List<FakeRunnerCall> calls = [];

  /// The `backup` calls only, in order.
  List<FakeBackupCall> get backupCalls =>
      calls.whereType<FakeBackupCall>().toList();

  /// The `restore` calls only, in order.
  List<FakeRestoreCall> get restoreCalls =>
      calls.whereType<FakeRestoreCall>().toList();

  /// The `backupRemote` calls only, in order.
  List<FakeBackupRemoteCall> get remoteCalls =>
      calls.whereType<FakeBackupRemoteCall>().toList();

  /// Answers each `backup` and `backupRemote` call from the front of this
  /// queue; once it is empty, [defaultBackupResult]. A [MemexCliTimeout] (or
  /// any other error object) in the queue is thrown instead, as the real
  /// runner lets the 45-minute timeout through.
  final List<Object> backupScript = [];

  /// Answers each `restore` call from the front of this queue; once it is
  /// empty, [RestoreOk] at the call's `to`.
  final List<RestoreRunResult> restoreScript = [];

  /// What a `backup` call answers when [backupScript] is empty.
  BackupRunResult defaultBackupResult = const BackupCreated(
    file:
        '/fake-backups/Notes-20261109T090000Z-01HV0000000000000000000000'
        '.memex.zip',
    bytes: 1024,
    fingerprint: 'f1',
  );

  /// Runs after a call is recorded and before it answers (a test updates the
  /// fake state file here, the way a real run does).
  FutureOr<void> Function(FakeRunnerCall call)? onCall;

  Completer<void>? _hold;
  int _inFlight = 0;

  /// Calls started and not yet answered.
  int get inFlight => _inFlight;

  /// From now on every call waits, after it is recorded, until the returned
  /// completer completes. Call it again to hold later calls on a new one.
  Completer<void> holdRuns() => _hold = Completer<void>();

  /// Script one `backup` / `backupRemote` result.
  void scriptBackup(BackupRunResult result) => backupScript.add(result);

  /// Script one `backup` / `backupRemote` call to throw [error] (e.g. a
  /// `MemexCliTimeout`).
  void scriptBackupError(Object error) => backupScript.add(error);

  BackupRunResult _nextBackup() {
    if (backupScript.isEmpty) return defaultBackupResult;
    final next = backupScript.removeAt(0);
    if (next is BackupRunResult) return next;
    throw next;
  }

  /// Script one `restore` result.
  void scriptRestore(RestoreRunResult result) => restoreScript.add(result);

  Future<void> _enter(FakeRunnerCall call) async {
    calls.add(call);
    _inFlight++;
    try {
      await onCall?.call(call);
      final hold = _hold;
      if (hold != null) await hold.future;
    } finally {
      _inFlight--;
    }
  }

  @override
  Future<BackupRunResult> backup({
    required String vaultPath,
    required String destination,
    required int keep,
    required bool ifChanged,
  }) async {
    await _enter(
      FakeBackupCall(
        vaultPath: vaultPath,
        destination: destination,
        keep: keep,
        ifChanged: ifChanged,
      ),
    );
    return _nextBackup();
  }

  @override
  Future<BackupRunResult> backupRemote({
    required String serverUrl,
    required String vaultName,
    required String accessToken,
    required String destination,
    required int keep,
    required bool ifChanged,
    required String stateFile,
  }) async {
    await _enter(
      FakeBackupRemoteCall(
        serverUrl: serverUrl,
        vaultName: vaultName,
        accessToken: accessToken,
        destination: destination,
        keep: keep,
        ifChanged: ifChanged,
        stateFile: stateFile,
      ),
    );
    return _nextBackup();
  }

  @override
  Future<RestoreRunResult> restore({
    required String from,
    required String to,
  }) async {
    await _enter(FakeRestoreCall(from: from, to: to));
    return restoreScript.isEmpty
        ? RestoreOk(
            vaultId: '01HV0000000000000000000000',
            path: to,
            createdAt: DateTime.utc(2026, 11, 9, 9),
          )
        : restoreScript.removeAt(0);
  }
}

// ---------------------------------------------------------------------------
// FakeBackupStateReader
// ---------------------------------------------------------------------------

/// One recorded `read`.
class FakeStateRead {
  const FakeStateRead(this.vaultPath, this.destination);

  final String vaultPath;
  final String destination;

  @override
  String toString() => 'FakeStateRead($vaultPath, $destination)';
}

/// A [BackupStateReader] over an in-memory map. Like the real reader it
/// finds an entry by the exact destination string and answers null for a
/// vault or destination it has nothing for. It never throws.
class FakeBackupStateReader implements BackupStateReader {
  final Map<(String, String), BackupStatus> _entries = {};

  /// Every `read` call, in order.
  final List<FakeStateRead> reads = [];

  /// Sets what `<vaultPath>/backup-state.json` holds for [destination].
  void setEntry(String vaultPath, String destination, BackupStatus status) {
    _entries[(vaultPath, destination)] = status;
  }

  /// Removes the entry (a missing file or entry reads as null).
  void clearEntry(String vaultPath, String destination) {
    _entries.remove((vaultPath, destination));
  }

  @override
  Future<BackupStatus?> read({
    required String vaultPath,
    required String destination,
  }) async {
    reads.add(FakeStateRead(vaultPath, destination));
    return _entries[(vaultPath, destination)];
  }

  final Map<(String, String), BackupStatus> _fileEntries = {};

  /// Every `readFile` call, in order (WI #206).
  final List<FakeStateFileRead> fileReads = [];

  /// Sets what the state file at [stateFile] holds for [destination].
  void setFileEntry(String stateFile, String destination, BackupStatus status) {
    _fileEntries[(stateFile, destination)] = status;
  }

  /// Removes it (a missing file or entry reads as null).
  void clearFileEntry(String stateFile, String destination) {
    _fileEntries.remove((stateFile, destination));
  }

  @override
  Future<BackupStatus?> readFile({
    required String stateFile,
    required String destination,
  }) async {
    fileReads.add(FakeStateFileRead(stateFile, destination));
    return _fileEntries[(stateFile, destination)];
  }
}

/// One recorded `readFile`.
class FakeStateFileRead {
  const FakeStateFileRead(this.stateFile, this.destination);

  final String stateFile;
  final String destination;

  @override
  String toString() => 'FakeStateFileRead($stateFile, $destination)';
}

// ---------------------------------------------------------------------------
// FakeHostedBackupApi
// ---------------------------------------------------------------------------

/// A [HostedBackupApi] with scripted answers. An unreachable server is
/// thrown as the real [VaultUnreachableException], never returned.
class FakeHostedBackupApi implements HostedBackupApi {
  /// Every call, in order: `status` or `start`.
  final List<String> calls = [];

  int get statusCalls => calls.where((c) => c == 'status').length;
  int get startCalls => calls.where((c) => c == 'start').length;

  /// What `status` answers when [statusScript] is empty: a server with
  /// backups on, nothing backed up yet.
  HostedBackupResult defaultStatus = const HostedBackupOk(
    BackupStatus(enabled: true, keep: 30),
  );

  /// What `start` answers when [startScript] is empty: 202 with the server
  /// backing up.
  HostedBackupResult defaultStart = const HostedBackupOk(
    BackupStatus(enabled: true, keep: 30, inProgress: true),
  );

  /// Each entry is a [HostedBackupResult] to return or an [Exception] to
  /// throw, consumed in order.
  final List<Object> statusScript = [];
  final List<Object> startScript = [];

  /// When set, every call throws it (the server cannot be reached).
  VaultUnreachableException? unreachable;

  Completer<void>? _holdStart;

  /// From now on `start` waits for the returned completer.
  Completer<void> holdStart() => _holdStart = Completer<void>();

  /// Script one `status` answer: a [HostedBackupResult] or an exception.
  void scriptStatus(Object resultOrError) => statusScript.add(resultOrError);

  /// Script one `start` answer.
  void scriptStart(Object resultOrError) => startScript.add(resultOrError);

  /// Every later call throws a [VaultUnreachableException] for [serverName].
  void goUnreachable({
    String serverName = 'nas',
    bool mayHaveCommitted = false,
  }) {
    unreachable = VaultUnreachableException(
      serverName: serverName,
      mayHaveCommitted: mayHaveCommitted,
    );
  }

  /// The server answers again.
  void comeBack() => unreachable = null;

  HostedBackupResult _answer(List<Object> script, HostedBackupResult fallback) {
    final next = script.isEmpty ? fallback : script.removeAt(0);
    if (next is HostedBackupResult) return next;
    throw next;
  }

  @override
  Future<HostedBackupResult> status() async {
    calls.add('status');
    final down = unreachable;
    if (down != null) throw down;
    return _answer(statusScript, defaultStatus);
  }

  @override
  Future<HostedBackupResult> start() async {
    calls.add('start');
    final down = unreachable;
    if (down != null) throw down;
    final hold = _holdStart;
    if (hold != null) await hold.future;
    return _answer(startScript, defaultStart);
  }

  // -- WI #206: the destinations routes (R51-R54) ---------------------------
  //
  // `calls` also records `destinations`, `saveDestinations` and
  // `runDestination`. While [unreachable] is set they answer
  // `DestinationsUnreachable` (A3's client returns it, it never throws).

  /// The vault's folder name on the server: a new server destination's path
  /// is `<location path>/<vaultFolder>` (R2).
  String vaultFolder = 'work';

  /// What the server holds: `destinations()` answers it, a save replaces it
  /// (revision + 1, `saved` true) and a run marks its destination in
  /// progress. Starts as [fakeServerDestinations] (never saved).
  HostedDestinations server = fakeServerDestinations();

  /// Each entry is a result to return instead of the stateful answer, or an
  /// error to throw, consumed in order.
  final List<Object> destinationsScript = [];
  final List<Object> saveScript = [];
  final List<Object> runScript = [];

  /// Every `saveDestinations` call's arguments, in order.
  final List<FakeDestinationsSave> saves = [];

  /// Every `runDestination` call's id, in order.
  final List<String> runs = [];

  int get destinationsCalls => calls.where((c) => c == 'destinations').length;

  int _minted = 0;
  Completer<void>? _holdRun;

  /// From now on `runDestination` waits for the returned completer.
  Completer<void> holdRun() => _holdRun = Completer<void>();

  /// The run of [id] ended with [status]: it is no longer in progress.
  void finishRun(String id, BackupStatus status) {
    server = _withDestinations([
      for (final d in server.destinations)
        d.id == id ? _copy(d, inProgress: false, status: status) : d,
    ]);
  }

  T _scripted<T>(List<Object> script) {
    final next = script.removeAt(0);
    if (next is T) return next as T;
    throw next;
  }

  @override
  Future<DestinationsResult> destinations() async {
    calls.add('destinations');
    if (unreachable != null) return const DestinationsUnreachable();
    if (destinationsScript.isNotEmpty) {
      return _scripted<DestinationsResult>(destinationsScript);
    }
    return DestinationsOk(server);
  }

  @override
  Future<SaveDestinationsResult> saveDestinations(
    int revision,
    List<HostedDestinationEntry> entries,
  ) async {
    calls.add('saveDestinations');
    saves.add(FakeDestinationsSave(revision, List.unmodifiable(entries)));
    if (unreachable != null) return const DestinationsUnreachable();
    if (saveScript.isNotEmpty) {
      return _scripted<SaveDestinationsResult>(saveScript);
    }
    // The server's order of checks (R53): the revision, then the list.
    if (revision != server.revision) return const DestinationsConflict();
    if (entries.isNotEmpty && server.locations.isEmpty) {
      return const DestinationsInvalid(
        'backups_not_configured',
        'this server has no --backup-dir',
      );
    }
    if (entries.length > maxDestinationsPerKind) {
      return const DestinationsInvalid(
        'invalid_argument',
        'more than 8 destinations',
      );
    }
    final kept = {for (final d in server.destinations) d.id: d};
    final seen = <String>{};
    final next = <HostedServerDestination>[];
    for (final e in entries) {
      final location = server.locations
          .where((l) => l.id == e.locationId)
          .firstOrNull;
      if (location == null) {
        return DestinationsInvalid(
          'invalid_argument',
          'unknown location ${e.locationId}',
        );
      }
      if (!seen.add(e.locationId)) {
        return DestinationsInvalid(
          'invalid_argument',
          'location ${e.locationId} is listed twice',
        );
      }
      final id = e.id;
      if (id != null && id != 'default' && !kept.containsKey(id)) {
        return DestinationsInvalid('invalid_argument', 'unknown id $id');
      }
      final old = id == null ? null : kept[id];
      next.add(
        HostedServerDestination(
          id: id ?? 'dest-${++_minted}',
          locationId: location.id,
          path: p.posix.join(location.path, vaultFolder),
          schedule: e.schedule,
          onlyWhenChanged: e.onlyWhenChanged,
          keep: e.keep,
          inProgress: old?.inProgress ?? false,
          status: old?.status ?? const BackupStatus(),
        ),
      );
    }
    server = HostedDestinations(
      locations: server.locations,
      defaultKeep: server.defaultKeep,
      timeZone: server.timeZone,
      saved: true,
      revision: server.revision + 1,
      destinations: next,
    );
    return DestinationsSaved(server);
  }

  @override
  Future<RunDestinationResult> runDestination(String id) async {
    calls.add('runDestination');
    runs.add(id);
    if (unreachable != null) return const DestinationsUnreachable();
    final hold = _holdRun;
    if (hold != null) await hold.future;
    if (runScript.isNotEmpty) return _scripted<RunDestinationResult>(runScript);
    final target = server.destinations.where((d) => d.id == id).firstOrNull;
    if (target == null) return const DestinationRunNotFound();
    if (target.inProgress) return const DestinationRunAlreadyRunning();
    server = _withDestinations([
      for (final d in server.destinations)
        d.id == id ? _copy(d, inProgress: true) : d,
    ]);
    return DestinationRunStarted(server);
  }

  HostedDestinations _withDestinations(List<HostedServerDestination> list) =>
      HostedDestinations(
        locations: server.locations,
        defaultKeep: server.defaultKeep,
        timeZone: server.timeZone,
        saved: server.saved,
        revision: server.revision,
        destinations: list,
      );

  static HostedServerDestination _copy(
    HostedServerDestination d, {
    bool? inProgress,
    BackupStatus? status,
  }) => HostedServerDestination(
    id: d.id,
    locationId: d.locationId,
    path: d.path,
    schedule: d.schedule,
    onlyWhenChanged: d.onlyWhenChanged,
    keep: d.keep,
    inProgress: inProgress ?? d.inProgress,
    status: status ?? d.status,
    nextRunAt: d.nextRunAt,
    retryAt: d.retryAt,
  );
}

/// One recorded `saveDestinations` call.
class FakeDestinationsSave {
  const FakeDestinationsSave(this.revision, this.entries);

  final int revision;
  final List<HostedDestinationEntry> entries;

  @override
  String toString() => 'FakeDestinationsSave($revision, ${entries.length})';
}

/// The location id of [fakeServerDestinations]' one location, `/backups`.
const fakeLocationId = 'loc_b7e41f09c2d8a613';

/// A server with one backup location (`/backups`) whose vault `work` was never
/// saved, so it has R14's default destination: id `default`, every 24 hours
/// when changed, keep 30, nothing backed up yet.
HostedDestinations fakeServerDestinations({
  List<HostedBackupLocation> locations = const [
    HostedBackupLocation(id: fakeLocationId, path: '/backups'),
  ],
  String vaultFolder = 'work',
}) => HostedDestinations(
  locations: locations,
  defaultKeep: backupKeepDefault,
  timeZone: const HostedTimeZone(name: 'UTC', utcOffsetMinutes: 0),
  saved: false,
  revision: 0,
  destinations: [
    if (locations.isNotEmpty)
      HostedServerDestination(
        id: 'default',
        locationId: locations.first.id,
        path: p.posix.join(locations.first.path, vaultFolder),
        schedule: const BackupScheduleEveryHours(24),
        onlyWhenChanged: true,
        keep: backupKeepDefault,
      ),
  ],
);

// ---------------------------------------------------------------------------
// FakeCloudFolderProbe
// ---------------------------------------------------------------------------

/// The default fake home. Never the real home folder.
const fakeHome = '/Users/tester';

enum _Kind { dir, file, link }

class _Entry {
  _Entry(this.kind, [this.target]);

  final _Kind kind;
  final String? target;
}

/// A [CloudFolderProbe] over an in-memory tree under a fake home: nothing
/// reaches the real file system, so no test sees the real `~/Library`.
/// Entries list in insertion order (a real folder's order is unspecified, so
/// a caller must sort). Failures are real [FileSystemException]s.
class FakeCloudFolderProbe implements CloudFolderProbe {
  FakeCloudFolderProbe({String home = fakeHome}) : _home = home {
    addDirectory(home);
  }

  final String _home;
  final Map<String, _Entry> _tree = {'/': _Entry(_Kind.dir)};
  final Set<String> _denied = {};

  /// Every call, in order, as `<method> <path>` (`home` has no path).
  final List<String> calls = [];

  /// The resolved path of each successful `createDirectory` call, in order.
  final List<String> createdDirectories = [];

  /// `<home>/Library/Mobile Documents/com~apple~CloudDocs`.
  String get icloudFolder =>
      p.posix.join(_home, 'Library', 'Mobile Documents', 'com~apple~CloudDocs');

  /// `<home>/Library/CloudStorage/GoogleDrive-<account>/My Drive`.
  String googleDriveFolder(String account) => p.posix.join(
    _home,
    'Library',
    'CloudStorage',
    'GoogleDrive-$account',
    'My Drive',
  );

  /// `<home>/Library/CloudStorage/OneDrive-<name>`.
  String oneDriveFolder(String name) =>
      p.posix.join(_home, 'Library', 'CloudStorage', 'OneDrive-$name');

  /// Installs iCloud Drive.
  void seedIcloud() => addDirectory(icloudFolder);

  /// Installs a Google Drive account.
  void seedGoogleDrive(String account) =>
      addDirectory(googleDriveFolder(account));

  /// Installs a OneDrive account.
  void seedOneDrive(String name) => addDirectory(oneDriveFolder(name));

  /// Adds the folder [path] and every missing parent.
  void addDirectory(String path) {
    var current = '/';
    for (final part in p.posix.split(p.posix.normalize(path)).skip(1)) {
      current = p.posix.join(current, part);
      _tree.putIfAbsent(current, () => _Entry(_Kind.dir));
    }
  }

  /// Adds a file (and its parent folders).
  void addFile(String path) {
    addDirectory(p.posix.dirname(path));
    _tree[p.posix.normalize(path)] = _Entry(_Kind.file);
  }

  /// Adds a symbolic link at [link] pointing at the absolute path [target].
  void addSymlink(String link, String target) {
    addDirectory(p.posix.dirname(link));
    _tree[p.posix.normalize(link)] = _Entry(_Kind.link, target);
  }

  /// `createDirectory` of [path] or anything below it fails with a
  /// permission error (the macOS Files and Folders refusal).
  void denyCreate(String path) => _denied.add(p.posix.normalize(path));

  FileSystemException _error(
    String message,
    String path,
    String os,
    int code,
  ) => FileSystemException(message, path, OSError(os, code));

  /// [path] with symlinks resolved, or null when a component is missing.
  String? _resolve(String path) {
    var pending = p.posix.split(p.posix.normalize(path)).skip(1).toList();
    var current = '/';
    var hops = 0;
    while (pending.isNotEmpty) {
      final part = pending.removeAt(0);
      final next = p.posix.join(current, part);
      final entry = _tree[next];
      if (entry == null) return null;
      if (entry.kind == _Kind.link) {
        if (++hops > 32) return null;
        pending = [
          ...p.posix.split(p.posix.normalize(entry.target!)).skip(1),
          ...pending,
        ];
        current = '/';
        continue;
      }
      current = next;
    }
    return current;
  }

  @override
  Future<String> home() async {
    calls.add('home');
    return _home;
  }

  @override
  Future<bool> isDirectory(String path) async {
    calls.add('isDirectory $path');
    final resolved = _resolve(path);
    return resolved != null && _tree[resolved]!.kind == _Kind.dir;
  }

  @override
  Future<List<String>> listNames(String directory) async {
    calls.add('listNames $directory');
    final resolved = _resolve(directory);
    if (resolved == null) {
      throw _error(
        'Directory listing failed',
        directory,
        'No such file or directory',
        2,
      );
    }
    if (_tree[resolved]!.kind != _Kind.dir) {
      throw _error(
        'Directory listing failed',
        directory,
        'Not a directory',
        20,
      );
    }
    return [
      for (final e in _tree.entries)
        if (e.key != resolved && p.posix.dirname(e.key) == resolved)
          p.posix.basename(e.key),
    ];
  }

  @override
  Future<void> createDirectory(String path) async {
    calls.add('createDirectory $path');
    final normal = p.posix.normalize(path);
    for (final denied in _denied) {
      if (normal == denied || p.posix.isWithin(denied, normal)) {
        throw _error('Creation failed', path, 'Operation not permitted', 1);
      }
    }
    var current = '/';
    for (final part in p.posix.split(normal).skip(1)) {
      final next = p.posix.join(current, part);
      final entry = _tree[next];
      if (entry == null) {
        _tree[next] = _Entry(_Kind.dir);
        current = next;
        continue;
      }
      final resolved = entry.kind == _Kind.link ? _resolve(next) : next;
      if (resolved == null || _tree[resolved]!.kind != _Kind.dir) {
        throw _error('Creation failed', path, 'Not a directory', 20);
      }
      current = resolved;
    }
    createdDirectories.add(current);
  }

  @override
  Future<String> resolveSymbolicLinks(String path) async {
    calls.add('resolveSymbolicLinks $path');
    final resolved = _resolve(path);
    if (resolved == null) {
      throw _error(
        'Cannot resolve symbolic links',
        path,
        'No such file or directory',
        2,
      );
    }
    return resolved;
  }
}

// ---------------------------------------------------------------------------
// FakeBackupController
// ---------------------------------------------------------------------------

/// A [BackupController] a test drives by hand: it records each call, and a
/// test sets any vault's view state with [setViewState].
class FakeBackupController extends BackupController {
  FakeBackupController([super.initial = const {}]);

  /// Each `backUpNow` call's vault, in order.
  final List<VaultRef> backUpNowCalls = [];

  /// Each `openSheet` call's vault, in order.
  final List<VaultRef> openSheetCalls = [];

  /// Each `closeSheet` call's vault, in order.
  final List<VaultRef> closeSheetCalls = [];

  Completer<void>? _holdBackUpNow;

  /// From now on `backUpNow` waits for the returned completer.
  Completer<void> holdBackUpNow() => _holdBackUpNow = Completer<void>();

  /// Shows [view] for [vault]; widgets watching the provider rebuild.
  void setViewState(VaultRef vault, BackupViewState view) {
    state = {...state, vault: view};
  }

  @override
  BackupViewState viewStateOf(VaultRef vault) =>
      state[vault] ??
      BackupViewState(
        mode: BackupSheetMode.off,
        hosted: vault is HostedVaultRef,
      );

  @override
  Future<void> backUpNow(VaultRef vault) async {
    backUpNowCalls.add(vault);
    final hold = _holdBackUpNow;
    if (hold != null) await hold.future;
  }

  @override
  void openSheet(VaultRef vault) => openSheetCalls.add(vault);

  @override
  void closeSheet(VaultRef vault) => closeSheetCalls.add(vault);
}

// ---------------------------------------------------------------------------
// FakeBackupsController (WI #206)
// ---------------------------------------------------------------------------

/// One recorded [FakeBackupsController] call: its method name and arguments.
class FakeBackupsCall {
  const FakeBackupsCall(this.method, this.vault, [this.argument]);

  /// The method's name, e.g. `backUpNow`, `backUpDestinationNow`.
  final String method;
  final VaultRef? vault;

  /// The destination id, the destination, the entries or the vault list.
  final Object? argument;

  @override
  String toString() => 'FakeBackupsCall($method, $vault, $argument)';
}

/// A [BackupsController] a widget test drives by hand: it records every call
/// in order, and [setView] shows any vault's view. Its actions change no view
/// by themselves; [saveResult], [addResult] and [updateResult] script what
/// the saves answer.
class FakeBackupsController extends BackupsController {
  FakeBackupsController([super.initial = const {}]);

  /// Every call, in order.
  final List<FakeBackupsCall> calls = [];

  /// The calls of [method] only.
  List<FakeBackupsCall> callsTo(String method) =>
      calls.where((c) => c.method == method).toList();

  /// What `saveServerDestinations` answers.
  SaveDestinationsResult saveResult = const DestinationsSaved(
    HostedDestinations(),
  );

  /// What `addDesktopDestination` and `updateDesktopDestination` answer.
  bool addResult = true;
  bool updateResult = true;

  Completer<void>? _hold;

  /// From now on `backUpNow` and `backUpDestinationNow` wait for the returned
  /// completer (after recording the call).
  Completer<void> holdBackUpNow() => _hold = Completer<void>();

  /// Shows [view] for its vault; widgets watching the provider rebuild.
  void setView(VaultBackupsView view) {
    state = {...state, view.vault: view};
  }

  Future<void> _held() async {
    final hold = _hold;
    if (hold != null) await hold.future;
  }

  @override
  VaultBackupsView viewOf(VaultRef vault) =>
      state[vault] ?? VaultBackupsView(vault: vault);

  @override
  Future<void> backUpNow(VaultRef vault) async {
    calls.add(FakeBackupsCall('backUpNow', vault));
    await _held();
  }

  @override
  Future<void> backUpDestinationNow(
    VaultRef vault,
    String destinationId,
  ) async {
    calls.add(FakeBackupsCall('backUpDestinationNow', vault, destinationId));
    await _held();
  }

  @override
  Future<SaveDestinationsResult> saveServerDestinations(
    HostedVaultRef vault, {
    required int revision,
    required List<HostedDestinationEntry> entries,
  }) async {
    calls.add(
      FakeBackupsCall('saveServerDestinations', vault, (revision, entries)),
    );
    return saveResult;
  }

  @override
  Future<bool> addDesktopDestination(
    VaultRef vault,
    DesktopDestination destination,
  ) async {
    calls.add(FakeBackupsCall('addDesktopDestination', vault, destination));
    return addResult;
  }

  @override
  Future<bool> updateDesktopDestination(
    VaultRef vault,
    DesktopDestination destination,
  ) async {
    calls.add(FakeBackupsCall('updateDesktopDestination', vault, destination));
    return updateResult;
  }

  @override
  Future<void> removeDesktopDestination(
    VaultRef vault,
    String destinationId,
  ) async {
    calls.add(
      FakeBackupsCall('removeDesktopDestination', vault, destinationId),
    );
  }

  @override
  void openSheet(VaultRef vault) =>
      calls.add(FakeBackupsCall('openSheet', vault));

  @override
  void closeSheet(VaultRef vault) =>
      calls.add(FakeBackupsCall('closeSheet', vault));

  @override
  void pickerOpened(List<VaultRef> vaults) =>
      calls.add(FakeBackupsCall('pickerOpened', null, List.of(vaults)));
}

// ---------------------------------------------------------------------------
// FakeDesktopBackupQueue (WI #206)
// ---------------------------------------------------------------------------

/// A [DesktopBackupQueue] that runs nothing: it records each accepted job in
/// order, refuses (false) a destination already queued or running as the
/// real queue does, and a test ends runs with [finish]. In-memory failures
/// are set with [setFailure].
class FakeDesktopBackupQueue implements DesktopBackupQueue {
  /// Every accepted job, in order.
  final List<DesktopBackupJob> enqueued = [];

  /// Every `enqueue` call, accepted or not.
  int enqueueCalls = 0;

  final Set<String> _pending = {};
  final Map<String, DestinationFailure> _failures = {};
  final StreamController<DesktopRunEnd> _ends =
      StreamController<DesktopRunEnd>.broadcast(sync: true);

  /// The destination ids queued or running, in no order.
  Set<String> get pending => Set.unmodifiable(_pending);

  @override
  bool enqueue(DesktopBackupJob job) {
    enqueueCalls++;
    if (!_pending.add(job.destination.id)) return false;
    enqueued.add(job);
    return true;
  }

  @override
  bool isQueuedOrRunning(String destinationId) =>
      _pending.contains(destinationId);

  @override
  DestinationFailure? failureOf(String destinationId) =>
      _failures[destinationId];

  /// Keeps [failure] in memory for [destinationId] (null clears it).
  void setFailure(String destinationId, DestinationFailure? failure) {
    if (failure == null) {
      _failures.remove(destinationId);
    } else {
      _failures[destinationId] = failure;
    }
  }

  /// Ends the latest accepted run of [destinationId] at [at], with
  /// [failure] kept in memory (null: none). Emits a [DesktopRunEnd].
  void finish(
    String destinationId,
    DateTime at, {
    DestinationFailure? failure,
  }) {
    final job = enqueued.lastWhere(
      (j) => j.destination.id == destinationId,
      orElse: () => throw StateError('$destinationId was never enqueued'),
    );
    _pending.remove(destinationId);
    setFailure(destinationId, failure);
    _ends.add(DesktopRunEnd(job: job, at: at));
  }

  @override
  Stream<DesktopRunEnd> get runEnds => _ends.stream;
}
