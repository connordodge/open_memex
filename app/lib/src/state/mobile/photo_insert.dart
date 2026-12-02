// WI #265 (B8, Spec #248 Req 51, 52, 52a, rulings D10, D11, D19): adding
// picked photos to the open note: prepare, name, content-address, queue
// durably, insert the reference lines at the caret, then start each upload.
// Also the note -> photo association the photo strip and the save pill's
// photo suffix read (a queued `UnsentPhoto` names no note).
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/widgets.dart'
    show TextEditingController, TextEditingValue, TextSelection;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../editor/attachment_insert.dart';
import '../../editor/attachment_ref.dart';
import '../clock.dart';
import '../editor_controller.dart';
import '../pending_saves.dart';
import '../settings.dart';
import '../tabs_state.dart' show VirtualTodayTab;
import '../vault_access_state.dart';
import '../vault_state.dart';
import 'prepare_photo.dart';
import 'unsent_retry.dart';
import 'unsent_store.dart';

/// Names photos `IMG-<yyyyMMdd-HHmmss>[-<n>].jpg` (Req 51) from the local
/// time of [clock] at insertion: the first photo of a second has no
/// suffix, the next ones in that second `-2`, `-3`, ...
class PhotoNamer {
  PhotoNamer(this.clock);

  final AppClock clock;

  /// The `yyyyMMdd-HHmmss` of the last name given, and how many names that
  /// second has had.
  String? _second;
  int _count = 0;

  /// The next photo's name.
  String next() {
    final t = clock.now().toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    final second =
        '${t.year.toString().padLeft(4, '0')}${two(t.month)}${two(t.day)}-'
        '${two(t.hour)}${two(t.minute)}${two(t.second)}';
    if (second == _second) {
      _count++;
    } else {
      _second = second;
      _count = 1;
    }
    return _count == 1 ? 'IMG-$second.jpg' : 'IMG-$second-$_count.jpg';
  }
}

/// The app's photo namer (one per app, so names in one second never repeat
/// across actions).
final photoNamerProvider = Provider<PhotoNamer>(
  (ref) => PhotoNamer(ref.watch(clockProvider)),
);

/// A photo of note [noteId] of [vault]: the queued [photo] and, for one
/// added this session, its prepared [bytes] (kept in memory, so its
/// thumbnail still shows once the upload removed the bytes file). Null for
/// a photo the queue restored after a relaunch: its thumbnail reads the
/// store's bytes file ([queuedPhotoBytesProvider]).
@immutable
class NotePhoto {
  const NotePhoto({
    required this.vault,
    required this.noteId,
    required this.photo,
    this.bytes,
  });

  final HostedVaultRef vault;
  final String noteId;
  final UnsentPhoto photo;
  final Uint8List? bytes;

  /// Whether this photo belongs to note [noteId] of [vault].
  bool of(HostedVaultRef vault, String noteId) =>
      this.vault == vault && this.noteId == noteId;
}

/// The photos added to notes this session, oldest first (queued, plus
/// those uploaded since). Adding photos to a note forgets the uploaded
/// photos of every other note.
class NotePhotos extends StateNotifier<List<NotePhoto>> {
  NotePhotos() : super(const []);

  /// Adds [added] (all of one note), forgetting the photos of other notes
  /// that are no longer in [queued] (bytes file paths of queued photos).
  void add(List<NotePhoto> added, {required Set<String> queued}) {
    if (added.isEmpty) return;
    final first = added.first;
    state = List.unmodifiable([
      for (final p in state)
        if (p.of(first.vault, first.noteId) ||
            queued.contains(p.photo.bytesPath))
          p,
      ...added,
    ]);
  }

  /// The virtual Today note of [date] in [vault] became Daily note
  /// [noteId] (D9; review r3 F4): the photos added to the virtual note are
  /// that Daily note's from now on, in the same order. The resolve can land
  /// after the add returned (the inserted line is often the first edit,
  /// whose create resolves a debounce and a round trip later, or once the
  /// server is back).
  void virtualTodayResolved(
    HostedVaultRef vault, {
    required String date,
    required String noteId,
  }) {
    bool moves(NotePhoto p) =>
        p.vault == vault && VirtualTodayTab.dateOf(p.noteId) == date;
    if (!state.any(moves)) return;
    state = List.unmodifiable([
      for (final p in state)
        if (moves(p))
          NotePhoto(
            vault: p.vault,
            noteId: noteId,
            photo: p.photo,
            bytes: p.bytes,
          )
        else
          p,
    ]);
  }
}

