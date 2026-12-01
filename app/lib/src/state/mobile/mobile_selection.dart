import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../db.dart';
import '../editor_controller.dart';
import '../vault_access_state.dart';
import '../vault_state.dart';

/// The Mobile app's five tabs, in tab-bar order (Req 22).
enum MobileTab { today, days, topics, notes, tags }

/// One note on a tab's push stack.
@immutable
class MobileStackEntry {
  const MobileStackEntry({required this.id, required this.noteId, this.title});

  /// Unique for the selection's life: the shell keys this entry's note
  /// screen by it, so the same note pushed twice gets two screens.
  final int id;

  /// The note shown.
  final String noteId;

  /// The note's title once it has loaded (the next screen's back label),
  /// else null.
  final String? title;

  MobileStackEntry withTitle(String title) =>
      MobileStackEntry(id: id, noteId: noteId, title: title);
}

/// What the mobile shell shows: the selected [tab] and each tab's push
/// stack ([stacks]). The visible note ([visibleNoteId]) is the top of the
/// selected tab's stack, on iPhone and in the iPad's right column alike (TD
/// "Editor on mobile").
@immutable
class MobileSelectionState {
  const MobileSelectionState({
    this.tab = MobileTab.today,
    this.stacks = const {},
  });

  /// The selected tab.
  final MobileTab tab;

  /// Each tab's push stack, bottom first. A tab with no entry shows its
  /// root (its list, or Today).
  final Map<MobileTab, List<MobileStackEntry>> stacks;

  /// [tab]'s push stack, bottom first; empty at its root.
  List<MobileStackEntry> stackOf(MobileTab tab) => stacks[tab] ?? const [];

  /// The top of the selected tab's stack, or null when it shows its root.
  MobileStackEntry? get top => stackOf(tab).lastOrNull;

  /// The note at the top of [tab]'s stack, or null when the tab shows its
  /// root.
  String? get visibleNoteId => top?.noteId;

  MobileSelectionState _withTab(MobileTab next) =>
      MobileSelectionState(tab: next, stacks: stacks);

  MobileSelectionState _withStack(List<MobileStackEntry> stack) =>
      MobileSelectionState(tab: tab, stacks: {...stacks, tab: stack});
}

/// Mobile navigation (D8): one push stack per tab, and the only mobile
/// writer of `selectedNoteIdProvider`. Before the visible note changes (a
/// tab switch, a push, a pop, the iPad right column's note) it flushes the
/// editor's pending save; then it loads only the note that becomes visible:
/// one `GET` of it, then `EditorController.loadNote`. A note that stays
/// visible is not loaded again. A tab root shows no note: the selection
/// becomes null and the editor holds none.
/// A vault open resets every stack and selects Today (Req 25).
///
/// Screens open notes only through [open], [openFromList], [selectTab] and
/// [pop]; each completes once the note that became visible, if any, is
/// loaded (or its load failed, when the editor holds no note).
class MobileSelection extends Notifier<MobileSelectionState> {
  int _nextEntryId = 0;

  /// Bumped by every navigation and vault change: a load whose number is no
  /// longer current lands nowhere.
  int _seq = 0;

  /// The note this selection last loaded into the editor, or null.
  String? _loaded;

  @override
  MobileSelectionState build() {
    ref.listen<VaultRef?>(currentVaultProvider, (previous, next) {
      if (previous == next) return;
      _seq++;
      _loaded = null;
      state = const MobileSelectionState();
    });
    return const MobileSelectionState();
  }

  /// Pushes note [noteId] onto the selected tab's stack, making it the
  /// visible note (a link followed from a note). Completes once that note
  /// is loaded.
  Future<void> open(String noteId) =>
      _show(state._withStack([...state.stackOf(state.tab), _entry(noteId)]));

  /// Shows note [noteId] as the only note of the selected tab's stack (a
  /// row of a tab root's list: on iPhone the root shows only while the
  /// stack is empty; on iPad it replaces the right column's note).
  /// Completes once that note is loaded.
  Future<void> openFromList(String noteId) =>
      _show(state._withStack([_entry(noteId)]));

  /// Selects [tab]; its stack is kept as it was left. Completes once the
  /// note that became visible, if any, is loaded.
  Future<void> selectTab(MobileTab tab) async {
    if (tab == state.tab) return;
    await _show(state._withTab(tab));
  }

  /// Pops the selected tab's top entry, if any. Completes once the note
  /// that became visible, if any, is loaded.
  Future<void> pop() async {
    final stack = state.stackOf(state.tab);
    if (stack.isEmpty) return;
    await _show(state._withStack(stack.sublist(0, stack.length - 1)));
  }

  MobileStackEntry _entry(String noteId) =>
      MobileStackEntry(id: _nextEntryId++, noteId: noteId);

  /// Flushes the editor's pending save, shows [next], then loads its
  /// visible note unless the editor already holds it.
  Future<void> _show(MobileSelectionState next) async {
    final seq = ++_seq;
    // Synchronous: the save captures the editor's text and is sent before
    // the next note's GET below.
    ref.read(editorControllerProvider.notifier).flushPendingSave();
    state = next;
    final entry = next.top;
    final target = entry?.noteId;
    if (target == null) {
      final selected = ref.read(selectedNoteIdProvider.notifier);
      if (_loaded == null && selected.state == null) return;
      _loaded = null;
      selected.state = null;
      ref.read(editorControllerProvider.notifier).loadNote(null);
      return;
    }
    if (target == _loaded) return;
    final vault = ref.read(currentVaultProvider);
    final access = ref.read(vaultAccessProvider);
    Note? note;
    if (access != null) {
      try {
        note = await access.notes.getNote(target);
      } catch (_) {
        // Unreachable or refused: the banner says so; the editor holds no
        // note rather than the one left.
        note = null;
      }
    }
    if (seq != _seq || ref.read(currentVaultProvider) != vault) return;
    _loaded = note == null ? null : target;
    ref.read(selectedNoteIdProvider.notifier).state = target;
    ref.read(editorControllerProvider.notifier).loadNote(note);
    if (note != null) _titleEntry(entry!.id, note.title);
  }

  /// Records [title] on the stack entry [entryId], wherever it is.
  void _titleEntry(int entryId, String title) {
    final stacks = {
      for (final e in state.stacks.entries)
        e.key: [
          for (final x in e.value)
            x.id == entryId && x.title != title ? x.withTitle(title) : x,
        ],
    };
    state = MobileSelectionState(tab: state.tab, stacks: stacks);
  }
}

/// The Mobile app's navigation state ([MobileSelection]).
final mobileSelectionProvider =
    NotifierProvider<MobileSelection, MobileSelectionState>(
      MobileSelection.new,
    );
