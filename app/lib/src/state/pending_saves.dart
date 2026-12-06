import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'mobile/unsent_store.dart';
import 'vault_state.dart';

// The server name a `401`'s queued save shows (#101 owns the seam).
export 'hosted_identity.dart' show hostedServerNameProvider;

/// One hosted note whose editor save couldn't reach the vault server
/// (unreachable, timed out or `401`; Req 50, L16). It stays queued, with
/// its latest text, until a retry saves it.
class PendingSave {
  const PendingSave({
    required this.noteId,
    required this.title,
    required this.text,
    required this.baseVersion,
    required this.since,
    required this.serverName,
  });

  /// The note's id; a virtual Today note's tab id (`virtual-today:<date>`)
  /// while its first-edit create is queued.
  final String noteId;

  /// The note's title, as the leave confirms list it (#103).
  final String title;

  /// The queued text: the latest text typed. Further edits replace it.
  final String text;

  /// The `expected_version` the retry sends; null for a virtual Today
  /// create.
  final int? baseVersion;

  /// When the text first failed to reach the server, from `clockProvider`.
  final DateTime since;

  /// The vault server's name, as the editor label shows it.
  final String serverName;

  PendingSave _copyWith({String? title, String? text, int? baseVersion}) =>
      PendingSave(
        noteId: noteId,
        title: title ?? this.title,
        text: text ?? this.text,
        baseVersion: baseVersion ?? this.baseVersion,
        since: since,
        serverName: serverName,
      );
}

/// A [PendingSave] with the hosted vault it belongs to. A queued save only
/// ever retries into [vault].
class QueuedSave {
  const QueuedSave({
    required this.vault,
    required this.save,
    this.sendTitle,
    this.heldStatus,
    this.heldMessage,
    this.baseText,
    this.baseTitle,
    this.mindMap,
    this.baseMindMap,
  });

  final HostedVaultRef vault;
  final PendingSave save;

  /// The queued `mind_map` (Spec #349 TD6): the latest view state, replaced
  /// by further edits as [PendingSave.text] is. Null when the note has none.
  final Map<String, Object?>? mindMap;

  /// The note's `mind_map` at [PendingSave.baseVersion]: a retry sends
  /// [mindMap] only when it differs from this. Null when the note had none.
  final Map<String, Object?>? baseMindMap;

  /// Two uses, by the entry's kind:
  ///
  /// - A save of a real note (a held or queued save): the note's body at
  ///   [PendingSave.baseVersion]. A non-daily retry that meets a
  ///   `version_conflict` merges against it (Spec #7 Req 34a). Null when not
  ///   known (a daily note's save).
  /// - A queued `virtual-today:` create (it has no base version): the text
  ///   an earlier add of the day created the daily note with, or may have
  ///   (an add that timed out after it was sent, or a first Today edit
  ///   created after its vault was left, D20). A retry, also after a
  ///   restore, whose `daily_note_exists` note ends with it resolves as that
  ///   add instead of adding the text twice. Null when no add was sent.
  final String? baseText;

  /// The note's title at [PendingSave.baseVersion], null when not known. A
  /// merged retry may send [sendTitle] only when the server's title is
  /// [sendTitle] or this one (a rename elsewhere is never undone).
  final String? baseTitle;

  /// The title the retry sends (null: unchanged).
  final String? sendTitle;

  /// Set when a retry reached the server but failed for another reason
  /// (a `version_conflict` that did not self-heal, or another error): the
  /// save no longer retries on its own, and the editor shows this status
  /// and [heldMessage] for the note. Null while it waits for the server.
  final SaveStatus? heldStatus;
  final String? heldMessage;

  QueuedSave _copyWith({
    PendingSave? save,
    String? sendTitle,
    bool clearHeld = false,
    SaveStatus? heldStatus,
    String? heldMessage,
    (String?,)? baseText,
    (String?,)? baseTitle,
    (Map<String, Object?>?,)? mindMap,
    (Map<String, Object?>?,)? baseMindMap,
  }) => QueuedSave(
    vault: vault,
    save: save ?? this.save,
    sendTitle: sendTitle ?? this.sendTitle,
    heldStatus: clearHeld ? null : (heldStatus ?? this.heldStatus),
    heldMessage: clearHeld ? null : (heldMessage ?? this.heldMessage),
    baseText: baseText == null ? this.baseText : baseText.$1,
    baseTitle: baseTitle == null ? this.baseTitle : baseTitle.$1,
    mindMap: mindMap == null ? this.mindMap : mindMap.$1,
    baseMindMap: baseMindMap == null ? this.baseMindMap : baseMindMap.$1,
  );
}

