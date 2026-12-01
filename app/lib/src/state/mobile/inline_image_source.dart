// WI #260 (B3, ruling Q1 image source, D6): where the read view gets an
// inline image's bytes. Keyed by (note id, attachment path). The default
// reads through the hosted attachments route (`attachmentsProvider` →
// `AttachmentsAccess.read`); B8 overrides or extends it with a local copy
// source for queued photos.
import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../vault_access/attachments_access.dart';
import '../attachments_state.dart';

/// The key of an inline image: the note that shows it and the decoded
/// vault-relative path of the Attachment.
typedef InlineImageRef = ({String noteId, String path});

/// An inline image's source: [load] reads its bytes (each call reads
/// again: Retry), and [statusLabel], when set, is shown with the image
/// (B8: "Waiting for" and the server name).
@immutable
class InlineImageSource {
  const InlineImageSource({required this.load, this.statusLabel});

  final Future<AttachmentReadResult> Function() load;
  final String? statusLabel;
}

/// The source of the inline image [InlineImageRef]: by default the open
/// vault's `AttachmentsAccess.read` of its path (the hosted attachments
/// route with the access token on a hosted vault), with no status label;
/// with no open vault each load fails as `unsupported`.
final inlineImageSourceProvider =
    Provider.family<InlineImageSource, InlineImageRef>((ref, image) {
      final attachments = ref.watch(attachmentsProvider);
      return InlineImageSource(
        load: () async =>
            await attachments?.read(image.path) ??
            const AttachmentReadFailed(AttachmentLookupFailure.unsupported),
      );
    });
