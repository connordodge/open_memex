// WI #260 (B3, Spec #248 Req 35, D8, ruling Q2 backlink excerpt; board
// A2.2, pack 260 "Note footer", "Backlinks"): below the read view's body,
// the Note footer's topics and tags, then the note's backlinks.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/vault_access_state.dart';
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../vault_access/vault_scoped.dart';
import '../shell/mobile_chrome.dart';
import 'read_blocks.dart';

/// At most this many backlinks read their source note for an excerpt
/// (ruling Q2); later rows show the title only.
const readBacklinkExcerptCap = 20;

/// The eyebrow style: mono 500 12 ls 1 `fg2`.
TextStyle _eyebrow() => OmType.mono(
  size: 12,
  height: 1.33,
  weight: FontWeight.w500,
  letterSpacing: 1,
  color: OmColors.fg2,
);

/// A 1 px hairline at alpha 26 (`line2`).
BorderSide get _hairline => BorderSide(color: OmColors.line2);

/// The Note footer (A2.2): "TOPICS" with each topic (Inter 16 `accent`,
/// a tap calls [onTopic] with its title) and "TAGS" with each tag (mono 15
/// `fg0` "#tag", a tap calls [onTag] with the tag without `#`). Each is a
/// VoiceOver link at least 44 pt. Nothing when the footer has neither.
class ReadFooterSection extends StatelessWidget {
  const ReadFooterSection({
    super.key,
    required this.footer,
    required this.onTopic,
    required this.onTag,
  });

  final ReadFooter footer;
  final void Function(String title) onTopic;
  final void Function(String tag) onTag;

  @override
  Widget build(BuildContext context) {
    if (footer.topics.isEmpty && footer.tags.isEmpty) {
      return const SizedBox.shrink();
    }
    final large = mobileLargeText(context);
    Widget row(String label, List<Widget> chips) {
      final eyebrow = Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Text(label, style: _eyebrow()),
      );
      final wrap = Wrap(spacing: 6, children: chips);
      if (large) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [eyebrow, wrap],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 72, child: eyebrow),
          Expanded(child: wrap),
        ],
      );
    }

    return Container(
      margin: const EdgeInsets.only(top: 18),
      padding: const EdgeInsets.fromLTRB(0, 14, 0, 4),
      decoration: BoxDecoration(border: Border(top: _hairline)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (footer.topics.isNotEmpty)
            row('TOPICS', [
              for (final topic in footer.topics)
                _FooterChip(
                  key: Key('mobile-footer-topic-$topic'),
                  label: topic,
                  style: OmType.sans(
                    size: 16,
                    height: 1.63,
                    color: OmColors.accent,
                  ),
                  onTap: () => onTopic(topic),
                ),
            ]),
          if (footer.tags.isNotEmpty)
            row('TAGS', [
              for (final tag in footer.tags)
                _FooterChip(
                  key: Key('mobile-footer-tag-$tag'),
                  label: '#$tag',
                  style: OmType.mono(
                    size: 15,
                    height: 1.73,
                    color: OmColors.fg0,
                  ),
                  onTap: () => onTag(tag),
                ),
            ]),
        ],
      ),
    );
  }
}

/// One footer topic or tag: plain text (no chip fill, pack 260), a VoiceOver
/// link labelled [label], at least 44x44.
class _FooterChip extends StatelessWidget {
  const _FooterChip({
    super.key,
    required this.label,
    required this.style,
    required this.onTap,
  });

  final String label;
  final TextStyle style;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    link: true,
    label: label,
    excludeSemantics: true,
    onTap: onTap,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        child: Align(
          alignment: Alignment.centerLeft,
          widthFactor: 1,
          heightFactor: 1,
          child: Text(label, style: style),
        ),
      ),
    ),
  );
}

/// The excerpt of a backlink (ruling Q2): the line of source note
/// `source` that links to the note titled `title`, wikilink markers
/// removed ([linkingLineOf]); null when the read fails or no line links.
/// One read of the source note through the notes route.
final _backlinkExcerptProvider = FutureProvider.autoDispose
    .family<String?, ({String source, String title})>((ref, key) async {
      final access = ref.watch(vaultAccessProvider);
      if (access == null) return null;
      try {
        final note = await access.notes.getNote(key.source);
        return note == null ? null : linkingLineOf(note.contentMd, key.title);
      } catch (_) {
        return null;
      }
    });

/// The backlinks of note [noteId], titled [title] (A2.2): "BACKLINKS · n"
/// and one row per backlink, its source's title and, for the first
/// [readBacklinkExcerptCap], the excerpt of its source note (up to 2
/// lines; title only when that read fails or finds no line). A tap on a
/// row calls [onOpen] with its source note id. Nothing while there are
/// none.
class ReadBacklinks extends ConsumerWidget {
  const ReadBacklinks({
    super.key,
    required this.noteId,
    required this.title,
    required this.onOpen,
  });

  final String noteId;
  final String title;
  final void Function(String noteId) onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final grouped = currentVaultData(
      ref.watch(backlinksAsyncProvider(noteId)),
      ref.watch(currentVaultProvider),
    )?.value;
    final rows = [for (final list in (grouped ?? const {}).values) ...list];
    if (rows.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text('BACKLINKS · ${rows.length}', style: _eyebrow()),
          ),
          for (final (i, row) in rows.indexed)
            _BacklinkRow(
              key: Key('mobile-backlink-${row.linkId}'),
              title: row.fromTitle,
              excerpt: i < readBacklinkExcerptCap
                  ? ref
                        .watch(
                          _backlinkExcerptProvider((
                            source: row.fromNoteId,
                            title: title,
                          )),
                        )
                        .valueOrNull
                  : null,
              divider: i > 0,
              onTap: () => onOpen(row.fromNoteId),
            ),
        ],
      ),
    );
  }
}

class _BacklinkRow extends StatelessWidget {
  const _BacklinkRow({
    super.key,
    required this.title,
    required this.excerpt,
    required this.divider,
    required this.onTap,
  });

  final String title;
  final String? excerpt;
  final bool divider;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final excerpt = this.excerpt;
    return Semantics(
      container: true,
      link: true,
      label: excerpt == null ? title : '$title, $excerpt',
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(vertical: 11),
          decoration: divider
              ? BoxDecoration(
                  border: Border(top: BorderSide(color: OmColors.line1)),
                )
              : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, style: OmType.sans(size: 17, height: 1.53)),
              if (excerpt != null && excerpt.isNotEmpty)
                Text(
                  excerpt,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: OmType.sans(
                    size: 15,
                    height: 1.4,
                    color: OmColors.fg1,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
