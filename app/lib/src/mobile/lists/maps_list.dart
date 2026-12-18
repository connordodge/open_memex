// WI #371 (C1, Spec #349 R60, TD14; pack 371 boards P1, P1b): the Maps
// tab's list of mind maps, its sort, its empty state and the new-map slot.
import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../db.dart' show NoteListItem;
import '../../state/clock.dart';
import '../../state/daily_state.dart';
import '../../state/mind_map_list.dart';
import '../../state/mobile/mobile_selection.dart';
import '../../state/mobile/note_actions_state.dart';
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../mind_map/mobile_new_map.dart';
import '../shell/mobile_chrome.dart';
import 'list_parts.dart';
import 'notes_list.dart';

/// The Maps list's new-map slot (#373 wires it to the new-map screen, one
/// line, in place). Null (unwired): no "+" in the Maps nav bar and no `New
/// mind map` button in the empty state.
final mobileNewMindMapSlotProvider = Provider<MobileNewNote?>(
  (ref) => openMobileNewMindMap,
);

/// The Maps list's sort, per open vault (in memory): `Recently edited` or
/// `A–Z`, ordered by `mobileSortNotes`. A vault switch resets it.
final mobileMapsSortProvider = StateProvider<MobileNotesSort>((ref) {
  ref.watch(currentVaultProvider);
  return MobileNotesSort.recentlyEdited;
});

/// The `<when>` of a Maps row's `edited <when>` meta line (pack 371): local
/// calendar days from [updated] to [now]: `today`, `yesterday`, `N days ago`
/// (2–6), `last week` (7–13), `N weeks ago` (14–59, days ~/ 7), `N months
/// ago` (60–364, days ~/ 30), then `N years ago` (days ~/ 365). An [updated]
/// after [now] (the clock went back) reads `today`.
String mobileEditedWhen(DateTime now, DateTime updated) {
  // Calendar dates compared as UTC midnights: a DST change never makes a
  // day 23 or 25 hours long here.
  final today = DateTime.utc(now.year, now.month, now.day);
  final then = DateTime.utc(updated.year, updated.month, updated.day);
  final days = max(0, today.difference(then).inDays);
  if (days < 1) return 'today';
  if (days < 2) return 'yesterday';
  if (days < 7) return '$days days ago';
  if (days < 14) return 'last week';
  if (days < 60) return '${days ~/ 7} weeks ago';
  if (days < 365) return '${days ~/ 30} months ago';
  final years = days ~/ 365;
  return years == 1 ? '1 year ago' : '$years years ago';
}

/// The Maps tab's nav bar actions (`mobileRootNavActionsSlotProvider`): the
/// "+" while [mobileNewMindMapSlotProvider] is wired, else none.
WidgetBuilder? mobileMapsNavActions(Ref ref) =>
    ref.watch(mobileNewMindMapSlotProvider) == null
    ? null
    : (_) => MobileNewMindMapButton(
        disabledHint: ref.watch(mobileWritesBlockedProvider),
      );

/// The Maps nav bar's "+" (Key `mobile-maps-new`): `plus` 22 `accent`,
/// 44x44, VoiceOver "New mind map". One tap calls the new-map slot once.
/// With [disabledHint] it is disabled: `plus` in `fg2`, a tap does nothing,
/// and VoiceOver reads the hint ("Needs a connection to nas").
class MobileNewMindMapButton extends ConsumerWidget {
  const MobileNewMindMapButton({super.key, this.disabledHint});

  /// Why the "+" is disabled; null: enabled.
  final String? disabledHint;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final onNew = ref.watch(mobileNewMindMapSlotProvider);
    if (onNew == null) return const SizedBox.shrink();
    final hint = disabledHint;
    if (hint != null) {
      final large = mobileLargeText(context);
      final side = large ? 52.0 : 44.0;
      return Semantics(
        key: const Key('mobile-maps-new'),
        container: true,
        button: true,
        enabled: false,
        label: 'New mind map',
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
      key: const Key('mobile-maps-new'),
      icon: LucideIcons.plus,
      label: 'New mind map',
      color: OmColors.accent,
      onTap: () => onNew(context),
    );
  }
}

