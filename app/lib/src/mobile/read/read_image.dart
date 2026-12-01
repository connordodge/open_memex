// WI #260 (B3, Spec #248 Req 36, D6, ruling Q1 image source; pack 260
// "Image block", "File row"): an inline image Attachment, read as bytes
// through `inlineImageSourceProvider` (never a native image loader), and
// the file row of any other Attachment.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../editor/attachment_ref.dart';
import '../../state/attachments_state.dart';
import '../../state/mobile/inline_image_source.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../vault_access/attachments_access.dart';

/// The robot Key of the image block of Attachment [name].
Key mobileReadImageKey(String name) => Key('mobile-read-image-$name');

/// The robot Key of an image block's "Retry".
const mobileReadImageRetryKey = Key('mobile-read-image-retry');

/// The image block's fill while it has no picture (pack 260).
const _placeholderFill = Color(0xFF1F242B);

/// The image block's height while it has no picture.
const _placeholderHeight = 236.0;

/// An inline image of note [noteId]: the Attachment at [path] named [name].
///
/// While its source loads it shows the placeholder ("objects/" and its
/// name, then " · photo"), when the read fails or its bytes do not decode
/// "Couldn't load" and "Retry" (which loads once more, busy-guarded), else the picture from its bytes at the column's
/// width, aspect kept. The source's status label, when set, sits under it.
/// A tap on it does nothing (it never enters Edit).
class ReadImage extends ConsumerStatefulWidget {
  const ReadImage({
    super.key,
    required this.noteId,
    required this.path,
    required this.name,
  });

  final String noteId;
  final String path;
  final String name;

  @override
  ConsumerState<ReadImage> createState() => _ReadImageState();
}

class _ReadImageState extends ConsumerState<ReadImage> {
  /// True while a load is in flight.
  bool _loading = false;

  /// The picture once loaded.
  MemoryImage? _image;

  /// True once a load failed (and no later one succeeded).
  bool _failed = false;

  InlineImageRef get _ref => (noteId: widget.noteId, path: widget.path);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ReadImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path || oldWidget.noteId != widget.noteId) {
      _image = null;
      _failed = false;
      _load();
    }
  }

  /// Loads the current Attachment's bytes, unless a load is in flight. A
  /// load that answers for a path (or note) the block no longer shows is
  /// dropped and the current one is loaded instead.
  Future<void> _load() async {
    if (_loading) return;
    final ref = _ref;
    setState(() => _loading = true);
    final result = await this.ref.read(inlineImageSourceProvider(ref)).load();
    if (!mounted) return;
    if (ref != _ref) {
      _loading = false;
      unawaited(_load());
      return;
    }
    setState(() {
      _loading = false;
      switch (result) {
        case AttachmentBytes(:final Uint8List bytes):
          _image = MemoryImage(bytes);
          _failed = false;
        case AttachmentReadFailed():
          _failed = true;
      }
    });
  }

  /// "Retry": drops the picture whose bytes did not decode, if any, and
  /// loads once more (nothing while a load is in flight).
  void _retry() {
    if (_loading) return;
    _image = null;
    _failed = false;
    unawaited(_load());
  }

  /// The block when a load failed: "Couldn't load" and "Retry".
  Widget _couldNotLoad() => _Placeholder(
    children: [
      Text(
        "Couldn't load",
        textAlign: TextAlign.center,
        style: OmType.sans(size: 15, height: 1.4, color: OmColors.fg1),
      ),
      _RetryButton(onTap: _retry),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final label = ref.watch(inlineImageSourceProvider(_ref)).statusLabel;
    final image = _image;
    final Widget box;
    if (image != null) {
      box = Image(
        image: image,
        width: double.infinity,
        fit: BoxFit.fitWidth,
        semanticLabel: widget.name,
        frameBuilder: (context, child, frame, sync) => frame == null && !sync
            ? const SizedBox(
                height: _placeholderHeight,
                width: double.infinity,
                child: ColoredBox(color: _placeholderFill),
              )
            : child,
        // Bytes that are no picture fail like a failed read.
        errorBuilder: (context, error, stack) => _couldNotLoad(),
      );
    } else if (_failed && !_loading) {
      box = _couldNotLoad();
    } else {
      box = _Placeholder(
        children: [
          Text(
            'objects/${widget.name} · photo',
            textAlign: TextAlign.center,
            style: OmType.mono(size: 13, height: 1.38, color: OmColors.fg2),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {},
          child: Container(
            key: mobileReadImageKey(widget.name),
            foregroundDecoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: OmColors.line2),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: box,
            ),
          ),
        ),
        if (label != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              label,
              style: OmType.mono(size: 13, height: 1.38, color: OmColors.fg2),
            ),
          ),
      ],
    );
  }
}

/// The image block without a picture: the placeholder fill, at least 236
/// high, the image icon and [children] centred, 8 apart.
class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: _placeholderHeight),
    child: ColoredBox(
      color: _placeholderFill,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(LucideIcons.image, size: 22, color: OmColors.fg2),
              for (final child in children) ...[
                const SizedBox(height: 8),
                child,
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

/// "Retry" (pack 260): 44 high, r12, `surface3`, ring alpha 31, Inter 500
/// 15 `fg0`, pad h16.
class _RetryButton extends StatelessWidget {
  const _RetryButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    label: 'Retry',
    excludeSemantics: true,
    onTap: onTap,
    child: GestureDetector(
      key: mobileReadImageRetryKey,
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: OmColors.surface3,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFFFFCF0).withAlpha(31)),
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Text(
            'Retry',
            style: OmType.sans(size: 15, height: 1.2, weight: FontWeight.w500),
          ),
        ),
      ),
    ),
  );
}

/// The size of the Attachment at a path ([AttachmentsAccess.info]).
final _attachmentInfoProvider = FutureProvider.autoDispose
    .family<AttachmentInfoResult?, String>(
      (ref, path) async => ref.watch(attachmentsProvider)?.info(path),
    );

/// The file row of a non-image Attachment named [name] at [path] (pack
/// 260): the paperclip, its name and `attachmentCaption` (type and size;
/// the type alone until its size is known). It reads no bytes. A tap on it
/// does nothing (it never enters Edit).
class ReadFileRow extends ConsumerWidget {
  const ReadFileRow({super.key, required this.path, required this.name});

  final String path;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final info = ref.watch(_attachmentInfoProvider(path)).valueOrNull;
    final caption = switch (info) {
      AttachmentInfoFound(:final info) => attachmentCaption(name, info.size),
      _ => attachmentTypeLabel(name),
    };
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {},
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: OmColors.surface3,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: OmColors.line2),
        ),
        child: Row(
          children: [
            const Icon(LucideIcons.paperclip, size: 22, color: OmColors.fg2),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(name, style: OmType.sans(size: 17, height: 1.29)),
                  Text(
                    caption,
                    style: OmType.mono(
                      size: 13,
                      height: 1.38,
                      color: OmColors.fg2,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
