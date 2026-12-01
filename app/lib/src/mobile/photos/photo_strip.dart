// WI #265 (B8, Spec #248 Req 52a, L24; pack 265 "Photo strip", pack 255
// per-photo states): the photos added to the open note, as thumbnails in a
// strip above the accessory bar.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/mobile/photo_insert.dart';
import '../../state/mobile/unsent_retry.dart';
import '../../state/vault_ref.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';

/// The strip item of photo [name] (pack 255 Keys).
Key mobilePhotoItemKey(String name) => Key('mobile-photo-$name');

/// The status mark of photo [name] in its strip item (pack 255 Keys).
Key mobilePhotoMarkKey(String name) => Key('mobile-photo-mark-$name');

/// The photos of note [noteId] of [vault] (`notePhotosOfProvider`: those
/// added this session, queued or uploaded since, and the queued ones
/// restored after a relaunch that the note references), each a thumbnail
/// from its local bytes with its name and upload state ("Waiting for `<server>`",
/// "Couldn't upload", or none once uploaded). Hidden when the note has
/// none.
///
/// Pack 265: full width, at least 72 high, `surface3`, a 1 px `line2` top
/// border drawn over it, pad [8,20,8,20], scrolling sideways, items 8
/// apart.
class PhotoStrip extends ConsumerWidget {
  const PhotoStrip({super.key, required this.vault, required this.noteId});

  final HostedVaultRef vault;
  final String noteId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final photos = ref.watch(
      notePhotosOfProvider((vault: vault, noteId: noteId)),
    );
    if (photos.isEmpty) return const SizedBox.shrink();
    final server = ref.watch(savedServerNameProvider(vault.serverId));
    return Container(
      constraints: const BoxConstraints(minHeight: 72),
      color: OmColors.surface3,
      foregroundDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: OmColors.line2)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < photos.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              _StripItem(photo: photos[i], server: server),
            ],
          ],
        ),
      ),
    );
  }
}

/// One strip item (pack 265): a 208x56 card (r10, `surface4`, `line2`
/// ring), the 56x56 thumbnail (cover) on the left, the file name and the
/// status line on the right. It grows in height with the text scale (the
/// name then wraps to 2 lines at most).
class _StripItem extends ConsumerWidget {
  const _StripItem({required this.photo, required this.server});

  final NotePhoto photo;
  final String server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = photo.photo.name;
    final state = ref.watch(unsentPhotoStateProvider(photo.photo.bytesPath));
    // A photo restored after a relaunch: its bytes from the store.
    final bytes =
        photo.bytes ??
        ref.watch(queuedPhotoBytesProvider(photo.photo.bytesPath)).valueOrNull;
    final label = photoStatusLabel(state, server);
    final scaled = MediaQuery.textScalerOf(context).scale(12) > 12;
    final color = state == UnsentPhotoState.held
        ? OmColors.danger
        : OmColors.warn;
    return Semantics(
      key: mobilePhotoItemKey(name),
      container: true,
      excludeSemantics: true,
      label: label == null ? name : '$name, $label',
      child: Container(
        width: 208,
        constraints: const BoxConstraints(minHeight: 56),
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: OmColors.line2),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: ColoredBox(
            color: OmColors.surface4,
            // The text column sizes the card (at least 56 high); the
            // thumbnail fills its left 56 at whatever height that is.
            child: Stack(
              alignment: AlignmentDirectional.centerStart,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(56 + 10, 8, 10, 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: scaled ? 2 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: OmType.mono(size: 12, height: 1.2),
                      ),
                      if (label != null) ...[
                        const SizedBox(height: 4),
                        Row(
                          key: mobilePhotoMarkKey(name),
                          children: [
                            Icon(
                              state == UnsentPhotoState.held
                                  ? LucideIcons.triangleAlert
                                  : LucideIcons.clock,
                              size: 14,
                              color: color,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: OmType.mono(
                                  size: 12,
                                  height: 1.2,
                                  weight: FontWeight.w500,
                                  color: color,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                PositionedDirectional(
                  start: 0,
                  top: 0,
                  bottom: 0,
                  width: 56,
                  child: bytes == null
                      ? const SizedBox.shrink()
                      : Image(
                          image: MemoryImage(bytes),
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
