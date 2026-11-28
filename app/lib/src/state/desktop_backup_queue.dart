// WI #206 (A0, Spec #197 R21, R23, R26; ruling D13, D15): the desktop backup
// queue's interface and provider. A4a (#211) fills the live queue in this
// file; A4b (#212) enqueues through the interface only.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'backup_models.dart';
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

/// The queue. A0's default queues nothing; A4a replaces it with the live one.
final desktopBackupQueueProvider = Provider<DesktopBackupQueue>(
  (ref) => const _IdleDesktopBackupQueue(),
);

class _IdleDesktopBackupQueue implements DesktopBackupQueue {
  const _IdleDesktopBackupQueue();

  @override
  bool enqueue(DesktopBackupJob job) => false;

  @override
  bool isQueuedOrRunning(String destinationId) => false;

  @override
  DestinationFailure? failureOf(String destinationId) => null;

  @override
  Stream<DesktopRunEnd> get runEnds => const Stream<DesktopRunEnd>.empty();
}
