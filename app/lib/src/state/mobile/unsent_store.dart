import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../app_support_dir.dart';
import '../pending_saves.dart';
import '../vault_ref.dart';
import '../vault_state.dart' show SaveStatus;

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

  @override
  String toString() => 'UnsentPhoto($vault, $name)';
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

/// One saved server's part of a store: its entries in queue order, its
/// drafts (one per vault and note) and its photo records.
class _ServerQueue {
  final List<QueuedSave> entries = [];
  final List<QueuedSave> drafts = [];
  final List<UnsentPhoto> photos = [];

  bool get isEmpty => entries.isEmpty && drafts.isEmpty && photos.isEmpty;

  /// Puts [draft] in place of the earlier draft of its vault and note, or
  /// last.
  void putDraft(QueuedSave draft) {
    final i = drafts.indexWhere(
      (d) => d.vault == draft.vault && d.save.noteId == draft.save.noteId,
    );
    if (i < 0) {
      drafts.add(draft);
    } else {
      drafts[i] = draft;
    }
  }

  void removeDraft(HostedVaultRef vault, String noteId) =>
      drafts.removeWhere((d) => d.vault == vault && d.save.noteId == noteId);
}

/// [docs]' contents, servers in id order.
UnsentContents _contentsOf(Map<String, _ServerQueue> docs) {
  final ids = docs.keys.toList()..sort();
  return UnsentContents(
    entries: [for (final id in ids) ...docs[id]!.entries],
    drafts: [for (final id in ids) ...docs[id]!.drafts],
    photos: [for (final id in ids) ...docs[id]!.photos],
  );
}

/// The file format's version. It stays 1 with the optional per-entry
/// `mindMap` / `baseMindMap` keys (D20): an older build's decoder ignores
/// keys it does not know, and a bump would make it set the file aside.
const _formatVersion = 1;

/// An entry's keys: the v0.11 ones, then `mindMap` and `baseMindMap` only
/// when non-null, so a text note's entry is byte-identical to a v0.11 one.
Map<String, Object?> _encodeSave(QueuedSave q) => {
  'server': q.vault.serverId,
  'vault': q.vault.vaultName,
  'noteId': q.save.noteId,
  'title': q.save.title,
  'text': q.save.text,
  'baseVersion': q.save.baseVersion,
  'sinceUs': q.save.since.microsecondsSinceEpoch,
  'sinceUtc': q.save.since.isUtc,
  'serverName': q.save.serverName,
  'sendTitle': q.sendTitle,
  'heldStatus': q.heldStatus?.name,
  'heldMessage': q.heldMessage,
  'baseText': q.baseText,
  'baseTitle': q.baseTitle,
  if (q.mindMap != null) 'mindMap': q.mindMap,
  if (q.baseMindMap != null) 'baseMindMap': q.baseMindMap,
};

/// A decoded entry's `mind_map` value under [key]: null when absent (a
/// v0.11 entry) or not a JSON object.
Map<String, Object?>? _decodeMindMap(Map<String, Object?> m, String key) {
  final value = m[key];
  return value is Map<String, Object?> ? value : null;
}

QueuedSave _decodeSave(Map<String, Object?> m) {
  final held = m['heldStatus'] as String?;
  return QueuedSave(
    vault: HostedVaultRef(m['server']! as String, m['vault']! as String),
    save: PendingSave(
      noteId: m['noteId']! as String,
      title: m['title']! as String,
      text: m['text']! as String,
      baseVersion: m['baseVersion'] as int?,
      since: DateTime.fromMicrosecondsSinceEpoch(
        m['sinceUs']! as int,
        isUtc: m['sinceUtc'] == true,
      ),
      serverName: m['serverName']! as String,
    ),
    sendTitle: m['sendTitle'] as String?,
    heldStatus: held == null ? null : SaveStatus.values.byName(held),
    heldMessage: m['heldMessage'] as String?,
    baseText: m['baseText'] as String?,
    baseTitle: m['baseTitle'] as String?,
    mindMap: _decodeMindMap(m, 'mindMap'),
    baseMindMap: _decodeMindMap(m, 'baseMindMap'),
  );
}

/// A server id as a file name part: its UTF-8 bytes in hex.
String _hexOf(String serverId) =>
    [for (final b in utf8.encode(serverId)) b.toRadixString(16).padLeft(2, '0')]
        .join();

final _queueFileName = RegExp(r'^queue-[0-9a-f]+\.json$');

/// A queue file a load set aside as unreadable, with its server id in hex.
final _setAsideFileName = RegExp(r'^queue-([0-9a-f]+)\.json\.bad[0-9]*$');

