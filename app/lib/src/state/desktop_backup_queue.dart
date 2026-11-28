// WI #206 (A0, Spec #197 R21, R23, R26; ruling D13, D15): the desktop backup
// queue's interface and provider. A4a (#211) fills the live queue in this
// file; A4b (#212) enqueues through the interface only.
import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../cli/backup_cli.dart';
import '../memex_cli.dart';
import 'app_support_dir.dart';
import 'backup_controller.dart';
import 'backup_models.dart';
import 'backup_state_reader.dart';
import 'clock.dart';
import 'settings.dart';
import 'token_store.dart';
import 'vault_ref.dart';

/// One desktop backup to run: [destination] of [vault]. [manual] is "back up
/// now" (always writes a file, R29); otherwise an automatic run.
class DesktopBackupJob {
  const DesktopBackupJob({
    required this.vault,
    required this.destination,
    required this.manual,
  });

  final VaultRef vault;
  final DesktopDestination destination;
  final bool manual;
}

/// A queued run ended (whatever its outcome) at [at]. The controller re-reads
/// the destination's state file and [DesktopBackupQueue.failureOf].
class DesktopRunEnd {
  const DesktopRunEnd({required this.job, required this.at});

  final DesktopBackupJob job;
  final DateTime at;
}

/// The app's one desktop backup queue (R21, D15): first in first out, one run
/// at a time across every vault, in flight per destination id.
abstract class DesktopBackupQueue {
  /// Queues [job]. False, and nothing queued, when its destination is already
  /// queued or running.
  bool enqueue(DesktopBackupJob job);

  /// Whether the destination [destinationId] is queued or running.
  bool isQueuedOrRunning(String destinationId);

  /// The failure kept in memory for [destinationId] (R26), or null.
  DestinationFailure? failureOf(String destinationId);

  /// One event per run that ended.
  Stream<DesktopRunEnd> get runEnds;
}

// ---------------------------------------------------------------------------
// WI #211 (A4a, R21, R23, R26; rulings D15, D33): the live queue.
// ---------------------------------------------------------------------------

/// [DestinationFailure.code] of a run whose `memex` binary was not found, or
/// no `memex` is configured (R26, D33). Its message is null: the row shows
/// #315's "memex binary not found".
const String desktopBackupBinaryNotFoundCode = 'binary_not_found';

/// [DestinationFailure.code] of a run `memex` answered with exit 2 (R26,
/// D33). Its message is null: the row shows #315's "this memex is too old to
/// make backups".
const String desktopBackupMemexTooOldCode = 'memex_too_old';

/// [DestinationFailure.code] of a run stopped after [desktopBackupTimeout]
/// (R21, R26, D33). Its message is [desktopBackupTimedOutMessage].
const String desktopBackupTimedOutCode = 'backup_timed_out';

/// [DestinationFailure.message] of a run stopped after 45 minutes (D33).
const String desktopBackupTimedOutMessage =
    'the backup was stopped after 45 minutes';

/// The C1 codes `memex backup` answers before it takes the vault lock, so it
/// records them nowhere: the queue keeps them in memory (R26).
const Set<String> _unrecordedFailureCodes = {'network_filesystem', 'internal'};

/// The C1 codes that mean "waiting", not failed (R23): nothing is recorded
/// and the failure kept in memory, if any, stays as it was.
const Set<String> _waitingCodes = {'backup_in_progress', 'server_unreachable'};

/// The queue (R21, D15). Reads every provider it needs when a run starts,
/// never when it is built.
final desktopBackupQueueProvider = Provider<DesktopBackupQueue>((ref) {
  final queue = LiveDesktopBackupQueue(ref);
  ref.onDispose(queue.dispose);
  return queue;
});

/// What one run left behind for its destination's in-memory failure.
sealed class _Outcome {
  const _Outcome();
}

/// The run's result is recorded in the destination's state file (or it
/// succeeded): any failure kept in memory is no longer the last attempt.
final class _Clear extends _Outcome {
  const _Clear();
}

/// Waiting (R23): nothing changes.
final class _Keep extends _Outcome {
  const _Keep();
}

/// A failure the CLI recorded nowhere (R26).
final class _Fail extends _Outcome {
  const _Fail(this.code, [this.message]);

  final String code;
  final String? message;
}

/// The live [DesktopBackupQueue]: one run at a time across every vault, in
/// enqueue order. The only writer of [backupInFlightProvider] for desktop
/// destination runs: a local vault's path is in it while any of that vault's
/// jobs is queued or running.
class LiveDesktopBackupQueue implements DesktopBackupQueue {
  LiveDesktopBackupQueue(this._ref);

  final Ref _ref;
  final Queue<DesktopBackupJob> _waiting = Queue();
  final StreamController<DesktopRunEnd> _ends = StreamController.broadcast();

  /// Destination ids queued or running.
  final Set<String> _ids = {};