/// True when the `mind_map` JSON values [a] and [b] are deep-equal (Spec
/// #349 TD6): maps compare by their entries whatever the key order, lists
/// element by element in order, everything else with `==`. Two nulls are
/// equal.
bool viewStateEquals(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final key in a.keys) {
      if (!b.containsKey(key) || !viewStateEquals(a[key], b[key])) {
        return false;
      }
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!viewStateEquals(a[i], b[i])) return false;
    }
    return true;
  }
  if (a is Map || b is Map || a is List || b is List) return false;
  return a == b;
}

/// Every hosted vault's queued saves, oldest first. Kept across vault
/// switches; each entry names its vault.
///
/// With a [store] (the Mobile app, D10) every state change is written
/// through to it, [restore] loads it, and photos queue beside the text
/// entries. With none (desktop) it is memory only, as before.
class PendingSaveQueue extends StateNotifier<List<QueuedSave>> {
  PendingSaveQueue({this.store}) : super(const []);

  /// The durable store this queue writes through to; null on desktop.
  final UnsentStore? store;

  /// The store writes asked for and not landed yet (failures swallowed).
  final Set<Future<void>> _writes = {};

  List<UnsentPhoto> _photos = const [];
  final Set<void Function()> _photoListeners = {};

  /// Loads the store's entries, write-ahead drafts (as entries) and photos
  /// into the queue (D10 (2)): `main()`'s mobile arm awaits it before
  /// `runApp`. A restored `virtual-today:` entry is retried like any other.
  /// Nothing without a store.
  ///
  /// A draft of a note that is queued already (or was restored before)
  /// adds nothing; the queued entry keeps its text and held state. Every
  /// draft that became an entry is written as one and dropped from the
  /// store's drafts. Restoring twice adds nothing the first did not.
  Future<void> restore() async {
    final s = store;
    if (s == null) return;
    final loaded = await s.load();
    if (!mounted) return;
    final next = [...state];
    bool queued(QueuedSave q) =>
        next.any((e) => e.vault == q.vault && e.save.noteId == q.save.noteId);
    for (final e in loaded.entries) {
      if (!queued(e)) next.add(e);
    }
    final fromDrafts = <String>{};
    for (final d in loaded.drafts) {
      if (queued(d)) continue;
      next.add(d);
      fromDrafts.add(d.vault.serverId);
    }
    if (next.length != state.length) {
      // What the store holds is not written back; only the servers that
      // gained entries from drafts are.
      state = next;
    }
    for (final serverId in fromDrafts) {
      _track(s.writeEntries(serverId, _entriesOfServer(next, serverId)));
    }
    for (final d in loaded.drafts) {
      _track(s.removeDraft(d.vault, d.save.noteId));
    }
    final photos = [..._photos];
    for (final ph in loaded.photos) {
      if (!photos.any((x) => x.bytesPath == ph.bytesPath)) photos.add(ph);
    }
    if (photos.length != _photos.length) _setPhotos(photos);
  }

  /// Removes saved server [serverId]'s queued entries, drafts, photo records
  /// and bytes files (A7's Remove server). Other servers' items stay.
  Future<void> removeServer(String serverId) async {
    final kept = [
      for (final q in state)
        if (q.vault.serverId != serverId) q,
    ];
    if (kept.length != state.length) state = kept;
    final photos = [
      for (final ph in _photos)
        if (ph.vault.serverId != serverId) ph,
    ];
    if (photos.length != _photos.length) _setPhotos(photos);
    final s = store;
    if (s == null) return;
    await _track(s.removeServer(serverId));
  }

  /// The queued photos, oldest first.
  List<UnsentPhoto> get photos => _photos;

  /// Calls [listener] whenever [photos] changes; returns its removal.
  void Function() addPhotosListener(void Function() listener) {
    _photoListeners.add(listener);
    return () => _photoListeners.remove(listener);
  }