/// The file-backed [UnsentStore] under [directory]: one ordered file per
/// saved server, written to a temp file and then renamed over the old one.
/// Queue files keep the iOS default file protection
/// (`completeUntilFirstUserAuthentication`, D7 (6)).
///
/// Every call runs after the calls before it, one at a time, so a later
/// call's state is what stays on disk. The store keeps what it holds in
/// memory too (read from [directory] on its first call) and rewrites a
/// server's whole file on each change. Photo bytes files live under
/// `photos/<server>/` and their records hold paths relative to
/// [directory], so a moved app container still finds them.
///
/// A queue file that can't be read whole (damaged, or a format this build
/// doesn't know) is loaded not at all and renamed to `<file>.bad`, so no
/// later write of its server replaces it; `removeServer` deletes it.
class FileUnsentStore implements UnsentStore {
  FileUnsentStore(this.directory, {@visibleForTesting this.beforeRename});

  /// The folder holding the queue files and the photos' bytes files.
  final String directory;

  /// Test seam: runs after a write's temp file at the given path is
  /// complete and before it is renamed over the queue file. Throwing here
  /// is a write interrupted before the rename.
  final FutureOr<void> Function(String tempPath)? beforeRename;

  Map<String, _ServerQueue>? _docs;

  /// The names of unreadable queue files a load could not set aside.
  final Set<String> _stuck = {};

  /// The last call queued; it never completes with an error.
  Future<void> _tail = Future<void>.value();

  final _random = Random.secure();