/// The Mobile app's [NotePhotos].
final notePhotosProvider = StateNotifierProvider<NotePhotos, List<NotePhoto>>(
  (ref) => NotePhotos(),
);

/// The virtual Today seam's photo arm (D9, review r3 F4): the virtual Today
/// note of [date] in the open hosted vault became Daily note [noteId], so
/// the photos added to it are that note's ([NotePhotos.virtualTodayResolved]).
/// [read] reads a provider (a `Ref`'s or a `WidgetRef`'s `read`).
void photosVirtualTodayResolved(
  T Function<T>(ProviderListenable<T> provider) read, {
  required String date,
  required String noteId,
}) {
  final vault = read(currentVaultProvider);
  if (vault is! HostedVaultRef) return;
  read(notePhotosProvider.notifier)
      .virtualTodayResolved(vault, date: date, noteId: noteId);
}

/// The content directory `objects/<h2>/<sha>/` queued [photo] uploads to:
/// a note whose text names it references the photo.
String _contentDir(UnsentPhoto photo) {
  final sha = photo.sha256;
  final h2 = sha.length >= 2 ? sha.substring(0, 2) : sha;
  return 'objects/$h2/$sha/';
}

/// The photos of note `noteId` of `vault`, oldest first (Req 52a):
///
/// - first the queued photos the queue restored after a relaunch (added to
///   no note this session) that the note's text references, while the
///   editor holds the note (a queued `UnsentPhoto` names no note, so its
///   note is the one whose text names its content address); each leaves
///   once it uploaded;
/// - then the photos added to the note this session ([notePhotosProvider]),
///   queued or uploaded since.
final notePhotosOfProvider =
    Provider.family<List<NotePhoto>, ({HostedVaultRef vault, String noteId})>((
      ref,
      key,
    ) {
      final session = ref.watch(notePhotosProvider);
      final added = [
        for (final p in session)
          if (p.of(key.vault, key.noteId)) p,
      ];
      final text = ref.watch(
        editorControllerProvider.select((s) => s.contentMd),
      );
      if (ref.read(editorControllerProvider.notifier).activeNoteId !=
          key.noteId) {
        return added;
      }
      final known = {for (final p in session) p.photo.bytesPath};
      final restored = [
        for (final p in ref.watch(unsentPhotosProvider))
          if (p.vault == key.vault &&
              !known.contains(p.bytesPath) &&
              text.contains(_contentDir(p)))
            NotePhoto(vault: key.vault, noteId: key.noteId, photo: p),
      ];
      if (restored.isEmpty) return added;
      return [...restored, ...added];
    });

/// The bytes of the queued photo whose bytes file is `bytesPath`, read
/// from the durable store (the thumbnail of a restored photo); null when
/// it is no longer queued or its file is gone.
final queuedPhotoBytesProvider = FutureProvider.autoDispose
    .family<Uint8List?, String>((ref, bytesPath) async {
      final queue = ref.read(pendingSaveQueueProvider.notifier);
      for (final p in queue.photos) {
        if (p.bytesPath == bytesPath) return queue.store?.readPhotoBytes(p);
      }
      return null;
    });

/// The photos of note [noteId] of the open vault ([notePhotosOfProvider]),
/// oldest first; none when the open vault is not hosted.
final openNotePhotosProvider = Provider.family<List<NotePhoto>, String>((
  ref,
  noteId,
) {
  final vault = ref.watch(currentVaultProvider);
  if (vault is! HostedVaultRef) return const [];
  return ref.watch(notePhotosOfProvider((vault: vault, noteId: noteId)));
});

/// The save pill's photo suffix for note [noteId] (A4.4, AC8): " · 1 photo"
/// or " · `<n>` photos" for the note's photos still queued (held ones too:
/// they are not on the server yet), '' when none.
String photoPillSuffix(Ref ref, String noteId) {
  final queued = {for (final p in ref.watch(unsentPhotosProvider)) p.bytesPath};
  var n = 0;
  for (final p in ref.watch(openNotePhotosProvider(noteId))) {
    if (queued.contains(p.photo.bytesPath)) n++;
  }
  if (n == 0) return '';
  return n == 1 ? ' · 1 photo' : ' · $n photos';
}

