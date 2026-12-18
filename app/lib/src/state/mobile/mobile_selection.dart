import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../db.dart';
import '../../vault_access/errors.dart';
import '../editor_controller.dart';
import '../pending_saves.dart';
import '../tabs_state.dart' show VirtualTodayTab;
import '../today_state.dart' show virtualTodayNote;
import '../vault_access_state.dart';
import '../vault_state.dart';

/// The Mobile app's six tabs, in tab-bar order (Req 22; Maps, Spec #349
/// TD14).
enum MobileTab { today, days, topics, notes, tags, maps }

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

/// What the mobile shell shows: the selected [tab], each tab's push stack
/// ([stacks]) and the note Today's root shows ([todayNoteId]). The visible
/// note ([visibleNoteId]) is the top of the selected tab's stack, or
/// Today's note at Today's root, on iPhone and in the iPad's right column
/// alike (TD "Editor on mobile").
@immutable
class MobileSelectionState {
  const MobileSelectionState({
    this.tab = MobileTab.today,
    this.stacks = const {},
    this.todayNoteId,
  });

  /// The selected tab.
  final MobileTab tab;

  /// Each tab's push stack, bottom first. A tab with no entry shows its
  /// root (its list, or Today).
  final Map<MobileTab, List<MobileStackEntry>> stacks;

  /// The note Today's root shows: Today's Daily note, or the
  /// `virtual-today:<date>` id of a day without one
  /// ([MobileSelection.showToday]). Null until Today has one.
  final String? todayNoteId;

  /// [tab]'s push stack, bottom first; empty at its root.
  List<MobileStackEntry> stackOf(MobileTab tab) => stacks[tab] ?? const [];

  /// The top of the selected tab's stack, or null when it shows its root.
  MobileStackEntry? get top => stackOf(tab).lastOrNull;

  /// The visible note: the top of the selected tab's stack, else
  /// [todayNoteId] at Today's root, else null (a list tab's root).
  String? get visibleNoteId =>
      top?.noteId ?? (tab == MobileTab.today ? todayNoteId : null);

  MobileSelectionState _with({
    MobileTab? tab,
    Map<MobileTab, List<MobileStackEntry>>? stacks,
    String? todayNoteId,
  }) => MobileSelectionState(
    tab: tab ?? this.tab,
    stacks: stacks ?? this.stacks,
    todayNoteId: todayNoteId ?? this.todayNoteId,
  );

  MobileSelectionState _withStack(List<MobileStackEntry> stack) =>
      _with(stacks: {...stacks, tab: stack});
}

/// Mobile navigation (D8): one push stack per tab, and the only mobile
/// writer of `selectedNoteIdProvider`.
///
/// - Before the visible note changes (a tab switch, a push, a pop, the iPad
///   right column's note, Today's note) it flushes the editor's pending
///   save. It then loads only the note that becomes visible: one `GET` of
///   it, then `EditorController.loadNote`. A note that stays visible is not
///   loaded again; a `virtual-today:<date>` note is loaded with no `GET`.
/// - While that `GET` is in flight the editor holds no note, never the one
///   left (#102: its text would show, and take typing, under the new
///   note's screen).
/// - On a hosted vault a failed `GET` shows the note's queued save when it
///   has one, else, when the server could not be reached, the last copy of
///   that note loaded in this vault (as the desktop's
///   `editorNoteAsyncProvider`, #102, #105 AC7). A note shown that way, or
///   not shown, is read again on the next `vaultRevisionProvider` bump (the
///   server back, a resume), keeping what it shows if that read fails too.
/// - A list tab's root shows no note: the selection becomes null and the
///   editor holds none.
/// - A vault open resets every stack and Today's note, and selects Today
///   (Req 25).
///
/// Screens open notes only through [open], [openFromList], [selectTab],
/// [pop] and [showToday]; each completes once the note that became
/// visible, if any, is loaded (or its load failed).
class MobileSelection extends Notifier<MobileSelectionState> {
  int _nextEntryId = 0;

  /// Bumped by every load and vault change: a load whose number is no
  /// longer current lands nowhere.
  int _seq = 0;

  /// The note this selection last loaded into the editor, or null.
  String? _loaded;

  /// True while the visible note is not the server's copy: its read failed
  /// (a queued save or a last copy is shown, or nothing).
  bool _stale = false;

  /// The number of the load whose `GET` is in flight, or null.
  int? _reading;

  /// The last copy of each note read in the open vault, by id.
  final Map<String, Note> _copies = {};

  @override
  MobileSelectionState build() {
    ref.listen<VaultRef?>(currentVaultProvider, (previous, next) {
      if (previous == next) return;
      _seq++;
      _loaded = null;
      _stale = false;
      _reading = null;
      _copies.clear();
      state = const MobileSelectionState();
    });
    ref.listen<int>(vaultRevisionProvider, (_, _) => _readStaleAgain());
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
    await _show(state._with(tab: tab));
  }

  /// Pops the selected tab's top entry, if any. Completes once the note
  /// that became visible, if any, is loaded.
  Future<void> pop() async {
    final stack = state.stackOf(state.tab);
    if (stack.isEmpty) return;
    await _show(state._withStack(stack.sublist(0, stack.length - 1)));
  }

  /// Makes [noteId] the note Today's root shows: Today's Daily note, or
  /// the `virtual-today:<date>` id of a day without one. The virtual Today
  /// resolution (D9) comes here with the created note's id; the editor
  /// already holds that note, so nothing loads. While Today's root is
  /// visible [noteId] becomes the visible and selected note through the
  /// same flush-then-load path as the other navigation; otherwise it loads
  /// when Today's root is shown. Completes once it is loaded.
  Future<void> showToday(String noteId) =>
      _show(state._with(todayNoteId: noteId));

