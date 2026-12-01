import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../vault_access/hosted/hosted_client.dart';
import '../../vault_access/hosted/hosted_vault_access.dart';
import '../../vault_access/vault_access.dart';
import '../app_lifecycle.dart';
import '../editor_controller.dart';
import '../hosted_connection_state.dart';
import '../hosted_identity.dart';
import '../pending_saves.dart';
import '../settings.dart';
import '../token_store.dart';
import '../vault_access_state.dart';
import '../vault_state.dart';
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

  final Ref _ref;

  /// The pass running for each saved server id; a trigger while one runs
  /// joins it.
  final Map<String, Future<void>> _passes = {};

  /// The upload in flight for each queued photo, by bytes file path.
  final Map<String, Future<PhotoUploadResult>> _uploads = {};

  /// The saved server ids a resume re-probe is in flight for: their
  /// connected answer runs the resume's own pass, never a second one.
  final Set<String> _probing = {};

  ProviderSubscription<HostedConnectionStatus?>? _statusSub;

  int _passCount = 0;

  /// Starts the triggers: resume, the open vault's server returning to
  /// connected (the banner Retry's re-probe). Poll ticks arrive through
  /// [pollSucceeded].
  void _start() {
    _ref.listen<AppLifecycleState>(appLifecycleProvider, (previous, next) {
      if (previous == null ||
          previous == AppLifecycleState.resumed ||
          next != AppLifecycleState.resumed) {
        return;
      }
      _resumed();
    });
    _ref.listen<VaultRef?>(
      currentVaultProvider,
      (_, vault) => _watchServer(vault),
      fireImmediately: true,
    );
  }

  void _dispose() {
    _statusSub?.close();
    _statusSub = null;
  }

  /// Follows the open hosted vault's server status: its return to
  /// connected (outside a resume re-probe) runs one pass.
  void _watchServer(VaultRef? vault) {
    _statusSub?.close();
    _statusSub = null;
    if (vault is! HostedVaultRef) return;
    final serverId = vault.serverId;
    _statusSub = _ref.listen<HostedConnectionStatus?>(
      hostedConnectionStatusProvider(serverId),
      (previous, next) {
        if (previous == null ||
            previous == HostedConnectionStatus.connected ||
            next != HostedConnectionStatus.connected ||
            _probing.contains(serverId)) {
          return;
        }
        unawaited(runPass(serverId));
      },
    );
  }

  /// A successful revision read of [vault] (the poller's tick): one pass
  /// for its server. A tick during a resume re-probe leaves the pass to
  /// the resume.
  void pollSucceeded(VaultRef vault) {
    if (vault is! HostedVaultRef) return;
    if (_probing.contains(vault.serverId)) return;
    unawaited(runPass(vault.serverId));
  }

  /// The app came back to the foreground (D15): the open vault's server,
  /// and every other saved server with something queued, is re-probed, and
  /// each that answers connected gets one pass.
  void _resumed() {
    final servers = <String>{};
    final open = _ref.read(currentVaultProvider);
    if (open is HostedVaultRef) servers.add(open.serverId);
    for (final q in _ref.read(pendingSaveQueueProvider)) {
      servers.add(q.vault.serverId);
    }
    for (final ph in _queue.photos) {
      servers.add(ph.vault.serverId);
    }
    for (final serverId in servers) {
      unawaited(_reprobe(serverId));
    }
  }

  Future<void> _reprobe(String serverId) async {
    if (!_probing.add(serverId)) return;
    ServerProbe? probe;
    try {
      final client = await _clientFor(serverId);
      if (client != null) probe = await client.probeServer();
    } on Object {
      probe = null;
    } finally {
      _probing.remove(serverId);
    }
    if (probe?.kind == ServerProbeKind.connected) await runPass(serverId);
  }

  /// Runs one pass for saved server [serverId] now; completes when it is
  /// done. While a pass of the server runs, this joins it.
  Future<void> runPass(String serverId) {
    final running = _passes[serverId];
    if (running != null) return running;
    _passCount++;
    late final Future<void> pass;
    pass = _pass(serverId)
        .catchError((Object _) {
          // Each send records its own outcome; the next trigger retries.
        })
        .whenComplete(() {
          if (identical(_passes[serverId], pass)) _passes.remove(serverId);
        });
    _passes[serverId] = pass;
    return pass;
  }

  Future<void> _pass(String serverId) async {
    // An older server (apiMismatch, not memex): nothing is sent, its
    // photos read held.
    if (_status(serverId) == HostedConnectionStatus.incompatible) return;
    final photos = [
      for (final ph in _queue.photos)
        if (ph.vault.serverId == serverId) ph,
    ];
    if (photos.isEmpty && _textVaults(serverId).isEmpty) return;
    final client = await _clientFor(serverId);
    if (client == null) return;
    final accesses = <String, VaultAccess>{};
    VaultAccess accessFor(HostedVaultRef vault) {
      final open = _ref.read(vaultAccessProvider);
      if (_ref.read(currentVaultProvider) == vault && open != null) {
        return open;
      }
      return accesses.putIfAbsent(
        vault.vaultName,
        () => HostedVaultAccess(client: client, vaultName: vault.vaultName),
      );
    }

    // Photos first (Req 52).
    for (final photo in photos) {
      if (!_queue.photos.any((p) => p.bytesPath == photo.bytesPath)) continue;
      final result = await uploadQueuedPhoto(
        photo,
        accessFor(photo.vault).attachments,
      );
      if (result == PhotoUploadResult.waiting &&
          _status(serverId) == HostedConnectionStatus.unreachable) {
        return; // The server went away: the next trigger retries.
      }
    }
    final editor = _ref.read(editorControllerProvider.notifier);
    for (final vault in _textVaults(serverId)) {
      await editor.retryQueuedFor(vault, accessFor(vault));
    }
  }

  /// The vaults of saved server [serverId] with a queued entry that is not
  /// held, oldest first.
  List<HostedVaultRef> _textVaults(String serverId) {
    final vaults = <HostedVaultRef>[];
    for (final q in _ref.read(pendingSaveQueueProvider)) {
      final vault = q.vault;
      if (vault.serverId != serverId || q.heldStatus != null) continue;
      if (!vaults.contains(vault)) vaults.add(vault);
    }
    return vaults;
  }

  /// Uploads queued [photo] once through [attachments]
  /// (`addBytes(bytes, name)`) and checks the returned path against the
  /// client-computed content address `objects/<h2>/<sha>/<name>`. A match
  /// removes the photo's record and bytes file; a mismatch or an older
  /// server holds it with a visible error (bytes kept); an unreachable
  /// server leaves it waiting. B8 calls it right after queueing a photo.
  /// While an upload of [photo] is in flight, this joins it.
  Future<PhotoUploadResult> uploadQueuedPhoto(
    UnsentPhoto photo,
    AttachmentsAccess attachments,
  ) {
    final key = photo.bytesPath;
    final running = _uploads[key];
    if (running != null) return running;
    late final Future<PhotoUploadResult> upload;
    upload = _upload(photo, attachments).whenComplete(() {
      if (identical(_uploads[key], upload)) _uploads.remove(key);
    });
    _uploads[key] = upload;
    return upload;
  }

  Future<PhotoUploadResult> _upload(
    UnsentPhoto photo,
    AttachmentsAccess attachments,
  ) async {
    final bytes = await _queue.store?.readPhotoBytes(photo);
    if (bytes == null) {
      // Its bytes file is gone: nothing can be sent, the record is kept.
      _setHeld(photo, true);
      return PhotoUploadResult.held;
    }
    final result = await attachments.addBytes(bytes, photo.name);
    switch (result) {
      case AttachmentAdded(:final attachment):
        final sha = photo.sha256;
        final expected = 'objects/${sha.substring(0, 2)}/$sha/${photo.name}';
        if (attachment.path != expected) {
          _setHeld(photo, true);
          return PhotoUploadResult.held;
        }
        await _queue.removePhoto(photo);
        _setHeld(photo, false);
        return PhotoUploadResult.uploaded;
      case AttachmentAddFailed(:final reason):
        switch (reason) {
          case AttachmentAddFailureReason.unreachable:
          case AttachmentAddFailureReason.other:
            // Not reached, or no decisive answer: the next trigger retries.
            return PhotoUploadResult.waiting;
          case AttachmentAddFailureReason.tooLarge:
          case AttachmentAddFailureReason.folder:
          case AttachmentAddFailureReason.serverTooOld:
          case AttachmentAddFailureReason.memexTooOld:
          case AttachmentAddFailureReason.unsupported:
            _setHeld(photo, true);
            return PhotoUploadResult.held;
        }
    }
  }

  void _setHeld(UnsentPhoto photo, bool held) {
    final notifier = _ref.read(_heldPhotosProvider.notifier);
    final has = notifier.state.contains(photo.bytesPath);
    if (has == held) return;
    notifier.state = {
      for (final path in notifier.state)
        if (path != photo.bytesPath) path,
      if (held) photo.bytesPath,
    };
  }

  /// The `HostedClient` of saved server [serverId]: the open vault's when
  /// it is on that server, else one over the saved server's stored token;
  /// null with no saved server or token.
  Future<HostedClient?> _clientFor(String serverId) async {
    final open = _ref.read(hostedClientForServerProvider(serverId));
    if (open != null) return open;
    SavedServer? server;
    for (final s in _ref.read(settingsProvider).savedServers) {
      if (s.id == serverId) server = s;
    }
    if (server == null) return null;
    String? token;
    try {
      token = await _ref.read(tokenStoreProvider).read(server.id);
    } on Object {
      token = null;
    }
    if (token == null || token.isEmpty) return null;
    return HostedClient(
      _ref,
      serverId: server.id,
      serverName: server.name,
      serverUrl: server.url,
      accessToken: token,
      httpClient: _ref.read(hostedHttpClientProvider),
    );
  }

  HostedConnectionStatus? _status(String serverId) =>
      _ref.read(hostedConnectionStatusProvider(serverId));

  PendingSaveQueue get _queue => _ref.read(pendingSaveQueueProvider.notifier);

  /// How many passes have run, those with nothing to send included (test
  /// seam for D11's call counts).
  @visibleForTesting
  int get passCount => _passCount;
}