/// The held mark of a photo (pack 255).
const photoHeldLabel = "Couldn't upload";

/// The name of saved server [serverId] (its id when it is not saved).
final savedServerNameProvider = Provider.family<String, String>((
  ref,
  serverId,
) {
  for (final s in ref.watch(settingsProvider).savedServers) {
    if (s.id == serverId) return s.name;
  }
  return serverId;
});

/// The mark of a queued photo of server [serverName] in [state] (pack
/// 255): "Waiting for `<server>`", "Couldn't upload", or null once uploaded
/// (no state).
String? photoStatusLabel(UnsentPhotoState? state, String serverName) =>
    switch (state) {
      null => null,
      UnsentPhotoState.waiting => 'Waiting for $serverName',
      UnsentPhotoState.held => photoHeldLabel,
    };

/// Whether an insert into an editor field still lands in its note (review
/// r1 F4, F6): the field's editor can move to another note, or go (Done,
/// Back), while the photos are prepared and queued.
@immutable
class PhotoInsertCheck {
  const PhotoInsertCheck({required this.holds, required this.took});

  /// The Mobile editor's check for note [noteId]: the editor still holds
  /// the note, and after the write its note text has every line (the
  /// field's listener passes a write on at once, D19; a write to a field
  /// that went reaches no note).
  ///
  /// A virtual Today note ([VirtualTodayTab]) that became its Daily note
  /// under the editor meanwhile (D9: its first edit's create resolved) is
  /// the same note going on in the same field (review r2 F3): from then on
  /// the check holds that Daily note, and the photos are that note's.
  factory PhotoInsertCheck.editor(Ref ref, String noteId) {
    final held = _HeldNote(noteId);
    bool holds() {
      final active = ref.read(editorControllerProvider.notifier).activeNoteId;
      if (active == null) return false;
      if (active == held.id) return true;
      final date = VirtualTodayTab.dateOf(held.id);
      if (date == null || VirtualTodayTab.dateOf(active) != null) return false;
      // A Daily note's title is its date.
      if (ref.read(editorControllerProvider).title != date) return false;
      held.id = active;
      return true;
    }

    return _EditorCheck(
      held,
      holds: holds,
      took: (lines) {
        final text = ref.read(editorControllerProvider).contentMd;
        return lines.every(text.contains);
      },
    );
  }

  /// Whether the editor still holds the note: asked before the photos are
  /// queued and again before the write.
  final bool Function() holds;

  /// Whether the note took [lines]: asked after the write.
  final bool Function(List<String> lines) took;
}

/// The note a [PhotoInsertCheck.editor] holds: the note the add started
/// for, or the Daily note a virtual Today note became.
class _HeldNote {
  _HeldNote(this.id);

  String id;
}

/// [PhotoInsertCheck.editor]: also names the note it holds ([held]).
@immutable
class _EditorCheck extends PhotoInsertCheck {
  const _EditorCheck(this.held, {required super.holds, required super.took});

  final _HeldNote held;
}

/// Adds picked photos to a note of the open hosted vault.
class PhotoInsert {
  PhotoInsert(this.ref);

  final Ref ref;