/// The Maps tab's root (P1, P1b): the open vault's mind maps
/// (`mindMapsAsyncProvider`) under the sort control (Key `mobile-maps-sort`),
/// or the empty state (Key `mobile-maps-empty`). Each row opens its map
/// through `MobileSelection.openFromList`.
class MobileMapsList extends ConsumerWidget {
  const MobileMapsList({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sort = ref.watch(mobileMapsSortProvider);
    return MobileAsyncList<List<NoteListItem>>(
      value: ref.watch(mindMapsAsyncProvider),
      onReload: () => ref.invalidate(mindMapsAsyncProvider),
      builder: (context, maps) {
        if (maps.isEmpty) return const _MapsEmpty();
        final selection = ref.read(mobileSelectionProvider.notifier);
        // Rebuilt at local midnight so `edited <when>` moves on a day.
        ref.watch(todayDateProvider);
        final now = ref.watch(clockProvider).now();
        final sorted = mobileSortNotes(maps, sort);
        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                // P1: the rows start 12 under the drawn control.
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 7),
                child: MobileSortControl(
                  key: const Key('mobile-maps-sort'),
                  sort: sort,
                  onChanged: (s) =>
                      ref.read(mobileMapsSortProvider.notifier).state = s,
                ),
              ),
            ),
            SliverList.list(
              children: [
                for (final map in sorted)
                  _MapRow(
                    map: map,
                    when: mobileEditedWhen(
                      now,
                      DateTime.fromMillisecondsSinceEpoch(map.updatedAt),
                    ),
                    onTap: () => unawaited(selection.openFromList(map.id)),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// A Maps row (Key `mobile-maps-row-<id>`, P1): 65 high, the map icon 18
/// `fg1` at x20, the title (Inter Tight 17 `fg0`, one line, ellipsized) over
/// `edited <when>` (JetBrains Mono 11.5 `fg2`) at x50, and the chevron.
/// VoiceOver reads the title.
class _MapRow extends StatelessWidget {
  const _MapRow({required this.map, required this.when, required this.onTap});

  final NoteListItem map;
  final String when;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => MobileListRow(
    key: Key('mobile-maps-row-${map.id}'),
    semanticsLabel: map.title,
    onTap: onTap,
    minHeight: 65,
    padding: const EdgeInsets.fromLTRB(20, 6, 16, 6),
    child: Row(
      children: [
        const Icon(mobileMapIcon, size: 18, color: OmColors.fg1),
        const SizedBox(width: 12),
        Expanded(
          // P1 draws the title and meta 1.5 above the row's centre.
          child: Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  map.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: mobileRowTitleStyle(),
                ),
                Text(
                  'edited $when',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: OmType.mono(
                    size: 11.5,
                    height: 1.3,
                    color: OmColors.fg2,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 12),
        const MobileRowChevron(),
      ],
    ),
  );
}

/// The empty state (P1b, Key `mobile-maps-empty`): the map icon 36 `fg2`,
/// `No mind maps yet` (Inter Tight 600/19 `fg0`) and its body (Inter Tight
/// 15 `fg1`, centred), then, while the new-map slot is wired, the `New mind
/// map` button 29 above the tab bar. Scrolls when the area is too short.
class _MapsEmpty extends ConsumerWidget {
  const _MapsEmpty();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final onNew = ref.watch(mobileNewMindMapSlotProvider);
    return KeyedSubtree(
      key: const Key('mobile-maps-empty'),
      child: CustomScrollView(
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Column(
              children: [
                // P1b: the block sits 9/23 of the way down the free room.
                const Spacer(flex: 9),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 46),
                  child: Column(
                    children: [
                      const Icon(mobileMapIcon, size: 36, color: OmColors.fg2),
                      const SizedBox(height: 16),
                      Text(
                        'No mind maps yet',
                        textAlign: TextAlign.center,
                        style: OmType.sans(
                          size: 19,
                          height: 1.2,
                          weight: FontWeight.w600,
                          color: OmColors.fg0,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'A mind map is a note you shape as a map: one central '
                        'idea, branches around it.',
                        textAlign: TextAlign.center,
                        style: OmType.sans(
                          size: 15,
                          height: 21.8 / 15,
                          color: OmColors.fg1,
                        ),
                      ),
                    ],
                  ),
                ),
                const Spacer(flex: 14),
                if (onNew != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 16, 24, 29),
                    child: _NewMindMapButton(
                      disabledHint: ref.watch(mobileWritesBlockedProvider),
                      onTap: () => onNew(context),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The empty state's `New mind map` button (Key `mobile-maps-empty-new`):
/// 342x50, r12, `accent` with `plus` 18 and Inter Tight 600/16 in `accentFg`.
/// With [disabledHint] it is disabled: `surface3` with `fg2` ink, a tap does
/// nothing, and VoiceOver reads the hint.
class _NewMindMapButton extends StatelessWidget {
  const _NewMindMapButton({required this.disabledHint, required this.onTap});

  final String? disabledHint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = disabledHint == null;
    final ink = enabled ? OmColors.accentFg : OmColors.fg2;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 342),
        child: Semantics(
          key: const Key('mobile-maps-empty-new'),
          container: true,
          button: true,
          enabled: enabled ? null : false,
          label: 'New mind map',
          hint: disabledHint,
          excludeSemantics: true,
          onTap: enabled ? onTap : null,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: enabled ? onTap : null,
            child: Container(
              width: double.infinity,
              constraints: const BoxConstraints(minHeight: 50),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: enabled ? OmColors.accent : OmColors.surface3,
                borderRadius: BorderRadius.circular(12),
              ),
              alignment: Alignment.center,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(LucideIcons.plus, size: 18, color: ink),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'New mind map',
                      textAlign: TextAlign.center,
                      style: OmType.sans(
                        size: 16,
                        height: 1.2,
                        weight: FontWeight.w600,
                        color: ink,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
