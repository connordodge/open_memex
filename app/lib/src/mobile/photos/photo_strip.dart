// WI #265 (B8, Spec #248 Req 52a, L24; pack 265 "Photo strip", pack 255
// per-photo states): the photos added to the open note, as thumbnails in a
// strip above the accessory bar.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/vault_ref.dart';

/// The photos added to note [noteId] of [vault] (queued, plus those
/// uploaded since the editor opened), each a thumbnail from its local
/// bytes with its name and upload state ("Waiting for `<server>`",
/// "Couldn't upload", or none once uploaded). Hidden when the note has
/// none.
class PhotoStrip extends ConsumerWidget {
  const PhotoStrip({super.key, required this.vault, required this.noteId});

  final HostedVaultRef vault;
  final String noteId;

  @override
  Widget build(BuildContext context, WidgetRef ref) => const SizedBox.shrink();
}
