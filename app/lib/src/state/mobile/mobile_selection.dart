import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The Mobile app's five tabs, in tab-bar order (Req 22).
enum MobileTab { today, days, topics, notes, tags }

/// What the mobile shell shows: the selected [tab] and the note that is
/// visible, if any ([visibleNoteId]): the top of the selected tab's push
/// stack, on iPhone and in the iPad's right column alike (TD "Editor on
/// mobile").
@immutable
class MobileSelectionState {
  const MobileSelectionState({this.tab = MobileTab.today, this.visibleNoteId});

  /// The selected tab.
  final MobileTab tab;

  /// The note at the top of [tab]'s stack, or null when the tab shows its
  /// root.
  final String? visibleNoteId;
}

/// Mobile navigation (D8): one push stack per tab, and the only mobile
/// writer of `selectedNoteIdProvider`. Before the visible note changes (a
/// tab switch, a push, a pop, the iPad right column's note) it flushes the
/// editor's pending save; then it loads only the note that becomes visible.
/// A vault open resets every stack and selects Today (Req 25).
class MobileSelection extends Notifier<MobileSelectionState> {
  @override
  MobileSelectionState build() => const MobileSelectionState();

  /// Pushes note [noteId] onto the selected tab's stack, making it the
  /// visible note. Completes once that note is loaded.
  Future<void> open(String noteId) async {}

  /// Selects [tab]; its stack is kept as it was left. Completes once the
  /// note that became visible, if any, is loaded.
  Future<void> selectTab(MobileTab tab) async {}

  /// Pops the selected tab's top entry, if any. Completes once the note
  /// that became visible, if any, is loaded.
  Future<void> pop() async {}
}

/// The Mobile app's navigation state ([MobileSelection]).
final mobileSelectionProvider =
    NotifierProvider<MobileSelection, MobileSelectionState>(
      MobileSelection.new,
    );