  /// Shows [tab] at its root: clears [tab]'s stack and selects it, through
  /// the same flush-then-show path as the other navigation. Every other
  /// tab's stack stays as it was (a footer tag opening the Tags root's tag
  /// notes screen, WI #260). Completes once the note that became visible,
  /// if any, is loaded.
  Future<void> showTabRoot(MobileTab tab) =>
      _show(state._with(tab: tab, stacks: {...state.stacks, tab: const []}));

  /// Note [noteId] was renamed to [title] (the phone map's central node,
  /// #373): every stack entry of it takes the new title, which the screen
  /// above it shows as its back label.
  void retitle(String noteId, String title) {
    if (title.isEmpty) return;
    final stale = state.stacks.values.any(
      (stack) => stack.any((x) => x.noteId == noteId && x.title != title),
    );
    if (!stale) return;
    state = state._with(
      stacks: {
        for (final e in state.stacks.entries)
          e.key: [
            for (final x in e.value)
              x.noteId == noteId && x.title != title ? x.withTitle(title) : x,
          ],
      },
    );
  }

  /// The copy of note [noteId] this selection last read from the open
  /// vault, or null when it has read none (the read view's meta line and
  /// role, WI #260: no second read of the note).
  Note? lastRead(String noteId) => _copies[noteId];

  MobileStackEntry _entry(String noteId) =>
      MobileStackEntry(id: _nextEntryId++, noteId: noteId);

  /// Shows [next], flushing the editor's pending save first when the
  /// visible note changes, then loads its visible note.
  Future<void> _show(MobileSelectionState next) async {
    if (next.visibleNoteId != state.visibleNoteId) {
      // Synchronous: the save captures the editor's text and is sent before
      // the next note's GET below.
      ref.read(editorControllerProvider.notifier).flushPendingSave();
    }
    state = next;
    await _loadVisible();
  }

  /// Reads the visible note again when it is stale and no read is in
  /// flight.
  void _readStaleAgain() {
    if (!_stale || _reading != null || state.visibleNoteId == null) return;
    ref.read(editorControllerProvider.notifier).flushPendingSave();
    unawaited(_loadVisible());
  }

  /// Loads the visible note into the editor unless it already holds it.
  Future<void> _loadVisible() async {
    final seq = ++_seq;
    final editor = ref.read(editorControllerProvider.notifier);
    final selected = ref.read(selectedNoteIdProvider.notifier);
    final target = state.visibleNoteId;
    final entryId = state.top?.id;
    if (target == null) {
      _stale = false;
      if (_loaded == null && selected.state == null) return;
      _loaded = null;
      selected.state = null;
      editor.loadNote(null);
      return;
    }
    // The virtual Today note the editor held has become [target] (D9).
    final resolved =
        VirtualTodayTab.dateOf(_loaded) != null &&
        editor.activeNoteId == target;
    if (!_stale && (target == _loaded || resolved)) {
      _loaded = target;
      selected.state = target;
      _titleEntry(entryId, ref.read(editorControllerProvider).title);
      return;
    }
    selected.state = target;
    final date = VirtualTodayTab.dateOf(target);
    if (date != null) {
      _loaded = target;
      _stale = false;
      editor.loadNote(virtualTodayNote(date));
      return;
    }
    // A stale note read again keeps what it shows while it is read.
    final keep = editor.activeNoteId == target;
    if (!keep) {
      _loaded = null;
      editor.loadNote(null);
    }
    final vault = ref.read(currentVaultProvider);
    final access = ref.read(vaultAccessProvider);
    Note? note;
    Object? error;
    _reading = seq;
    try {
      if (access != null) note = await access.notes.getNote(target);
    } catch (e) {
      error = e;
    } finally {
      if (_reading == seq) _reading = null;
    }
    if (seq != _seq || ref.read(currentVaultProvider) != vault) return;
    if (note != null) {
      _copies[target] = note;
      _stale = false;
    } else {
      _stale = true;
      if (keep) return;
      note = _fallback(vault, target, error);
      if (note == null) return;
    }
    _loaded = target;
    editor.loadNote(note);
    _titleEntry(entryId, note.title);
  }

  /// What a failed read of [noteId] shows on a hosted vault: its queued
  /// save (the editor opens it with the queued text, D16), else, when the
  /// server could not be reached, the last copy read in this vault.
  Note? _fallback(VaultRef? vault, String noteId, Object? error) {
    if (vault is! HostedVaultRef) return null;
    final queued = ref
        .read(pendingSaveQueueProvider.notifier)
        .entryFor(vault, noteId);
    if (queued != null) {
      return Note(
        id: noteId,
        title: queued.save.title,
        contentMd: queued.save.text,
        frontmatter: '{}',
        version: queued.save.baseVersion ?? 0,
        createdAt: 0,
        updatedAt: 0,
        tags: const [],
      );
    }
    if (error is VaultUnreachableException) return _copies[noteId];
    return null;
  }

  /// Records [title] on the stack entry [entryId], wherever it is.
  void _titleEntry(int? entryId, String title) {
    if (entryId == null || title.isEmpty) return;
    final untitled = state.stacks.values.any(
      (stack) => stack.any((x) => x.id == entryId && x.title != title),
    );
    if (!untitled) return;
    final stacks = {
      for (final e in state.stacks.entries)
        e.key: [
          for (final x in e.value)
            x.id == entryId && x.title != title ? x.withTitle(title) : x,
        ],
    };
    state = state._with(stacks: stacks);
  }
}

/// The Mobile app's navigation state ([MobileSelection]).
final mobileSelectionProvider =
    NotifierProvider<MobileSelection, MobileSelectionState>(
      MobileSelection.new,
    );
