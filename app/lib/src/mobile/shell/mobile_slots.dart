import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/mobile/mobile_selection.dart';
import '../servers/vault_chip.dart';

/// The search route's slot (Req 22; B2 fills it): what every nav bar's
/// search button opens. The filler changes this default in place, one
/// line, so tests can still override it.
final mobileSearchSlotProvider = Provider<WidgetBuilder>(
  (ref) =>
      (_) => const SizedBox.shrink(),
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
      (_) => const SizedBox.shrink(),
);

/// The Topics tab's root list (B2 fills it, one line, in place).
final mobileTopicsRootSlotProvider = Provider<WidgetBuilder>(
  (ref) =>
      (_) => const SizedBox.shrink(),
);

/// The Notes tab's root list (B2 fills it, one line, in place).
final mobileNotesRootSlotProvider = Provider<WidgetBuilder>(
  (ref) =>
      (_) => const SizedBox.shrink(),
);

/// The Tags tab's root list (B2 fills it, one line, in place).
final mobileTagsRootSlotProvider = Provider<WidgetBuilder>(
  (ref) =>
      (_) => const SizedBox.shrink(),
);

/// The root slot of [tab].
Provider<WidgetBuilder> mobileTabRootSlot(MobileTab tab) => switch (tab) {
  MobileTab.today => mobileTodayRootSlotProvider,
  MobileTab.days => mobileDaysRootSlotProvider,
  MobileTab.topics => mobileTopicsRootSlotProvider,
  MobileTab.notes => mobileNotesRootSlotProvider,
  MobileTab.tags => mobileTagsRootSlotProvider,
};

/// Extra trailing actions of a tab root's nav bar, after its search button
/// (pack 258: Notes adds "+" once B2 or B6 wires `onNewNote`). Null: none.
/// Each 44x44 with its own VoiceOver label. On iPad they sit in the top
/// bar while that tab's right column shows no note.
final mobileRootNavActionsSlotProvider =
    Provider.family<WidgetBuilder?, MobileTab>((ref, tab) => null);