  void _setPhotos(List<UnsentPhoto> next) {
    _photos = List.unmodifiable(next);
    for (final l in [..._photoListeners]) {
      l();
    }
  }

  /// Queues a photo for [vault]: its bytes file and record are written to
  /// the store before this completes (Req 52). A queue with no store
  /// (desktop) holds no photos and throws a [StateError].
  Future<UnsentPhoto> putPhoto({
    required HostedVaultRef vault,
    required String name,
    required String sha256,
    required Uint8List bytes,
  }) async {
    final s = store;
    if (s == null) throw StateError('a queue with no store holds no photos');
    final photo = await s.addPhoto(
      vault: vault,
      name: name,
      sha256: sha256,
      bytes: bytes,
    );
    if (mounted) _setPhotos([..._photos, photo]);
    return photo;
  }

  /// Drops queued [photo], its record and its bytes file.
  Future<void> removePhoto(UnsentPhoto photo) async {
    final photos = [
      for (final ph in _photos)
        if (ph.bytesPath != photo.bytesPath) ph,
    ];
    if (photos.length != _photos.length) _setPhotos(photos);
    final s = store;
    if (s == null) return;
    await _track(s.removePhoto(photo));
  }

  /// Completes once every store write asked for so far has landed.
  Future<void> flush() async {
    final s = store;
    if (s == null) return;
    await Future.wait([..._writes]);
    await s.flush();
  }

  /// Tracks store write [write] for [flush]; the returned future completes
  /// with its outcome.
  Future<void> _track(Future<void> write) {
    final settled = write.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _writes.add(settled);
    unawaited(settled.whenComplete(() => _writes.remove(settled)));
    return write;
  }

  /// The entries of saved server [serverId] in [entries], in order.
  static List<QueuedSave> _entriesOfServer(
    List<QueuedSave> entries,
    String serverId,
  ) => [
    for (final q in entries)
      if (q.vault.serverId == serverId) q,
  ];

  /// Makes [next] the queue. With a store, each saved server whose entries
  /// changed is written through first (one write per server, D10 (1)); a
  /// write that fails leaves the queue in memory as it is.
  void _commit(List<QueuedSave> next) {
    final s = store;
    if (s != null) {
      final old = state;
      final servers = <String>{
        for (final q in old) q.vault.serverId,
        for (final q in next) q.vault.serverId,
      };
      for (final serverId in servers) {
        final before = _entriesOfServer(old, serverId);
        final after = _entriesOfServer(next, serverId);
        var same = before.length == after.length;
        for (var i = 0; same && i < before.length; i++) {
          same = identical(before[i], after[i]);
        }
        if (!same) unawaited(_track(s.writeEntries(serverId, after)));
      }
    }
    state = next;
  }

  @override
  void dispose() {
    _photoListeners.clear();
    super.dispose();
  }

  /// The queued save of [noteId] in [vault], or null.
  QueuedSave? entryFor(VaultRef vault, String noteId) {
    for (final q in state) {
      if (q.vault == vault && q.save.noteId == noteId) return q;
    }
    return null;
  }

  /// The queued saves of [vault], oldest first.
  List<QueuedSave> entriesOf(VaultRef vault) => [
    for (final q in state)
      if (q.vault == vault) q,
  ];

  /// Queues [text] for [noteId] in [vault], or, when it is already queued,
  /// replaces its text, title, base version, [baseText] and [baseTitle]
  /// (the body and title at [baseVersion], see [QueuedSave.baseText] and
  /// [QueuedSave.baseTitle]), [mindMap] and [baseMindMap] (see
  /// [QueuedSave.mindMap]) and keeps its place and
  /// since-time (the first failure's). A held entry waits for the server
  /// again.
  void put({
    required HostedVaultRef vault,
    required String noteId,
    required String title,
    required String text,
    required int? baseVersion,
    required DateTime now,
    required String serverName,
    String? sendTitle,
    String? baseText,
    String? baseTitle,
    Map<String, Object?>? mindMap,
    Map<String, Object?>? baseMindMap,
  }) {
    final existing = entryFor(vault, noteId);
    if (existing != null) {
      _replace(
        existing,
        existing._copyWith(
          save: existing.save._copyWith(
            title: title,
            text: text,
            baseVersion: baseVersion,
          ),
          sendTitle: sendTitle,
          clearHeld: true,
          baseText: (baseText,),
          baseTitle: (baseTitle,),
          mindMap: (mindMap,),
          baseMindMap: (baseMindMap,),
        ),
      );
      return;
    }
    _commit([
      ...state,
      QueuedSave(
        vault: vault,
        sendTitle: sendTitle,
        baseText: baseText,
        baseTitle: baseTitle,
        mindMap: mindMap,
        baseMindMap: baseMindMap,
        save: PendingSave(
          noteId: noteId,
          title: title,
          text: text,
          baseVersion: baseVersion,
          since: now,
          serverName: serverName,
        ),
      ),
    ]);
  }

