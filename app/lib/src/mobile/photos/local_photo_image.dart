// WI #265 (B8, Spec #248 Req 36 local copy, Req 52a; ruling Q1 image source,
// D6; pack 265 "Read view", pack 255 per-photo states): the read view's
// inline image source for queued photos. A reference to a photo still in
// the durable unsent queue renders from its local bytes, marked "Waiting
// for <server>" (or "Couldn't upload" when held), with no server request;
// once it uploaded, the same reference falls through to the hosted source.
// It reaches B3's read view only through `inlineImageSourceProvider`.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/attachments_state.dart';
import '../../state/mobile/inline_image_source.dart';
import '../../state/mobile/photo_insert.dart';
import '../../state/mobile/unsent_retry.dart';
import '../../state/mobile/unsent_store.dart';
import '../../state/pending_saves.dart';
import '../../state/vault_state.dart';
import '../../vault_access/attachments_access.dart';

/// The content address `objects/<h2>/<sha>/<name>` queued [photo] uploads
/// to (the decoded path its markdown line references).
String queuedPhotoPath(UnsentPhoto photo) {
  final sha = photo.sha256;
  final h2 = sha.length >= 2 ? sha.substring(0, 2) : sha;
  return 'objects/$h2/$sha/${photo.name}';
}

/// The Mobile app's `inlineImageSourceProvider`: [image] from the local
/// bytes of a queued photo of the open vault at its path, with its upload
/// mark as the status label; otherwise (no such photo, or uploaded) the
/// hosted source, as B3's default: the open vault's
/// `AttachmentsAccess.read`, no label.
InlineImageSource localPhotoImageSource(Ref ref, InlineImageRef image) {
  final attachments = ref.watch(attachmentsProvider);
  Future<AttachmentReadResult> hosted() async =>
      await attachments?.read(image.path) ??
      const AttachmentReadFailed(AttachmentLookupFailure.unsupported);

  final vault = ref.watch(currentVaultProvider);
  if (vault is! HostedVaultRef) return InlineImageSource(load: hosted);
  for (final photo in ref.watch(unsentPhotosProvider)) {
    if (photo.vault != vault || queuedPhotoPath(photo) != image.path) {
      continue;
    }
    final state = ref.watch(unsentPhotoStateProvider(photo.bytesPath));
    if (state == null) break;
    final store = ref.read(pendingSaveQueueProvider.notifier).store;
    return InlineImageSource(
      load: () async {
        final bytes = await store?.readPhotoBytes(photo);
        // Its bytes file is gone (uploaded meanwhile): the server has it.
        return bytes == null ? hosted() : AttachmentBytes(bytes);
      },
      statusLabel: photoStatusLabel(
        state,
        ref.watch(savedServerNameProvider(vault.serverId)),
      ),
    );
  }
  return InlineImageSource(load: hosted);
}
