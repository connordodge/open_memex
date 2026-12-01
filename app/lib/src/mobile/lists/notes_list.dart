// WI #259 (B2, Spec #248 Req 28, 54-56; board A1.5; pack 259 "Notes";
// rulings Q1, Q7): the Notes tab's list and its "+" slot.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../db.dart' show NoteListItem;
import '../../state/mobile/mobile_selection.dart';
import '../../state/mobile/note_actions_state.dart';
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../note/new_note_screen.dart';
import '../shell/mobile_chrome.dart';
import 'list_parts.dart';

/// What the Notes tab's "+" does (ruling Q1): B6 wires it to New note
/// (A2.6), one line. [context] is the "+" button's.
typedef MobileNewNote = void Function(BuildContext context);

/// The Notes list's `onNewNote` slot (ruling Q1). Null (unwired): the Notes
/// nav bar has no "+".
final mobileNewNoteSlotProvider = Provider<MobileNewNote?>(
  (ref) => openMobileNewNote,
);

/// The Notes tab's nav bar actions (`mobileRootNavActionsSlotProvider`):
/// the "+" while [mobileNewNoteSlotProvider] is wired, else none.
WidgetBuilder? mobileNotesNavActions(Ref ref) =>
    ref.watch(mobileNewNoteSlotProvider) == null
    ? null
    : (_) => MobileNewNoteButton(
        disabledHint: ref.watch(mobileWritesBlockedProvider),
      );

/// The Notes nav bar's "+" (Key `mobile-notes-new`): `plus` 22 `accent`,
/// 44x44, VoiceOver "New note". One tap calls the `onNewNote` slot once.
/// With [disabledHint] (D22) it is disabled: `plus` in `fg2`, a tap does
/// nothing, and VoiceOver reads the hint ("Needs a connection to nas").
class MobileNewNoteButton extends ConsumerWidget {
  const MobileNewNoteButton({super.key, this.disabledHint});

  /// Why the "+" is disabled; null: enabled.
  final String? disabledHint;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final onNewNote = ref.watch(mobileNewNoteSlotProvider);
    if (onNewNote == null) return const SizedBox.shrink();
    final hint = disabledHint;
    if (hint != null) {
      final large = mobileLargeText(context);
      final side = large ? 52.0 : 44.0;
      return Semantics(
        key: const Key('mobile-notes-new'),
        container: true,
        button: true,
        enabled: false,
        label: 'New note',
        hint: hint,
        excludeSemantics: true,
        child: SizedBox(
          width: side,
          height: side,
          child: Center(
            child: Icon(
              LucideIcons.plus,
              size: large ? 28 : 22,
              color: OmColors.fg2,
            ),
          ),
        ),
      );
    }
    return MobileIconButton(
      key: const Key('mobile-notes-new'),
      icon: LucideIcons.plus,
      label: 'New note',
      color: OmColors.accent,
      onTap: () => onNewNote(context),
    );
  }
}

/// The Notes list's order: the server's "Recently edited", or "A–Z".
enum MobileNotesSort { recentlyEdited, az }

/// The Notes list's sort, per open vault (in memory). "A–Z" re-orders the
/// same notes locally: it never changes `sidebarSortProvider`, whose
/// change would read the notes again.
final mobileNotesSortProvider = StateProvider<MobileNotesSort>((ref) {
  ref.watch(currentVaultProvider);
  return MobileNotesSort.recentlyEdited;
});

/// [notes] in [sort] order: as given (`notes.updated_at` desc) for
/// "Recently edited", else by title ignoring case, ties by id.
List<NoteListItem> mobileSortNotes(
  List<NoteListItem> notes,
  MobileNotesSort sort,
) => switch (sort) {
  MobileNotesSort.recentlyEdited => notes,
  MobileNotesSort.az =>
    [...notes]..sort((a, b) {
      final byTitle = a.title.toLowerCase().compareTo(b.title.toLowerCase());
      return byTitle != 0 ? byTitle : a.id.compareTo(b.id);
    }),
};

