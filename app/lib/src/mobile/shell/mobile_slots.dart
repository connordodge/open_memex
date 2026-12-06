import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/mobile/mobile_selection.dart';
import '../lists/days_list.dart';
import '../lists/maps_list.dart';
import '../lists/notes_list.dart';
import '../lists/tags_list.dart';
import '../lists/topics_list.dart';
import '../search/search_screen.dart';
import '../servers/vault_chip.dart';

/// The search route's slot (Req 22; B2 fills it): what every nav bar's
/// search button opens. The filler changes this default in place, one
/// line, so tests can still override it.
final mobileSearchSlotProvider = Provider<WidgetBuilder>(
  (ref) =>
      (_) => const MobileSearchScreen(),
);

/// The nav bar's vault chip slot (A7 fills it). Null: the nav bar shows the
/// open vault's name there. The filler changes this default in place, one
/// line.
final mobileVaultChipSlotProvider = Provider<WidgetBuilder?>(
  (ref) =>
      (_) => const VaultChip(),
);

/// The Today tab's root (B4 fills it, one line, in place): shown under the
/// Today nav bar, and in the iPad's right column.
final mobileTodayRootSlotProvider = Provider<WidgetBuilder>(
  (ref) =>
      (_) => const SizedBox.shrink(),
);

/// The Days tab's root list (B2 fills it, one line, in place): shown under
/// the "Days" large title, and in the iPad's list column.
final mobileDaysRootSlotProvider = Provider<WidgetBuilder>(
  (ref) =>
      (_) => const MobileDaysList(),
);

/// The Topics tab's root list (B2 fills it, one line, in place).
final mobileTopicsRootSlotProvider = Provider<WidgetBuilder>(
  (ref) =>
      (_) => const MobileTopicsList(),
);

/// The Notes tab's root list (B2 fills it, one line, in place).
final mobileNotesRootSlotProvider = Provider<WidgetBuilder>(
  (ref) =>
      (_) => const MobileNotesList(),
);

/// The Tags tab's root list (B2 fills it, one line, in place).
final mobileTagsRootSlotProvider = Provider<WidgetBuilder>(
  (ref) =>
      (_) => const MobileTagsList(),
);

/// The Maps tab's root list (WI #371): shown under the "Maps" large title.
final mobileMapsRootSlotProvider = Provider<WidgetBuilder>(
  (ref) =>
      (_) => const MobileMapsList(),
);

/// The root slot of [tab].
Provider<WidgetBuilder> mobileTabRootSlot(MobileTab tab) => switch (tab) {
  MobileTab.today => mobileTodayRootSlotProvider,
  MobileTab.days => mobileDaysRootSlotProvider,
  MobileTab.topics => mobileTopicsRootSlotProvider,
  MobileTab.notes => mobileNotesRootSlotProvider,
  MobileTab.tags => mobileTagsRootSlotProvider,
  MobileTab.maps => mobileMapsRootSlotProvider,
};

/// Extra trailing actions of a tab root's nav bar, after its search button
/// (pack 258: Notes adds "+" once B2 or B6 wires `onNewNote`; pack 371: Maps
/// adds "+" once #373 wires the new-map slot). Null: none.
/// Each 44x44 with its own VoiceOver label. On iPad they sit in the top
/// bar while that tab's right column shows no note.
final mobileRootNavActionsSlotProvider =
    Provider.family<WidgetBuilder?, MobileTab>(
      (ref, tab) => switch (tab) {
        MobileTab.notes => mobileNotesNavActions(ref),
        MobileTab.maps => mobileMapsNavActions(ref),
        _ => null,
      },
    );

/// A page a list tab's root shows in place of its list (lead ruling on
/// A1.7, WI #259): its nav bar shows a back control ([backLabel]) and
/// search instead of the vault chip, and its large title reads [title]
/// (in [titleStyle] when given) instead of the tab's name. The tab bar
/// stays; on iPad the list column's header follows the same rule.
@immutable
class MobileRootSubpage {
  const MobileRootSubpage({
    required this.title,
    required this.backLabel,
    required this.onBack,
    this.titleStyle,
  });

  final String title;
  final String backLabel;

  /// Returns the root to its list.
  final VoidCallback onBack;
  final TextStyle? titleStyle;
}

/// The sub-page [tab]'s root shows, or null for its list (B2 fills the
/// Tags root's: its tag notes screen).
final mobileRootSubpageProvider =
    Provider.family<MobileRootSubpage?, MobileTab>(
      (ref, tab) => tab == MobileTab.tags ? mobileTagsSubpage(ref) : null,
    );
