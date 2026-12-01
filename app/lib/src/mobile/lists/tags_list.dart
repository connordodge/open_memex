// WI #259 (B2, Spec #248 Req 29, 54-56; boards A1.6, A1.7; pack 259 "Tags
// and tag notes"; rulings Q7 and the lead's tag notes ruling): the Tags
// tab's list and its tag notes screen.
import 'dart:async';
import 'dart:math' show max;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../db/tags_reads.dart';
import '../../state/clock.dart';
import '../../state/mobile/mobile_selection.dart';
import '../../state/tags_state.dart';
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../shell/mobile_slots.dart';
import 'list_parts.dart';

/// The tag (no "#") whose notes the Tags root shows, or null for the tag
/// list. Cleared by the tag notes screen's back and by a vault change.
final mobileSelectedTagProvider = StateProvider<String?>((ref) {
  ref.watch(currentVaultProvider);
  return null;
});

/// The Tags root's sub-page (`mobileRootSubpageProvider`): the tag notes
/// screen of the selected tag, titled `#<tag>` in mono with back "Tags",
/// whose back returns to the tag list. Null on the tag list.
MobileRootSubpage? mobileTagsSubpage(Ref ref) {
  final tag = ref.watch(mobileSelectedTagProvider);
  if (tag == null) return null;
  return MobileRootSubpage(
    title: '#$tag',
    backLabel: 'Tags',
    titleStyle: OmType.mono(
      size: 30,
      height: 1.37,
      weight: FontWeight.w500,
      letterSpacing: -0.5,
      color: OmColors.fg0,
    ),
    onBack: () => ref.read(mobileSelectedTagProvider.notifier).state = null,
  );
}

/// How long before [now] the ms-epoch [updatedAt] was, as a tag note's
/// subtitle reads it: "just now", "5 minutes ago", "2 hours ago", "5 days
/// ago" or "3 weeks ago". A stamp after [now] reads "just now", never a negative age.
String mobileEditedAgo(int updatedAt, DateTime now) {
  final ms = max(0, now.millisecondsSinceEpoch - updatedAt);
  final ago = Duration(milliseconds: ms);
  String n(int count, String unit) =>
      '$count $unit${count == 1 ? '' : 's'} ago';
  if (ago.inMinutes < 1) return 'just now';
  if (ago.inHours < 1) return n(ago.inMinutes, 'minute');
  if (ago.inDays < 1) return n(ago.inHours, 'hour');
  if (ago.inDays < 7) return n(ago.inDays, 'day');
  return n(ago.inDays ~/ 7, 'week');
}

/// A tag note's subtitle (A1.7): `daily note · <first line>` for a daily
/// note with one, else `<role> note · edited <age>` ("topic note", "note"
/// for a note without a role).
String mobileTagNoteSubtitle(TagNoteRow row, DateTime now) {
  final firstLine = row.firstLine?.trim() ?? '';
  if (row.role == 'daily' && firstLine.isNotEmpty) {
    return 'daily note · $firstLine';
  }
  final kind = switch (row.role) {
    null || '' => 'note',
    final role => '$role note',
  };
  return '$kind · edited ${mobileEditedAgo(row.updatedAt, now)}';
}

/// The Tags root (A1.6): the tag list, or, while a tag is selected
/// ([mobileSelectedTagProvider]), that tag's notes (A1.7) over it. The
/// shell draws the tag notes' back "Tags" and `#<tag>` title from
/// [mobileTagsSubpage]. The tag list keeps its scroll underneath.
class MobileTagsList extends ConsumerWidget {
  const MobileTagsList({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(mobileSelectedTagProvider);
    return Stack(
      children: [
        Positioned.fill(
          child: Offstage(
            offstage: selected != null,
            child: TickerMode(
              enabled: selected == null,
              child: const _TagRows(),
            ),
          ),
        ),
        if (selected != null)
          Positioned.fill(
            child: _TagNotes(key: ValueKey(selected), tag: selected),
          ),
      ],
    );
  }
}

/// The tag list: one row per tag ("#errands" and its count). Empty: "No
/// tags yet" (Q7).
class _TagRows extends ConsumerWidget {
  const _TagRows();

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      MobileAsyncList<List<TagRow>>(
        value: ref.watch(tagsAsyncProvider),
        onReload: () => ref.invalidate(tagsAsyncProvider),
        builder: (context, tags) {
          if (tags.isEmpty) {
            return const KeyedSubtree(
              key: Key('mobile-list-empty'),
              child: MobileCentredMessage('No tags yet'),
            );
          }
          final select = ref.read(mobileSelectedTagProvider.notifier);
          return ListView(
            padding: EdgeInsets.zero,
            children: [
              for (final row in tags)
                _TagRow(row: row, onTap: () => select.state = row.tag),
            ],
          );
        },
      );
}

/// A tag row (Key `mobile-tags-row-<tag>`): "#errands" in mono 17 `fg0`,
/// the mono count, a chevron. VoiceOver: "#errands, 4 notes".
class _TagRow extends StatelessWidget {
  const _TagRow({required this.row, required this.onTap});

  final TagRow row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final count = row.noteCount;
    return MobileListRow(
      key: Key('mobile-tags-row-${row.tag}'),
      semanticsLabel: '#${row.tag}, $count ${count == 1 ? 'note' : 'notes'}',
      onTap: onTap,
      child: Row(
        children: [
          Expanded(
            child: Text(
              '#${row.tag}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: OmType.mono(size: 17, height: 1.29, color: OmColors.fg0),
            ),
          ),
          const SizedBox(width: 12),
          Text('$count', style: mobileCountStyle()),
          const SizedBox(width: 12),
          const MobileRowChevron(),
        ],
      ),
    );
  }
}

/// The tag notes screen's list (A1.7): the notes holding [tag]
/// (`notesForTagAsyncProvider`), each with its title and subtitle
/// ([mobileTagNoteSubtitle], ages from `clockProvider`). A row opens its
/// note through `MobileSelection.openFromList`.
class _TagNotes extends ConsumerWidget {
  const _TagNotes({super.key, required this.tag});

  final String tag;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = notesForTagAsyncProvider(tag);
    return ColoredBox(
      color: OmColors.surface1,
      child: MobileAsyncList<List<TagNoteRow>>(
        value: ref.watch(provider),
        onReload: () => ref.invalidate(provider),
        builder: (context, notes) {
          final now = ref.watch(clockProvider).now();
          final selection = ref.read(mobileSelectionProvider.notifier);
          return ListView(
            padding: EdgeInsets.zero,
            children: [
              for (final note in notes)
                _TagNoteRow(
                  title: note.title,
                  subtitle: mobileTagNoteSubtitle(note, now),
                  noteId: note.noteId,
                  onTap: () => unawaited(selection.openFromList(note.noteId)),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// A tag note row (Key `mobile-tag-note-<noteId>`): [title] 17 `fg0` over
/// [subtitle] 14 `fg2`, 58 high. VoiceOver: `<title>, <subtitle>`.
class _TagNoteRow extends StatelessWidget {
  const _TagNoteRow({
    required this.title,
    required this.subtitle,
    required this.noteId,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final String noteId;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => MobileListRow(
    key: Key('mobile-tag-note-$noteId'),
    semanticsLabel: '$title, $subtitle',
    onTap: onTap,
    minHeight: 58,
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: mobileRowTitleStyle(),
              ),
              Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: mobileRowSubtitleStyle(),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        const MobileRowChevron(),
      ],
    ),
  );
}
