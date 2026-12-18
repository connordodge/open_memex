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
import '../shell/mobile_chrome.dart';
import 'new_menu.dart';
import 'list_parts.dart';

export 'list_parts.dart' show MobileNotesSort;

/// What the Notes tab's "+" does (ruling Q1): #373 wires it to the New
/// menu (P1c: New note, New mind map), one line. [context] is the "+"
/// button's.
typedef MobileNewNote = void Function(BuildContext context);

/// The Notes list's `onNewNote` slot (ruling Q1). Null (unwired): the Notes
/// nav bar has no "+".
final mobileNewNoteSlotProvider = Provider<MobileNewNote?>(
  (ref) => openMobileNotesNewMenu,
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
/// 44x44, VoiceOver "New" with the hint "Opens a menu" (pack 373). One tap
/// calls the `onNewNote` slot once.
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
        label: 'New',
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
    void open() => onNewNote(context);
    return Semantics(
      key: const Key('mobile-notes-new'),
      container: true,
      button: true,
      label: 'New',
      hint: 'Opens a menu',
      excludeSemantics: true,
      onTap: open,
      child: ExcludeSemantics(
        child: MobileIconButton(
          icon: LucideIcons.plus,
          label: 'New',
          color: OmColors.accent,
          onTap: open,
        ),
      ),
    );
  }
}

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
                child: MobileSortControl(
                  key: const Key('mobile-notes-sort'),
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

/// A Notes row (Key `mobile-notes-row-<id>`): `fileText` 16 (the map icon
/// for a mind map, R69), the title, a chevron; 52 high (the title wraps to 2
/// lines at large text).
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
        Icon(mobileNoteIcon(note.role), size: 16, color: OmColors.fg2),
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