  /// Adds [picked] (picked image bytes, in pick order) to note [noteId],
  /// whose editor field is [controller]:
  ///
  /// - every photo is prepared (`preparePhoto`; one that does not decode
  ///   is skipped) before any is queued;
  /// - each is then named ([photoNamerProvider]), content-addressed
  ///   (`attachmentContentHash` of the prepared bytes) and put in the
  ///   durable unsent queue (its record and bytes file written) before its
  ///   upload starts (Req 52); when the store cannot take one, it and the
  ///   photos after it are dropped and those queued before it go on;
  /// - one line per queued photo, `attachmentMarkdown(name, hash)`, goes
  ///   after the caret's line by `planAttachmentInsert` (R12), in pick
  ///   order, in one write of [controller]'s value (text and selection,
  ///   D19);
  /// - then each upload starts (`UnsentRetry.uploadQueuedPhoto`).
  ///
  /// The open vault must still be the one it started in, and [check], when
  /// given, must still hold, before anything is queued and before the
  /// write; after the write [check] must find the lines in the note. When
  /// one fails nothing is inserted: the photos queued are dropped again
  /// (record and bytes file) and none uploads.
  ///
  /// Completes once the lines are inserted, never waiting for an upload.
  /// Returns the queued photos, in pick order; none when the open vault is
  /// not hosted or nothing was inserted.
  Future<List<UnsentPhoto>> addPhotos({
    required String noteId,
    required TextEditingController controller,
    required List<Uint8List> picked,
    PhotoInsertCheck? check,
  }) async {
    if (picked.isEmpty) return const [];
    final vault = ref.read(currentVaultProvider);
    if (vault is! HostedVaultRef) return const [];
    final queue = ref.read(pendingSaveQueueProvider.notifier);
    if (queue.store == null) return const [];
    bool holds() =>
        ref.read(currentVaultProvider) == vault && (check?.holds() ?? true);

    final prepared = <Uint8List>[];
    for (final source in picked) {
      final bytes = await preparePhoto(source);
      if (bytes != null) prepared.add(bytes);
    }
    if (prepared.isEmpty || !holds()) return const [];

    final namer = ref.read(photoNamerProvider);
    final added = <(UnsentPhoto, Uint8List)>[];
    for (final bytes in prepared) {
      final UnsentPhoto photo;
      try {
        photo = await queue.putPhoto(
          vault: vault,
          name: namer.next(),
          sha256: attachmentContentHash(bytes),
          bytes: bytes,
        );
      } on Object {
        // The store cannot take it (disk full, an I/O error): it and the
        // photos after it are not queued; those queued before it go in.
        break;
      }
      added.add((photo, bytes));
    }
    if (added.isEmpty) return const [];
    final photos = [for (final (photo, _) in added) photo];
    final lines = [
      for (final p in photos) attachmentMarkdown(p.name, p.sha256),
    ];

    if (!holds() || !_write(controller, lines, check)) {
      // No note took the lines: nothing references the photos, so they
      // leave the queue before any upload.
      for (final p in photos) {
        unawaited(queue.removePhoto(p).catchError((Object _) {}));
      }
      return const [];
    }
    // The note the lines went into: a virtual Today note may have become
    // its Daily note meanwhile ([PhotoInsertCheck.editor]).
    final into = check is _EditorCheck ? check.held.id : noteId;
    ref
        .read(notePhotosProvider.notifier)
        .add(
          [
            for (final (photo, bytes) in added)
              NotePhoto(vault: vault, noteId: into, photo: photo, bytes: bytes),
          ],
          queued: {for (final p in queue.photos) p.bytesPath},
        );

    final access = ref.read(vaultAccessProvider);
    if (access != null) {
      final retry = ref.read(unsentRetryProvider);
      for (final p in photos) {
        // Not reached, or held: it stays queued and the next retry pass
        // sends it.
        unawaited(
          retry
              .uploadQueuedPhoto(p, access.attachments)
              .then<void>((_) {}, onError: (Object _) {}),
        );
      }
    }
    return photos;
  }

  /// Writes [lines] into [controller] ([_insert]); whether its note took
  /// them ([check]). A field that went may refuse the write (a debug
  /// build's disposed check): not taken.
  bool _write(
    TextEditingController controller,
    List<String> lines,
    PhotoInsertCheck? check,
  ) {
    try {
      _insert(controller, lines);
    } on Object {
      return false;
    }
    return check?.took(lines) ?? true;
  }

  /// Writes [lines] after the caret's line of [controller]'s text (the end
  /// of the person section with no caret), in one value write (D19). A
  /// group that ends the person section is followed by a line break, the
  /// caret on the new empty line, so the live-preview editor shows its
  /// pictures at once (Spec #299 rulings D18, D18a); elsewhere the caret
  /// goes where `planAttachmentInsert` puts it.
  void _insert(TextEditingController controller, List<String> lines) {
    final value = controller.value;
    final text = value.text;
    final selection = value.selection;
    int? anchor;
    if (selection.isValid) {
      final at = selection.end.clamp(0, text.length);
      anchor = '\n'.allMatches(text.substring(0, at)).length;
    }
    final plan = planAttachmentInsert(
      body: text,
      anchorLine: anchor,
      lines: lines,
      daily: false,
    );
    var next = text.replaceRange(plan.start, plan.end, plan.replacement);
    var caret = plan.caret;
    if (plan.start + plan.replacement.length == next.length) {
      next = '$next\n';
      caret = next.length;
    }
    controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: caret),
    );
  }
}

/// The Mobile app's [PhotoInsert].
final photoInsertProvider = Provider<PhotoInsert>((ref) => PhotoInsert(ref));