/// The Notes list (A1.5): the desktop Notes pane's notes
/// (`notesListAsyncProvider`, the 200 most recently edited, daily notes and
/// the Vault Guide included) under the sort control (Key
/// `mobile-notes-sort`). Each row opens its note's read view through
/// `MobileSelection.openFromList`. Empty: "No notes yet" (Q7).
class MobileNotesList extends ConsumerWidget {
  const MobileNotesList({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sort = ref.watch(mobileNotesSortProvider);
    return MobileAsyncList<List<NoteListItem>>(
      value: ref.watch(notesListAsyncProvider),
      onReload: () => ref.invalidate(notesListAsyncProvider),
      builder: (context, notes) {
        if (notes.isEmpty) {
          return const KeyedSubtree(
            key: Key('mobile-list-empty'),
            child: MobileCentredMessage('No notes yet'),
          );
        }
        final selection = ref.read(mobileSelectionProvider.notifier);
        final sorted = mobileSortNotes(notes, sort);
        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 2),
                child: _SortControl(
                  sort: sort,
                  onChanged: (s) =>
                      ref.read(mobileNotesSortProvider.notifier).state = s,
                ),
              ),
            ),
            SliverList.list(
              children: [
                for (final note in sorted)
                  _NoteRow(
                    note: note,
                    onTap: () => unawaited(selection.openFromList(note.id)),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// The sort control (Key `mobile-notes-sort`): "Recently edited" | "A–Z",
/// drawn 36 high (`surface3`, r9, padded 2) inside a 44 pt target; each
/// segment is a VoiceOver button marked selected when chosen.
class _SortControl extends StatelessWidget {
  const _SortControl({required this.sort, required this.onChanged});

  final MobileNotesSort sort;
  final ValueChanged<MobileNotesSort> onChanged;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    key: const Key('mobile-notes-sort'),
    constraints: const BoxConstraints(minHeight: 44),
    child: Stack(
      children: [
        Positioned.fill(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: OmColors.surface3,
                borderRadius: BorderRadius.circular(9),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (value, label) in const [
                  (MobileNotesSort.recentlyEdited, 'Recently edited'),
                  (MobileNotesSort.az, 'A–Z'),
                ])
                  Expanded(
                    child: _Segment(
                      label: label,
                      selected: sort == value,
                      onTap: () => onChanged(value),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

/// One segment: a 44 pt target holding the 32 high pill (`surface5`, r7,
/// `fg0` when selected; else `fg1` on the control's fill), Inter Tight 500
/// 14/1.2.
class _Segment extends StatelessWidget {
  const _Segment({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    selected: selected,
    label: label,
    excludeSemantics: true,
    onTap: onTap,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Container(
            constraints: const BoxConstraints(minHeight: 32),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: selected ? OmColors.surface5 : null,
              borderRadius: BorderRadius.circular(7),
            ),
            alignment: Alignment.center,
            child: Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: OmType.sans(
                size: 14,
                height: 1.2,
                weight: FontWeight.w500,
                color: selected ? OmColors.fg0 : OmColors.fg1,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// A Notes row (Key `mobile-notes-row-<id>`): `fileText` 16, the title,
/// a chevron; 52 high (the title wraps to 2 lines at large text).
class _NoteRow extends StatelessWidget {
  const _NoteRow({required this.note, required this.onTap});

  final NoteListItem note;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => MobileListRow(
    key: Key('mobile-notes-row-${note.id}'),
    semanticsLabel: note.title,
    onTap: onTap,
    child: Row(
      children: [
        const Icon(LucideIcons.fileText, size: 16, color: OmColors.fg2),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            note.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: mobileRowTitleStyle(),
          ),
        ),
        const SizedBox(width: 12),
        const MobileRowChevron(),
      ],
    ),
  );
}