  /// Replaces the queued text (and title, and the `mind_map` when
  /// [mindMap] is given: its `.$1`, null for none) of [noteId] in [vault];
  /// nothing when it is not queued.
  void updateText(
    VaultRef vault,
    String noteId,
    String text, {
    String? title,
    String? sendTitle,
    (Map<String, Object?>?,)? mindMap,
  }) {
    final q = entryFor(vault, noteId);
    if (q == null) return;
    if (q.save.text == text &&
        (title == null || q.save.title == title) &&
        (sendTitle == null || q.sendTitle == sendTitle) &&
        (mindMap == null || viewStateEquals(q.mindMap, mindMap.$1))) {
      return;
    }
    _replace(
      q,
      q._copyWith(
        save: q.save._copyWith(text: text, title: title),
        sendTitle: sendTitle,
        mindMap: mindMap,
      ),
    );
  }

  /// Queued save [noteId] of [vault] with no `mind_map` and no base one
  /// (one an older build queued) takes [stored], the note's stored
  /// `mind_map`, as both: its retry then sends none until the view state
  /// changes. Nothing when it is not queued, when either map is set or when
  /// [stored] is null.
  void adoptStoredMindMap(
    VaultRef vault,
    String noteId,
    Map<String, Object?>? stored,
  ) {
    final q = entryFor(vault, noteId);
    if (q == null || stored == null) return;
    if (q.mindMap != null || q.baseMindMap != null) return;
    _replace(q, q._copyWith(mindMap: (stored,), baseMindMap: (stored,)));
  }

  /// A retry of [noteId] saved its text at [version] (the body [baseText]
  /// and title [baseTitle] it stored there, null when the title is not
  /// known), but the text changed while it was in flight: the newer text
  /// stays queued on [version], with [baseText] and [baseTitle] as its
  /// base, and [baseMindMap]'s `.$1` as its base `mind_map` when given (the
  /// entry's stays otherwise).
  void rebase(
    VaultRef vault,
    String noteId,
    int version, {
    required String baseText,
    String? baseTitle,
    (Map<String, Object?>?,)? baseMindMap,
  }) {
    final q = entryFor(vault, noteId);
    if (q == null) return;
    _replace(
      q,
      q._copyWith(
        save: q.save._copyWith(baseVersion: version),
        baseText: (baseText,),
        baseTitle: (baseTitle,),
        baseMindMap: baseMindMap,
      ),
    );
  }

  /// A retry of [noteId] reached the server and failed with [status] and
  /// [message]: it stops retrying on its own (see [QueuedSave.heldStatus]).
  void hold(VaultRef vault, String noteId, SaveStatus status, String message) {
    final q = entryFor(vault, noteId);
    if (q == null) return;
    _replace(q, q._copyWith(heldStatus: status, heldMessage: message));
  }

  /// A held save of [noteId] in [vault] waits for the server again (its next
  /// send couldn't reach it): the label shows and the next recovery retries
  /// it. Nothing when it is not queued or not held.
  void release(VaultRef vault, String noteId) {
    final q = entryFor(vault, noteId);
    if (q == null || q.heldStatus == null) return;
    _replace(q, q._copyWith(clearHeld: true));
  }

  /// Removes [noteId] from [vault]'s queue.
  void remove(VaultRef vault, String noteId) {
    final q = entryFor(vault, noteId);
    if (q == null) return;
    _commit([
      for (final e in state)
        if (!identical(e, q)) e,
    ]);
  }

  void _replace(QueuedSave old, QueuedSave next) {
    _commit([for (final e in state) identical(e, old) ? next : e]);
  }
}

