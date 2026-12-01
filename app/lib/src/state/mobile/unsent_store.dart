import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../app_support_dir.dart';
import '../pending_saves.dart';
import '../vault_ref.dart';

/// A photo in the durable unsent queue (Req 52, D10): the hosted [vault] it
/// goes to, its upload [name], the [sha256] of its JPEG bytes (lowercase
/// hex) and the file on the device holding those bytes ([bytesPath]).
class UnsentPhoto {
  const UnsentPhoto({
    required this.vault,
    required this.name,
    required this.sha256,
    required this.bytesPath,
  });

  final HostedVaultRef vault;
  final String name;
  final String sha256;

  /// The bytes file the store wrote; it lives until the photo is removed.
  final String bytesPath;
}

/// Everything an [UnsentStore] holds, over every saved server: the queued
/// text [entries] (each server's in queue order), the write-ahead [drafts]
/// (one per hosted vault and note) and the queued [photos].
class UnsentContents {
  const UnsentContents({
    this.entries = const [],
    this.drafts = const [],
    this.photos = const [],
  });

  final List<QueuedSave> entries;
  final List<QueuedSave> drafts;
  final List<UnsentPhoto> photos;
}

/// The durable unsent queue's persistence seam (D10, Spec #248 TD "Durable
/// unsent queue"): used only on iOS. Every write is serialized (one in
/// flight, the last state wins) and atomic. It never stores an access token
/// or a server body.
abstract interface class UnsentStore {
  /// Everything persisted, over every saved server.
  Future<UnsentContents> load();

  /// Replaces saved server [serverId]'s persisted text entries with
  /// [entries], in order.
  Future<void> writeEntries(String serverId, List<QueuedSave> entries);

  /// Persists [draft] as the write-ahead draft of its vault and note,
  /// replacing an earlier draft of that note.
  Future<void> writeDraft(QueuedSave draft);

  /// Drops the write-ahead draft of [noteId] in [vault], if any.
  Future<void> removeDraft(HostedVaultRef vault, String noteId);

  /// Writes [bytes] to a bytes file and the photo's record, both before the
  /// returned future completes.
  Future<UnsentPhoto> addPhoto({
    required HostedVaultRef vault,
    required String name,
    required String sha256,
    required Uint8List bytes,
  });

  /// The bytes of [photo], or null when they are gone.
  Future<Uint8List?> readPhotoBytes(UnsentPhoto photo);

  /// Drops [photo]'s record and its bytes file.
  Future<void> removePhoto(UnsentPhoto photo);

  /// Drops saved server [serverId]'s entries, drafts, photo records and
  /// bytes files; other servers' are kept.
  Future<void> removeServer(String serverId);

  /// Completes once every write asked for so far has landed.
  Future<void> flush();
}

/// The file-backed [UnsentStore] under [directory]: one ordered file per
/// saved server, written to a temp file and then renamed over the old one.
/// Queue files keep the iOS default file protection
/// (`completeUntilFirstUserAuthentication`, D7 (6)).
class FileUnsentStore implements UnsentStore {
  FileUnsentStore(this.directory, {@visibleForTesting this.beforeRename});

  /// The folder holding the queue files and the photos' bytes files.
  final String directory;

  /// Test seam: runs after a write's temp file at the given path is
  /// complete and before it is renamed over the queue file. Throwing here
  /// is a write interrupted before the rename.
  final FutureOr<void> Function(String tempPath)? beforeRename;

  @override
  Future<UnsentContents> load() async => const UnsentContents();

  @override
  Future<void> writeEntries(String serverId, List<QueuedSave> entries) async {}

  @override
  Future<void> writeDraft(QueuedSave draft) async {}

  @override
  Future<void> removeDraft(HostedVaultRef vault, String noteId) async {}

  @override
  Future<UnsentPhoto> addPhoto({
    required HostedVaultRef vault,
    required String name,
    required String sha256,
    required Uint8List bytes,
  }) async =>
      UnsentPhoto(vault: vault, name: name, sha256: sha256, bytesPath: '');

  @override
  Future<Uint8List?> readPhotoBytes(UnsentPhoto photo) async => null;

  @override
  Future<void> removePhoto(UnsentPhoto photo) async {}

  @override
  Future<void> removeServer(String serverId) async {}

  @override
  Future<void> flush() async {}
}

/// An in-memory [UnsentStore] for tests: the same contract with nothing on
/// disk (photo bytes are kept in memory).
class InMemoryUnsentStore implements UnsentStore {
  @override
  Future<UnsentContents> load() async => const UnsentContents();

  @override
  Future<void> writeEntries(String serverId, List<QueuedSave> entries) async {}

  @override
  Future<void> writeDraft(QueuedSave draft) async {}

  @override
  Future<void> removeDraft(HostedVaultRef vault, String noteId) async {}

  @override
  Future<UnsentPhoto> addPhoto({
    required HostedVaultRef vault,
    required String name,
    required String sha256,
    required Uint8List bytes,
  }) async =>
      UnsentPhoto(vault: vault, name: name, sha256: sha256, bytesPath: '');

  @override
  Future<Uint8List?> readPhotoBytes(UnsentPhoto photo) async => null;

  @override
  Future<void> removePhoto(UnsentPhoto photo) async {}

  @override
  Future<void> removeServer(String serverId) async {}

  @override
  Future<void> flush() async {}
}

/// The Mobile app's durable unsent store: a [FileUnsentStore] under the app
/// support dir. Only the mobile root's queue reads it
/// (`mobileRootOverrides`); the desktop queue has no store (D10).
final unsentStoreProvider = Provider<UnsentStore>(
  (ref) => FileUnsentStore(p.join(ref.watch(appSupportDirProvider), 'unsent')),
);
