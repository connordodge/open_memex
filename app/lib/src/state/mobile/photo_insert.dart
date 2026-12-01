// WI #265 (B8, Spec #248 Req 51, 52, rulings D10, D11, D19): adding picked
// photos to the open note: prepare, name, content-address, queue durably,
// insert the reference lines at the caret, then start each upload.
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show TextEditingController;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../clock.dart';
import 'unsent_store.dart';

/// Names photos `IMG-<yyyyMMdd-HHmmss>[-<n>].jpg` (Req 51) from the local
/// time of [clock] at insertion: the first photo of a second has no
/// suffix, the next ones in that second `-2`, `-3`, ...
class PhotoNamer {
  PhotoNamer(this.clock);

  final AppClock clock;

  /// The next photo's name.
  String next() => '';
}

/// The app's photo namer (one per app, so names in one second never repeat
/// across actions).
final photoNamerProvider = Provider<PhotoNamer>(
  (ref) => PhotoNamer(ref.watch(clockProvider)),
);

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
  /// Returns the queued photos, in pick order.
  Future<List<UnsentPhoto>> addPhotos({
    required String noteId,
    required TextEditingController controller,
    required List<Uint8List> picked,
  }) async => const [];
}

/// The Mobile app's [PhotoInsert].
final photoInsertProvider = Provider<PhotoInsert>((ref) => PhotoInsert(ref));