/// The Mobile app's [UnsentRetry]. Reading it starts its triggers; the
/// Mobile app root keeps it alive.
final unsentRetryProvider = Provider<UnsentRetry>((ref) {
  final retry = UnsentRetry(ref).._start();
  ref.onDispose(retry._dispose);
  return retry;
});

/// The bytes file paths of the queued photos held with an upload error
/// this session (a content-address mismatch, an older server).
final _heldPhotosProvider = StateProvider<Set<String>>((ref) => const {});

/// The upload state of the queued photo whose bytes file is [bytesPath]
/// (`UnsentPhoto.bytesPath`); null when no such photo is queued (uploaded,
/// or never queued). A photo of a server whose probe found it incompatible
/// (apiMismatch) reads held.
final unsentPhotoStateProvider = Provider.family<UnsentPhotoState?, String>((
  ref,
  bytesPath,
) {
  UnsentPhoto? photo;
  for (final ph in ref.watch(unsentPhotosProvider)) {
    if (ph.bytesPath == bytesPath) photo = ph;
  }
  if (photo == null) return null;
  if (ref.watch(_heldPhotosProvider).contains(bytesPath)) {
    return UnsentPhotoState.held;
  }
  final status = ref.watch(
    hostedConnectionStatusProvider(photo.vault.serverId),
  );
  if (status == HostedConnectionStatus.incompatible) {
    return UnsentPhotoState.held;
  }
  return UnsentPhotoState.waiting;
});