  /// Runs [op] after every call before it.
  Future<T> _serial<T>(Future<T> Function() op) {
    final next = _tail.then((_) => op());
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<Map<String, _ServerQueue>> _loaded() async {
    final have = _docs;
    if (have != null) return have;
    final docs = <String, _ServerQueue>{};
    final dir = Directory(directory);
    if (await dir.exists()) {
      // Listed first: a file set aside below is renamed in this folder.
      final listed = await dir.list(followLinks: false).toList();
      for (final f in listed) {
        if (f is! File || !_queueFileName.hasMatch(p.basename(f.path))) {
          continue;
        }
        final String serverId;
        final _ServerQueue doc;
        try {
          (serverId, doc) = _decodeFile(await f.readAsString());
        } on Object {
          // A file this build can't read whole (damaged, or another
          // format) is set aside: never loaded in part, never overwritten.
          await _setAside(f.path);
          continue;
        }
        if (p.basename(_queuePath(serverId)) != p.basename(f.path)) {
          // Not the file this server's writes go to.
          await _setAside(f.path);
          continue;
        }
        docs[serverId] = doc;
      }
    }
    return _docs = docs;
  }

  /// A queue file's saved server id and contents, decoded whole. Throws
  /// when any part of it can't be read or its format isn't this store's.
  (String, _ServerQueue) _decodeFile(String body) {
    final json = jsonDecode(body) as Map<String, Object?>;
    if (json['format'] != _formatVersion) {
      throw FormatException('queue file format ${json['format']}');
    }
    final serverId = json['serverId']! as String;
    final doc = _ServerQueue();
    for (final e in json['entries']! as List<Object?>) {
      doc.entries.add(_decodeSave(e! as Map<String, Object?>));
    }
    for (final d in json['drafts']! as List<Object?>) {
      doc.drafts.add(_decodeSave(d! as Map<String, Object?>));
    }
    for (final ph in json['photos']! as List<Object?>) {
      final m = ph! as Map<String, Object?>;
      final file = p.join(directory, m['file']! as String);
      if (!p.isWithin(directory, file)) {
        throw const FormatException('photo file outside the store');
      }
      doc.photos.add(
        UnsentPhoto(
          vault: HostedVaultRef(serverId, m['vault']! as String),
          name: m['name']! as String,
          sha256: m['sha256']! as String,
          bytesPath: file,
        ),
      );
    }
    for (final q in [...doc.entries, ...doc.drafts]) {
      if (q.vault.serverId != serverId) {
        throw const FormatException('an entry of another server');
      }
    }
    return (serverId, doc);
  }

  /// Renames the unreadable queue file at [path] to a `.bad` name no other
  /// file has, so no later write replaces it. When the rename fails the
  /// file stays in [_stuck] and every write to it fails until a later
  /// rename works ([_persist]).
  Future<bool> _setAside(String path) async {
    try {
      var target = '$path.bad';
      for (var i = 1; await File(target).exists(); i++) {
        target = '$path.bad$i';
      }
      await File(path).rename(target);
      _stuck.remove(p.basename(path));
      return true;
    } on Object {
      _stuck.add(p.basename(path));
      return false;
    }
  }

  String _queuePath(String serverId) =>
      p.join(directory, 'queue-${_hexOf(serverId)}.json');

  String _photosDir(String serverId) =>
      p.join(directory, 'photos', _hexOf(serverId));

  /// Writes saved server [serverId]'s part to its file: a temp file, then a
  /// rename over the old one. An empty part deletes the file.
  Future<void> _persist(String serverId) async {
    final docs = _docs!;
    final doc = docs[serverId];
    final path = _queuePath(serverId);
    if (_stuck.contains(p.basename(path)) && !await _setAside(path)) {
      throw FileSystemException('unreadable queue file kept', path);
    }
    if (doc == null || doc.isEmpty) {
      docs.remove(serverId);
      final f = File(path);
      if (await f.exists()) await f.delete();
      return;
    }
    final body = jsonEncode({
      'format': _formatVersion,
      'serverId': serverId,
      'entries': [for (final e in doc.entries) _encodeSave(e)],
      'drafts': [for (final d in doc.drafts) _encodeSave(d)],
      'photos': [
        for (final ph in doc.photos)
          {
            'vault': ph.vault.vaultName,
            'name': ph.name,
            'sha256': ph.sha256,
            'file': p.relative(ph.bytesPath, from: directory),
          },
      ],
    });
    await Directory(directory).create(recursive: true);
    final temp = File('$path.tmp');
    try {
      await temp.writeAsString(body, flush: true);
      await beforeRename?.call(temp.path);
      await temp.rename(path);
    } on Object {
      try {
        if (await temp.exists()) await temp.delete();
      } on Object {
        // Nothing more to clean.
      }
      rethrow;
    }
  }

  @override
  Future<UnsentContents> load() =>
      _serial(() async => _contentsOf(await _loaded()));

  @override
  Future<void> writeEntries(String serverId, List<QueuedSave> entries) {
    final copy = List<QueuedSave>.of(entries);
    return _serial(() async {
      final docs = await _loaded();
      docs.putIfAbsent(serverId, _ServerQueue.new).entries
        ..clear()
        ..addAll(copy);
      await _persist(serverId);
    });
  }

  @override
  Future<void> writeDraft(QueuedSave draft) => _serial(() async {
    final docs = await _loaded();
    final serverId = draft.vault.serverId;
    docs.putIfAbsent(serverId, _ServerQueue.new).putDraft(draft);
    await _persist(serverId);
  });

  @override
  Future<void> removeDraft(HostedVaultRef vault, String noteId) =>
      _serial(() async {
        final docs = await _loaded();
        final doc = docs[vault.serverId];
        if (doc == null) return;
        final before = doc.drafts.length;
        doc.removeDraft(vault, noteId);
        if (doc.drafts.length == before) return;
        await _persist(vault.serverId);
      });

  @override
  Future<UnsentPhoto> addPhoto({
    required HostedVaultRef vault,
    required String name,
    required String sha256,
    required Uint8List bytes,
  }) {
    final copy = Uint8List.fromList(bytes);
    return _serial(() async {
      final docs = await _loaded();
      final dir = Directory(_photosDir(vault.serverId));
      await dir.create(recursive: true);
      final id = [
        for (var i = 0; i < 8; i++)
          _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ].join();
      final file = File(p.join(dir.path, '$id.jpg'));
      await file.writeAsBytes(copy, flush: true);
      final photo = UnsentPhoto(
        vault: vault,
        name: name,
        sha256: sha256,
        bytesPath: file.path,
      );
      final doc = docs.putIfAbsent(vault.serverId, _ServerQueue.new);
      doc.photos.add(photo);
      try {
        await _persist(vault.serverId);
      } on Object {
        doc.photos.remove(photo);
        try {
          await file.delete();
        } on Object {
          // Nothing more to clean.
        }
        rethrow;
      }
      return photo;
    });
  }

  @override
  Future<Uint8List?> readPhotoBytes(UnsentPhoto photo) async {
    try {
      final f = File(photo.bytesPath);
      if (!await f.exists()) return null;
      return await f.readAsBytes();
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<void> removePhoto(UnsentPhoto photo) => _serial(() async {
    final docs = await _loaded();
    final serverId = photo.vault.serverId;
    final doc = docs[serverId];
    if (doc != null) {
      final before = doc.photos.length;
      doc.photos.removeWhere((ph) => ph.bytesPath == photo.bytesPath);
      // The record goes first: a record never outlives its bytes.
      if (doc.photos.length != before) await _persist(serverId);
    }
    final f = File(photo.bytesPath);
    if (p.isWithin(directory, f.path) && await f.exists()) await f.delete();
  });

  @override
  Future<void> removeServer(String serverId) => _serial(() async {
    final docs = await _loaded();
    docs.remove(serverId);
    // Its unreadable file, if any, goes too.
    _stuck.remove(p.basename(_queuePath(serverId)));
    await _persist(serverId);
    final photos = Directory(_photosDir(serverId));
    if (await photos.exists()) await photos.delete(recursive: true);
    // The server's set-aside queue files go with it.
    final dir = Directory(directory);
    if (!await dir.exists()) return;
    final hex = _hexOf(serverId);
    await for (final f in dir.list(followLinks: false)) {
      final m = _setAsideFileName.firstMatch(p.basename(f.path));
      if (f is File && m != null && m.group(1) == hex) await f.delete();
    }
  });

  @override
  Future<void> flush() => _tail;
}

/// An in-memory [UnsentStore] for tests: the same contract with nothing on
/// disk (photo bytes are kept in memory).
class InMemoryUnsentStore implements UnsentStore {
  final Map<String, _ServerQueue> _docs = {};
  final Map<String, Uint8List> _bytes = {};
  int _photoSeq = 0;

  @override
  Future<UnsentContents> load() async => _contentsOf(_docs);

  @override
  Future<void> writeEntries(String serverId, List<QueuedSave> entries) async {
    _docs.putIfAbsent(serverId, _ServerQueue.new).entries
      ..clear()
      ..addAll(entries);
  }

  @override
  Future<void> writeDraft(QueuedSave draft) async {
    _docs.putIfAbsent(draft.vault.serverId, _ServerQueue.new).putDraft(draft);
  }

  @override
  Future<void> removeDraft(HostedVaultRef vault, String noteId) async {
    _docs[vault.serverId]?.removeDraft(vault, noteId);
  }

  @override
  Future<UnsentPhoto> addPhoto({
    required HostedVaultRef vault,
    required String name,
    required String sha256,
    required Uint8List bytes,
  }) async {
    final path = 'memory/${_hexOf(vault.serverId)}/${++_photoSeq}.jpg';
    _bytes[path] = Uint8List.fromList(bytes);
    final photo = UnsentPhoto(
      vault: vault,
      name: name,
      sha256: sha256,
      bytesPath: path,
    );
    _docs.putIfAbsent(vault.serverId, _ServerQueue.new).photos.add(photo);
    return photo;
  }

  @override
  Future<Uint8List?> readPhotoBytes(UnsentPhoto photo) async =>
      _bytes[photo.bytesPath];

  @override
  Future<void> removePhoto(UnsentPhoto photo) async {
    _docs[photo.vault.serverId]?.photos.removeWhere(
      (ph) => ph.bytesPath == photo.bytesPath,
    );
    _bytes.remove(photo.bytesPath);
  }

  @override
  Future<void> removeServer(String serverId) async {
    final doc = _docs.remove(serverId);
    for (final ph in doc?.photos ?? const <UnsentPhoto>[]) {
      _bytes.remove(ph.bytesPath);
    }
  }

  @override
  Future<void> flush() async {}
}

/// The durable store's folder under the app support dir [appSupportDir].
String unsentStoreDirIn(String appSupportDir) =>
    p.join(appSupportDir, 'unsent');

/// The store and queue `main()`'s mobile arm opened and restored before
/// `runApp` ([mobileLaunchQueue]); the Mobile app root takes them.
({FileUnsentStore store, PendingSaveQueue queue, bool taken})? _launch;

/// The Mobile app's queue over its durable store under [appSupportDir],
/// for `main()`'s mobile arm to `restore()` (awaited) before `runApp`
/// (D10 (2), Req 47 load order). The root scope's [unsentStoreProvider]
/// and the mobile root's queue (`mobileRootQueue`) then take this store and
/// this queue, so the first frame already sees what was restored.
PendingSaveQueue mobileLaunchQueue(String appSupportDir) {
  final dir = unsentStoreDirIn(appSupportDir);
  final have = _launch;
  if (have != null && have.store.directory == dir && !have.taken) {
    return have.queue;
  }
  final store = FileUnsentStore(dir);
  final queue = PendingSaveQueue(store: store);
  _launch = (store: store, queue: queue, taken: false);
  return queue;
}

/// The mobile root's queue over [store] (`mobileRootOverrides`): the queue
/// [mobileLaunchQueue] restored when it writes to [store] (once), else a new
/// queue over [store].
PendingSaveQueue mobileRootQueue(UnsentStore store) {
  final have = _launch;
  if (have != null && !have.taken && identical(have.store, store)) {
    _launch = (store: have.store, queue: have.queue, taken: true);
    return have.queue;
  }
  return PendingSaveQueue(store: store);
}

/// The Mobile app's durable unsent store: a [FileUnsentStore] under the app
/// support dir (the one [mobileLaunchQueue] opened, when it did). Only the
/// mobile root's queue reads it (`mobileRootOverrides`); the desktop queue
/// has no store (D10).
final unsentStoreProvider = Provider<UnsentStore>((ref) {
  final dir = unsentStoreDirIn(ref.watch(appSupportDirProvider));
  final have = _launch;
  if (have != null && have.store.directory == dir) return have.store;
  return FileUnsentStore(dir);
});