/// Every hosted vault's queued saves (see [PendingSaveQueue]).
final pendingSaveQueueProvider =
    StateNotifierProvider<PendingSaveQueue, List<QueuedSave>>(
      (ref) => PendingSaveQueue(),
    );

/// The open note's edits the server has not confirmed yet (D10
/// write-ahead): what `EditorController.unconfirmedSave` reports and the
/// journal saves as a draft. [noteId] is a virtual Today tab's id for a
/// first edit of the day ([baseVersion] then null).
class UnconfirmedSave {
  const UnconfirmedSave({
    required this.vault,
    required this.noteId,
    required this.title,
    required this.text,
    required this.baseVersion,
    this.baseText,
    this.baseTitle,
    this.mindMap,
    this.baseMindMap,
  });

  final HostedVaultRef vault;
  final String noteId;
  final String title;
  final String text;
  final int? baseVersion;
  final String? baseText;
  final String? baseTitle;

  /// The editor's `mind_map` (null when the note has none).
  final Map<String, Object?>? mindMap;

  /// The `mind_map` at [baseVersion] (null when the note had none).
  final Map<String, Object?>? baseMindMap;
}

/// A saved server's unsent items: queued text [edits] and queued [photos],
/// over all its vaults (ruling C4).
class UnsentCounts {
  const UnsentCounts({required this.edits, required this.photos});

  final int edits;
  final int photos;

  /// [edits] plus [photos]: the vault chip's badge.
  int get total => edits + photos;

  @override
  bool operator ==(Object other) =>
      other is UnsentCounts && other.edits == edits && other.photos == photos;

  @override
  int get hashCode => Object.hash(edits, photos);

  @override
  String toString() => 'UnsentCounts(edits: $edits, photos: $photos)';
}

/// The queue's photos ([PendingSaveQueue.photos]), oldest first; follows
/// every change.
final unsentPhotosProvider = Provider<List<UnsentPhoto>>((ref) {
  final queue = ref.watch(pendingSaveQueueProvider.notifier);
  ref.onDispose(queue.addPhotosListener(ref.invalidateSelf));
  return queue.photos;
});

/// The unsent items queued for saved server `serverId`, across all its
/// vaults: held entries count, write-ahead drafts do not.
final unsentCountsProvider = Provider.family<UnsentCounts, String>((
  ref,
  serverId,
) {
  var edits = 0;
  for (final q in ref.watch(pendingSaveQueueProvider)) {
    if (q.vault.serverId == serverId) edits++;
  }
  var photos = 0;
  for (final ph in ref.watch(unsentPhotosProvider)) {
    if (ph.vault.serverId == serverId) photos++;
  }
  return UnsentCounts(edits: edits, photos: photos);
});

/// The hosted editor's pending-save queue (#102): every queued note of the
/// open vault, oldest first. Empty on a local vault.
final pendingSavesProvider = Provider<List<PendingSave>>((ref) {
  final vault = ref.watch(currentVaultProvider);
  if (vault is! HostedVaultRef) return const [];
  return [
    for (final q in ref.watch(pendingSaveQueueProvider))
      if (q.vault == vault) q.save,
  ];
});

/// True while note [noteId] (a virtual Today tab's id for its queued create)
/// of the open vault has a queued save: its tab shows "not saved yet".
final notePendingSaveProvider = Provider.family<bool, String>(
  (ref, noteId) =>
      ref.watch(pendingSavesProvider).any((p) => p.noteId == noteId),
);

/// The editor label for a save queued until [serverName] answers (Req 50,
/// L16; also after a `401`).
String pendingSaveLabel(String serverName) =>
    'not saved yet · will save when $serverName is back';

/// The editor label of note [noteId] in the open vault: [pendingSaveLabel]
/// while its save waits for the server, null otherwise (also while the
/// queued save is held, see [QueuedSave.heldStatus]).
final pendingSaveLabelProvider = Provider.family<String?, String>((
  ref,
  noteId,
) {
  final vault = ref.watch(currentVaultProvider);
  if (vault is! HostedVaultRef) return null;
  for (final q in ref.watch(pendingSaveQueueProvider)) {
    if (q.vault == vault && q.save.noteId == noteId) {
      return q.heldStatus == null ? pendingSaveLabel(q.save.serverName) : null;
    }
  }
  return null;
});
