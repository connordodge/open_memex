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
import '../pending_saves.dart';
import '../settings.dart';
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

/// A photo added to note [noteId] of [vault] this session: the queued
/// [photo] and its prepared [bytes] (kept in memory, so its thumbnail still
/// shows once the upload removed the bytes file).
@immutable
class NotePhoto {
  const NotePhoto({
    required this.vault,
    required this.noteId,
    required this.photo,
    required this.bytes,
  });

  final HostedVaultRef vault;
  final String noteId;
  final UnsentPhoto photo;
  final Uint8List bytes;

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
}

/// The Mobile app's [NotePhotos].
final notePhotosProvider = StateNotifierProvider<NotePhotos, List<NotePhoto>>(
  (ref) => NotePhotos(),
);

/// The photos added to note [noteId] of the open vault this session,
/// oldest first; none when the open vault is not hosted.
final openNotePhotosProvider = Provider.family<List<NotePhoto>, String>((
  ref,
  noteId,
) {
  final vault = ref.watch(currentVaultProvider);
  if (vault is! HostedVaultRef) return const [];
  return [
    for (final p in ref.watch(notePhotosProvider))
      if (p.of(vault, noteId)) p,
  ];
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

/// Adds picked photos to a note of the open hosted vault.
class PhotoInsert {
  PhotoInsert(this.ref);

  final Ref ref;

  /// Adds [picked] (picked image bytes, in pick order) to note [noteId],
  /// whose editor field is [controller]:
  ///
  /// - each photo is prepared (`preparePhoto`; one that does not decode is
  ///   skipped), named ([photoNamerProvider]) and content-addressed
  ///   (`attachmentContentHash` of the prepared bytes);
  /// - each enters the durable unsent queue (its record and bytes file
  ///   written) before its upload starts (Req 52);
  /// - one line per photo, `attachmentMarkdown(name, hash)`, goes after the
  ///   caret's line by `planAttachmentInsert` (R12), in pick order, in one
  ///   write of [controller]'s value (text and selection, D19);
  /// - then each upload starts (`UnsentRetry.uploadQueuedPhoto`).
  ///
  /// Completes once the lines are inserted, never waiting for an upload.
  /// Returns the queued photos, in pick order; none when the open vault is
  /// not hosted.
  Future<List<UnsentPhoto>> addPhotos({
    required String noteId,
    required TextEditingController controller,
    required List<Uint8List> picked,
  }) async {
    if (picked.isEmpty) return const [];
    final vault = ref.read(currentVaultProvider);
    if (vault is! HostedVaultRef) return const [];
    final queue = ref.read(pendingSaveQueueProvider.notifier);
    if (queue.store == null) return const [];
    final namer = ref.read(photoNamerProvider);

    final added = <NotePhoto>[];
    for (final source in picked) {
      final bytes = await preparePhoto(source);
      if (bytes == null) continue;
      final photo = await queue.putPhoto(
        vault: vault,
        name: namer.next(),
        sha256: attachmentContentHash(bytes),
        bytes: bytes,
      );
      added.add(
        NotePhoto(vault: vault, noteId: noteId, photo: photo, bytes: bytes),
      );
    }
    if (added.isEmpty) return const [];
    final photos = [for (final p in added) p.photo];
    ref
        .read(notePhotosProvider.notifier)
        .add(added, queued: {for (final p in queue.photos) p.bytesPath});

    _insert(controller, [
      for (final p in photos) attachmentMarkdown(p.name, p.sha256),
    ]);

    final access = ref.read(currentVaultProvider) == vault
        ? ref.read(vaultAccessProvider)
        : null;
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

  /// Writes [lines] after the caret's line of [controller]'s text (the end
  /// of the person section with no caret), in one value write (D19).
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
    controller.value = TextEditingValue(
      text: text.replaceRange(plan.start, plan.end, plan.replacement),
      selection: TextSelection.collapsed(offset: plan.caret),
    );
  }
}

/// The Mobile app's [PhotoInsert].
final photoInsertProvider = Provider<PhotoInsert>((ref) => PhotoInsert(ref));
