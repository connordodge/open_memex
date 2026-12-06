// WI #371 (C1, Spec #349 R60, TD14; pack 371 boards P1, P1b): the Maps
// tab's list of mind maps, its sort, its empty state and the new-map slot.
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'notes_list.dart';

/// The Maps list's new-map slot (#373 wires it, one line, in place). Null
/// (unwired): no "+" in the Maps nav bar and no `New mind map` button in the
/// empty state.
final mobileNewMindMapSlotProvider = Provider<MobileNewNote?>((ref) => null);

/// The Maps list's sort, per open vault (in memory): `Recently edited` or
/// `A–Z`, ordered by `mobileSortNotes`. A vault switch resets it.
// WI #371 skeleton: no reset on a vault switch yet.
final mobileMapsSortProvider = StateProvider<MobileNotesSort>(
  (ref) => MobileNotesSort.recentlyEdited,
);

/// The `<when>` of a Maps row's `edited <when>` meta line (pack 371): local
/// calendar days from [updated] to [now]: `today`, `yesterday`, `N days ago`
/// (2–6), `last week` (7–13), `N weeks ago` (14–59, days ~/ 7), `N months
/// ago` (60–364, days ~/ 30), then `N years ago` (days ~/ 365). An [updated]
/// after [now] (the clock went back) reads `today`.
// WI #371 skeleton.
String mobileEditedWhen(DateTime now, DateTime updated) => '';

/// The Maps tab's root (P1, P1b): the open vault's mind maps
/// (`mindMapsAsyncProvider`) under the sort control (Key `mobile-maps-sort`),
/// or the empty state (Key `mobile-maps-empty`).
// WI #371 skeleton: draws nothing yet.
class MobileMapsList extends ConsumerWidget {
  const MobileMapsList({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => const SizedBox.shrink();
}