  /// Queued or running jobs per local vault path.
  final Map<String, int> _localJobs = {};

  final Map<String, DestinationFailure> _failures = {};
  DesktopBackupJob? _running;
  bool _disposed = false;

  @override
  bool enqueue(DesktopBackupJob job) {
    if (_disposed) return false;
    final id = job.destination.id;
    if (!_ids.add(id)) return false;
    _waiting.add(job);
    _holdVault(job.vault);
    _startNext();
    return true;
  }

  @override
  bool isQueuedOrRunning(String destinationId) => _ids.contains(destinationId);

  @override
  DestinationFailure? failureOf(String destinationId) =>
      _failures[destinationId];

  @override
  Stream<DesktopRunEnd> get runEnds => _ends.stream;

  /// Stops taking jobs; a run still going ends without touching the app.
  void dispose() {
    _disposed = true;
    _waiting.clear();
    unawaited(_ends.close());
  }

  void _startNext() {
    if (_disposed || _running != null || _waiting.isEmpty) return;
    final job = _waiting.removeFirst();
    _running = job;
    unawaited(_run(job));
  }

  Future<void> _run(DesktopBackupJob job) async {
    _Outcome outcome;
    try {
      outcome = await _execute(job);
    } on MemexCliTimeout {
      // MemexCli has already killed the memex process (D15: the PID only).
      outcome = const _Fail(
        desktopBackupTimedOutCode,
        desktopBackupTimedOutMessage,
      );
    } catch (error) {
      // An error no runner result covers: the CLI recorded nothing.
      outcome = _Fail('internal', '$error');
    }
    if (_disposed) return;
    final at = _ref.read(clockProvider).now();
    final id = job.destination.id;
    switch (outcome) {
      case _Fail(:final code, :final message):
        _failures[id] = DestinationFailure(
          code: code,
          message: message,
          at: at,
          recorded: false,
        );
      case _Clear():
        _failures.remove(id);
      case _Keep():
        break;
    }
    _running = null;
    _ids.remove(id);
    _releaseVault(job.vault);
    _ends.add(DesktopRunEnd(job: job, at: at));
    _startNext();
  }

  Future<_Outcome> _execute(DesktopBackupJob job) async {
    final destination = job.destination;
    final ifChanged = !job.manual && destination.onlyWhenChanged;
    final runner = _ref.read(backupRunnerProvider);
    switch (job.vault) {
      case LocalVaultRef(:final path):
        return _outcomeOf(
          await runner.backup(
            vaultPath: path,
            destination: destination.path,
            keep: destination.keep,
            ifChanged: ifChanged,
          ),
        );
      case final HostedVaultRef hosted:
        final server = _savedServer(hosted.serverId);
        // P8: removing a saved server removes its destinations; nothing to
        // run or record.
        if (server == null) return const _Keep();
        final token = await _ref.read(tokenStoreProvider).read(server.id);
        if (token == null) return const _Fail('unauthorized');
        final stateFile = hostedBackupStateFile(
          _ref.read(appSupportDirProvider),
          hosted,
        );
        await Directory(p.dirname(stateFile)).create(recursive: true);
        return _outcomeOf(
          await runner.backupRemote(
            serverUrl: server.url,
            vaultName: hosted.vaultName,
            accessToken: token,
            destination: destination.path,
            keep: destination.keep,
            ifChanged: ifChanged,
            stateFile: stateFile,
          ),
        );
    }
  }

  SavedServer? _savedServer(String serverId) {
    for (final s in _ref.read(settingsProvider).savedServers) {
      if (s.id == serverId) return s;
    }
    return null;
  }

  static _Outcome _outcomeOf(BackupRunResult result) => switch (result) {
    BackupCreated() || BackupUnchanged() => const _Clear(),
    BackupBinaryNotFound() => const _Fail(desktopBackupBinaryNotFoundCode),
    BackupTooOld() => const _Fail(desktopBackupMemexTooOldCode),
    BackupFailure(:final code, :final message) =>
      _unrecordedFailureCodes.contains(code)
          ? _Fail(code, message)
          : _waitingCodes.contains(code)
          ? const _Keep()
          : const _Clear(),
  };

  void _holdVault(VaultRef vault) {
    if (vault is! LocalVaultRef) return;
    final n = _localJobs[vault.path] ?? 0;
    _localJobs[vault.path] = n + 1;
    if (n == 0) {
      final inFlight = _ref.read(backupInFlightProvider.notifier);
      inFlight.state = {...inFlight.state, vault.path};
    }
  }

  void _releaseVault(VaultRef vault) {
    if (vault is! LocalVaultRef) return;
    final n = (_localJobs[vault.path] ?? 1) - 1;
    if (n > 0) {
      _localJobs[vault.path] = n;
      return;
    }
    _localJobs.remove(vault.path);
    final inFlight = _ref.read(backupInFlightProvider.notifier);
    inFlight.state = {...inFlight.state}..remove(vault.path);
  }
}
