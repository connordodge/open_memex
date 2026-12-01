import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../vault_access/attachments_access.dart';
import 'unsent_store.dart';

/// What one [UnsentRetry.uploadQueuedPhoto] did with a queued photo.
enum PhotoUploadResult {
  /// The server stored it at its content address: its record and bytes
  /// file are gone from the queue.
  uploaded,

  /// The server could not be reached: it stays queued, waiting.
  waiting,

  /// The server answered but the photo is not at its content address (a
  /// path mismatch, or an older server without attachment routes): it
  /// stays queued and held with a visible upload error, its bytes kept.
  held,
}

/// A queued photo's upload state, as the photo strip and the read view
/// show it (pack 255). An uploaded photo has no record and no state.
enum UnsentPhotoState {
  /// Queued, its upload not yet succeeded: `Waiting for <server>`.
  waiting,

  /// Held with a visible upload error ("Couldn't upload"): a content-address
  /// mismatch, or an older server (apiMismatch, no attachment routes).
  held,
}

/// The Mobile app's retry driver (D11, D15, Spec #248 Req 47, 51, 52).
///
/// One pass per trigger: a resume (which re-probes the server first), the
/// connected answer of the banner Retry's re-probe, or a successful revision
/// poll tick (`revisionPollSucceededProvider`). A pass sends every queued
/// photo of the server first ([uploadQueuedPhoto]), then every vault's
/// queued text through `EditorController.retryQueuedFor`: the open vault
/// through its own access, any other vault through a `HostedVaultAccess`
/// over the server's `HostedClient`. A trigger while a pass of the server
/// runs never sends an entry or photo twice.
class UnsentRetry {
  UnsentRetry(this._ref);

  // ignore: unused_field
  final Ref _ref;

  /// Runs one pass for saved server [serverId] now; completes when it is
  /// done.
  Future<void> runPass(String serverId) => Future<void>.value();

  /// Uploads queued [photo] once through [attachments]
  /// (`addBytes(bytes, name)`) and checks the returned path against the
  /// client-computed content address `objects/<h2>/<sha>/<name>`. A match
  /// removes the photo's record and bytes file; a mismatch or an older
  /// server holds it with a visible error (bytes kept); an unreachable
  /// server leaves it waiting. B8 calls it right after queueing a photo.
  Future<PhotoUploadResult> uploadQueuedPhoto(
    UnsentPhoto photo,
    AttachmentsAccess attachments,
  ) => Future.value(PhotoUploadResult.waiting);

  /// How many passes have run, those with nothing to send included (test
  /// seam for D11's call counts).
  @visibleForTesting
  int get passCount => 0;
}

/// The Mobile app's [UnsentRetry]. Reading it starts its triggers; the
/// Mobile app root keeps it alive.
final unsentRetryProvider = Provider<UnsentRetry>(UnsentRetry.new);

/// The upload state of the queued photo whose bytes file is [bytesPath]
/// (`UnsentPhoto.bytesPath`); null when no such photo is queued (uploaded,
/// or never queued).
final unsentPhotoStateProvider = Provider.family<UnsentPhotoState?, String>(
  (ref, bytesPath) => null,
);
