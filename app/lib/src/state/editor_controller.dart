import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../db.dart';
import '../editor/conflict_merge.dart';
import '../editor/segments.dart';
import '../memex_cli.dart';
import '../vault_access/errors.dart';
import '../vault_access/vault_access.dart';
import 'clock.dart';
import 'hosted_connection_state.dart';
import 'mind_map_support.dart'
    show isMindMapUnsupported, kUpdateMemexForMindMaps;
import 'pending_saves.dart';
import 'tabs_state.dart' show VirtualTodayTab, tabsProvider;
import 'today_state.dart';
import 'vault_access_state.dart';
import 'vault_state.dart';

// The editor's state types are declared in vault_state.dart (owned by #18)
// and re-exported here so this file is the editor state's single import.
export 'vault_state.dart' show EditorStateValue, SaveStatus;

/// The unsaved text of a virtual Today note (#22), kept per date across tab
/// switches until its first-edit `memex add` resolves.
class _VirtualDraft {
  String text = '';

  /// The text sent with the in-flight `memex add`; null when none is.
  String? sent;

  /// The CLI message of the last failed `memex add` or read-back.
  String? error;

  /// The daily note an earlier `memex add` created (and [createdText], the
  /// text it was created with) when reading it back failed; null otherwise.
  String? createdId;
  String? createdText;

  /// On a hosted vault: the texts of earlier `add`s that timed out after
  /// they were sent, so the server may have created the note with one of
  /// them (L17).
  final List<String> maybeCreated = [];
}

/// A plain save held back while an earlier save of the note typed in the
/// same editor load is in flight (see `EditorController._deferredSaves`):
/// its text and title, the editor load it was typed in, and its base
/// version.
class _DeferredSave {
  _DeferredSave({
    required this.access,
    required this.loadSeq,
    required this.text,
    required this.rawTitle,
    required this.title,
    required this.baseVersion,
    required this.baseText,
    required this.baseTitle,
    required this.mindMap,
    required this.baseMindMap,
  });

  final VaultAccess access;
  final int loadSeq;

  /// The editor's `mind_map` when the save was held back (Spec #349 TD6).
  final Map<String, Object?>? mindMap;

  /// The note's `mind_map` at [baseVersion]: moves with it.
  Map<String, Object?>? baseMindMap;

  /// Moves onto the merged body when the earlier save merged (Req 34a).
  String text;
  final String rawTitle;
  final String? title;

  /// Moves onto the version the earlier save stored when it landed on this
  /// base (after a daily merge it stays).
  int baseVersion;

  /// The note's body at [baseVersion] (null when not known): moves with it.
  String? baseText;

  /// The note's title at [baseVersion] (null when not known): moves with it.
  String? baseTitle;
}

/// The save debounce: a save runs this long after the last edit (D14: on
/// [clockProvider]).
const saveDebounce = Duration(milliseconds: 500);

/// The inline error after a save and its merged retry both hit a
/// `version_conflict` (Req 60); the next debounce tick merges again.
const couldNotSaveMessage = "Couldn't save";

/// A non-daily conflict whose changes meet on a line (Req 34a): the
/// conflict state's message.
const _overlapMessage = 'update failed: version conflict';

/// Editor controller — owns the debounced save state for the open note.
/// Every read and write goes through `vaultAccessProvider` (D13); a read
/// that lands after the editor switched notes is never applied.
///
/// A daily note's save that hits a `version_conflict` refetches the note,
/// rebuilds the body with [mergeConflict] (the local person text, the
/// agent / quick-entry blocks the editor has not seen, the server's footer)
/// and retries once with the refetched version. When the retry conflicts
/// too, the local text stays, the error reads [couldNotSaveMessage] and the
/// next debounce tick (re-armed here) merges and saves again.
///
/// Any other note's save (not the Vault Guide) that hits a
/// `version_conflict` refetches the note and merges with [mergeNonDaily]
/// (Spec #7 Req 34a, D20): the base text (the body at the version the save
/// was based on), the local text and the server's. Changes on different
/// lines save merged once, on the refetched version, as the daily merge
/// does (a merged save that conflicts too merges again on the next tick);
/// a line changed on both sides saves nothing and shows the conflict. A
/// conflict whose server body already equals the local text (and title)
/// counts as saved, on the server's version.
///
/// For the virtual Today note (a [VirtualTodayTab], #22) the first edit
/// creates the daily note through [createDailyNote] instead of saving:
/// exactly one `add` at a time, and keystrokes typed while it is in flight
/// are saved to the note it yields.
///
/// On a hosted vault (#102, L16) a save or virtual Today create that can't
/// reach the vault server (`VaultUnreachableException`, or a `401`) keeps
/// its text in [pendingSaveQueueProvider] instead of showing an error.
/// Further edits replace the queued text and send nothing until the
/// server's connection status returns to connected; then every queued note
/// of the open vault retries once. A retry whose `version_conflict` shows
/// the queued text on the server counts as saved (L17 self-heal); a daily
/// note merges as above. Opening a queued note fills the editor from the
/// queue.
///
/// On a local vault a save that fails after the person left its note (or
/// opened it again) keeps its text: opening the note shows that text with
/// the failure's status and message, on the version it was based on, until
/// a later save of the note succeeds. A daily note's `version_conflict`
/// merges after it was left, as on a hosted vault.
class EditorController extends StateNotifier<EditorStateValue> {
  EditorController(this._ref)
    : super(
        const EditorStateValue(
          title: '',
          contentMd: '',
          status: SaveStatus.idle,
        ),
      ) {
    _ref.listen<VaultRef?>(
      currentVaultProvider,
      (_, vault) => _watchServer(vault),
      fireImmediately: true,
    );
    _followRestoredDrafts(); // A5 (#254): virtual Today restore.
  }

  final Ref _ref;
  Timer? _debounce;
  String? _activeNoteId;

  /// Every state the controller sets keeps [EditorStateValue.externalRevision]
  /// monotonic for the controller's life (D9, L22): a value built fresh (a
  /// load, a reload, a held or queued opening) carries the current count on;
  /// only [_showing] raises it.
  @override
  set state(EditorStateValue value) {
    final revision = super.state.externalRevision;
    super.state = value.externalRevision >= revision
        ? value
        : value.copyWith(externalRevision: revision);
  }

  /// [next], with [EditorStateValue.externalRevision] one above the current
  /// state's when it shows another body, title or `mind_map` than the editor
  /// shows now: the controller applies a change this device did not send
  /// (D9: [serverChanged], [reloadFromServer], a conflict merge).
  EditorStateValue _showing(EditorStateValue next) {
    final now = state;
    final changed =
        next.contentMd != now.contentMd ||
        next.title != now.title ||
        !viewStateEquals(next.mindMap, now.mindMap);
    return changed
        ? next.copyWith(externalRevision: now.externalRevision + 1)
        : next;
  }

  /// True while the editor's only edits since it was last clean are
  /// view-state changes ([onViewStateChanged]): a due save whose `mindMap`
  /// is back at its base then sends nothing and the editor is clean again.
  bool _viewOnly = false;

  /// The [holdSaves] holds not yet released.
  int _saveHolds = 0;

  /// A debounced save came due while a hold was on: it goes with the next
  /// flush, or through the debounce again once the last hold is released.
  bool _heldSaveDue = false;

  /// A save landed while a hold was on: its `vaultRevisionProvider` bump is
  /// left to the caller of the last [releaseSaves].
  bool _heldRevisionBump = false;

  /// The id of the note the editor currently holds, or null when none.
  String? get activeNoteId => _activeNoteId;

  /// Bumped by every [loadNote]: a save that lands after the editor
  /// switched notes (and maybe back) can tell.
  int _loadSeq = 0;

  /// The open hosted vault's connection status subscription.
  ProviderSubscription<HostedConnectionStatus?>? _serverSub;

  /// The queued saves (vault, note id) whose retry is in flight.
  final Set<(HostedVaultRef, String)> _retrying = {};

  /// Numbers every write of a note (a save, a retry, a save after leaving a
  /// resolved Today note) in send order.
  int _sendSeq = 0;

  /// The number of the latest write sent for each (vault, note id). A
  /// failed hosted write older than it is superseded by that later write:
  /// it never queues its older text (lead ruling, #102).
  final Map<(VaultRef?, String), int> _latestSent = {};

  /// The numbers of the plain saves and saves elsewhere of each (vault,
  /// note id) still in flight.
  final Map<(VaultRef?, String), Set<int>> _inFlight = {};

  /// The number of the write that queued each hosted (vault, note id)'s
  /// entry (see [_waitsForOlderWrite]).
  final Map<(HostedVaultRef, String), int> _queuedBy = {};

  /// The queued saves whose retry waits for an older write of the note
  /// still in flight; it runs once that write's outcome is applied.
  final Set<(HostedVaultRef, String)> _deferred = {};

  /// The editor load each plain save in flight was typed in, by its send
  /// number.
  final Map<int, int> _sentInLoad = {};

  /// The (vault, note id)s whose text the person is discarding
  /// ([reloadFromServer]), by the number of reloads reading: while one
  /// reads, no write of the note merges or is sent again, and its debounced
  /// save, held-back save and deferred retry wait.
  final Map<(VaultRef?, String), int> _discarding = {};

  /// The send number [reloadFromServer] took when it last discarded each
  /// (vault, note id)'s text: every write of the note sent before it is
  /// discarded ([_discardedBy]).
  final Map<(VaultRef?, String), int> _discardSeq = {};

  /// The plain save of each (vault, note id) held back while an earlier
  /// save of the note typed in the same editor load is in flight: its text
  /// was typed on top of that save's, and a save on the same base would
  /// conflict with it. One per note (the latest text); it goes once that
  /// save's outcome is applied ([_sendDeferred]). Every hosted save waits
  /// so; a local one waits only when [flushPendingSave] sends it, since
  /// once the person left the note no editor would show its conflict.
  final Map<(VaultRef?, String), _DeferredSave> _deferredSaves = {};

  /// The local saves that failed after the person left their note (or
  /// opened it again), by (vault, note id): the editor state that opening
  /// the note shows (the failed text and title on its base version, with
  /// the failure's status and message), and the failed save's send number.
  /// An entry goes once a later save of the note succeeds.
  final Map<
    (VaultRef?, String),
    ({EditorStateValue shown, int sendSeq, String? baseText, String? baseTitle})
  >
  _heldLocal = {};

  /// Set (to the base version) after a save and its merged retry both
  /// conflicted, or text was typed during a merged save: the next save goes
  /// straight to the merge. Null when the next save is plain.
  int? _mergeBase;

  /// The open note's body at a version: set with the editor's base version
  /// (`lastSavedVersion`) by every load, rebase and saved or merged save. A
  /// non-daily save's conflict merges against it (Spec #7 Req 34a, D20).
  /// Its title, when known, decides whether a merged save may send the
  /// editor's title ([_nonDailyMerge]).
  ({String noteId, int version, String text, String? title})? _base;

  /// Records [text] (and [title], null when not known) as note [id]'s body
  /// at [version] (see [_base]); clears it when the version or text is null.
  void _setBase(String id, int? version, String? text, [String? title]) {
    _base = version == null || text == null
        ? null
        : (noteId: id, version: version, text: text, title: title);
  }

  /// Note [id]'s title at [version] when [_base] holds it, otherwise null.
  String? _baseTitleOf(String id, int version) {
    final base = _base;
    return base != null && base.noteId == id && base.version == version
        ? base.title
        : null;
  }

  /// Note [id]'s body at [version] when [_base] holds it, otherwise null.
  String? _baseTextOf(String id, int version) {
    final base = _base;
    return base != null && base.noteId == id && base.version == version
        ? base.text
        : null;
  }

  /// The date of the open virtual Today note; null when a real note (or
  /// none) is open.
  String? _virtualDate;

  /// The vault the open virtual Today note belongs to (D20).
  VaultRef? _virtualVault;

  /// The virtual Today drafts by (vault, date) (D20): a vault's unsent or
  /// in-flight first Today edit never shows in, or is created in, another
  /// vault opened meanwhile.
  final Map<(VaultRef?, String), _VirtualDraft> _drafts = {};

  /// True while the editor shows the virtual Today note for [date] of
  /// [vault].
  bool _showsVirtual(VaultRef? vault, String date) =>
      _virtualDate == date && _virtualVault == vault;

  // --- A5 (#254) region: write-ahead and virtual Today restore. ---

  /// The open hosted note's edits the server has not confirmed yet (D10):
  /// its vault, id, title, text, base version and the body and title at
  /// that version. Null when the editor holds nothing unconfirmed (a clean
  /// or idle note, no note) and on a local vault.
  UnconfirmedSave? get unconfirmedSave {
    final id = _activeNoteId;
    final vault = _hostedVault();
    if (id == null || vault == null) return null;
    if (state.status == SaveStatus.idle || state.status == SaveStatus.clean) {
      return null;
    }
    final version = _virtualDate == null ? state.lastSavedVersion : null;
    return UnconfirmedSave(
      vault: vault,
      noteId: id,
      title: state.title,
      text: state.contentMd,
      baseVersion: version,
      baseText: version == null ? null : _baseTextOf(id, version),
      baseTitle: version == null ? null : _baseTitleOf(id, version),
      mindMap: state.mindMap,
      baseMindMap: state.baseMindMap,
    );
  }

  /// True while a write of note [noteId] in [vault] the server has not
  /// answered is still in the editor's hands: a save, retry or save
  /// elsewhere in flight or held back behind one, or, for a virtual Today
  /// tab's id in the open vault, the day's unsent text. The journal keeps a
  /// note's draft while this holds, shown or not.
  bool hasUnconfirmedWrite(HostedVaultRef vault, String noteId) {
    final date = VirtualTodayTab.dateOf(noteId);
    if (date != null) {
      return _ref.read(currentVaultProvider) == vault &&
          _drafts.containsKey((vault, date));
    }
    final key = (vault, noteId);
    return _inFlight.containsKey(key) ||
        _deferredSaves.containsKey(key) ||
        _retrying.contains(key) ||
        _deferred.contains(key);
  }

  /// Calls [listener] each time a write of a note leaves the editor's hands
  /// (a save, a save held back behind one, or a retry is done and its
  /// outcome applied), after [hasUnconfirmedWrite] already reads the new
  /// state: the journal removes a left note's draft then. The result stops
  /// the calls.
  void Function() onWriteSettled(void Function() listener) {
    _writeSettledListeners.add(listener);
    return () => _writeSettledListeners.remove(listener);
  }

  final List<void Function()> _writeSettledListeners = [];

  /// Tells every [onWriteSettled] listener that a write settled.
  void _notifyWriteSettled() {
    for (final l in [..._writeSettledListeners]) {
      l();
    }
  }

  /// Follows the queue and the open vault so a `virtual-today:` entry that
  /// [PendingSaveQueue.restore] brought back (before or after this editor
  /// was built) gets its [_VirtualDraft] again: without one [_retryQueued]
  /// never retries it. Only for a queue with a store (the Mobile app); the
  /// desktop queue never restores.
  void _followRestoredDrafts() {
    if (_queue.store == null) return;
    _ref.listen<List<QueuedSave>>(
      pendingSaveQueueProvider,
      (_, _) => _restoreVirtualDrafts(),
      fireImmediately: true,
    );
    _ref.listen<VaultRef?>(
      currentVaultProvider,
      (_, _) => _restoreVirtualDrafts(),
    );
  }

  /// Gives every queued `virtual-today:` entry of the open hosted vault
  /// with no [_VirtualDraft] for its date one holding the queued text. The
  /// text counts as possibly created already ([_VirtualDraft.maybeCreated]):
  /// the app may have been killed after the server made the daily note with
  /// it, so a daily note whose person section ends with it resolves as that
  /// create and the text is not added twice. So does the entry's
  /// [QueuedSave.baseText], the text an earlier add created the note with or
  /// may have ([_createdCandidate]).
  void _restoreVirtualDrafts() {
    final hosted = _hostedVault();
    if (hosted == null) return;
    for (final q in _queue.entriesOf(hosted)) {
      final date = VirtualTodayTab.dateOf(q.save.noteId);
      if (date == null || _drafts.containsKey((hosted, date))) continue;
      final created = q.baseText;
      _drafts[(hosted, date)] = _VirtualDraft()
        ..text = q.save.text
        ..maybeCreated.add(q.save.text);
      if (created != null && created != q.save.text) {
        _drafts[(hosted, date)]!.maybeCreated.add(created);
      }
    }
  }

  /// The text a virtual Today [draft]'s earlier add created its daily note
  /// with ([_VirtualDraft.createdText]), else the latest one that may have
  /// ([_VirtualDraft.maybeCreated]); null when none. A queued
  /// `virtual-today:` entry keeps it as its [QueuedSave.baseText] (it has no
  /// base otherwise), so a draft restored after the app was killed resolves
  /// as that create ([_restoreVirtualDrafts]) instead of adding its text to
  /// the note a second time.
  String? _createdCandidate(_VirtualDraft draft) =>
      draft.createdText ??
      (draft.maybeCreated.isEmpty ? null : draft.maybeCreated.last);

  // --- end A5 (#254) region. ---

  /// The note the open virtual Today note just became (see [takeResolved]).
  String? _resolvedNoteId;

  /// True, once, when the open virtual Today note just became [noteId]: the
  /// controller already holds that note's text and version, so the host keeps
  /// its editor text instead of loading the stored note.
  bool takeResolved(String noteId) {
    if (_resolvedNoteId != noteId) return false;
    _resolvedNoteId = null;
    return true;
  }

  /// The open note's text was put on a version it was not read at (a
  /// rebase whose read missed that version): a save's conflict on it has no
  /// base to merge against (Req 34a) and shows the conflict state.
  void forgetMergeBase() => _base = null;

  /// The open note's body at the editor's base version
  /// (`state.lastSavedVersion`) when known, otherwise null: the base a
  /// non-daily conflict merges against (Req 34a). Read-only; the Mobile
  /// conflict view merges against it when a conflict carries no merge data
  /// (lead ruling L-264b-2).
  String? get baseText {
    final id = _activeNoteId;
    final version = state.lastSavedVersion;
    if (id == null || _virtualDate != null || version == null) return null;
    return _baseTextOf(id, version);
  }

  /// The editor text that a non-daily merged save (Spec #7 Req 34a) put in
  /// the editor: the merged body, or the person's typing moved onto it. Null
  /// once the editor takes text from anywhere else (a load, a server change,
  /// typing). The host carries the caret onto the person's line only when the
  /// editor shows this text; any other text from outside (a polled write, a
  /// daily merge) keeps the caret's offsets, clamped.
  String? get mergedText => _mergedText;
  String? _mergedText;

  void loadNote(Note? note) {
    final previous = _activeNoteId;
    final pending = _debounce?.isActive == true || _heldSaveDue;
    _cancelDebounce();
    _loadSeq++;
    _mergeBase = null;
    _base = null;
    _mergedText = null;
    _resolvedNoteId = null;
    _viewOnly = false;
    final leaving = _virtualDate;
    final leavingVault = _virtualVault;
    _virtualDate = null;
    _virtualVault = null;
    // Leaving the virtual Today note before its first edit was sent: send
    // it now so nothing typed is lost (into its own vault, D20).
    if (leaving != null && pending) {
      unawaited(_createDaily(leaving, leavingVault));
    }
    final date = VirtualTodayTab.dateOf(note?.id);
    if (note != null && date != null) {
      final vault = _ref.read(currentVaultProvider);
      _activeNoteId = note.id;
      _virtualDate = date;
      _virtualVault = vault;
      final draft = _drafts[(vault, date)];
      final queued = _queuedOf(note.id);
      state = EditorStateValue(
        title: note.title,
        contentMd: draft?.text ?? queued?.save.text ?? '',
        status: queued != null && draft?.sent == null
            ? queued.heldStatus ?? SaveStatus.dirty
            : draft?.sent == null
            ? SaveStatus.idle
            : SaveStatus.saving,
        errorMessage: queued?.heldMessage ?? draft?.error,
      );
      return;
    }
    if (note == null) {
      _activeNoteId = null;
      state = const EditorStateValue(
        title: '',
        contentMd: '',
        status: SaveStatus.idle,
      );
      return;
    }
    _activeNoteId = note.id;
    // A queued note opens with its queued text and base version, never the
    // server copy (D16).
    final queued = _queuedOf(note.id);
    if (queued != null) {
      _showQueued(queued, stored: note.mindMap);
      return;
    }
    // A local save of this note that failed after it was left: opening the
    // note shows its text and failure, never the stored copy. Loading the
    // shown note again (a rebase onto a new version, which puts the
    // editor's text back on top) takes the stored copy and drops the hold.
    final heldKey = (_ref.read(currentVaultProvider), note.id);
    if (previous == note.id) {
      _heldLocal.remove(heldKey);
    } else {
      final held = _heldLocal[heldKey];
      if (held != null) {
        state = held.shown;
        _setBase(
          note.id,
          held.shown.lastSavedVersion,
          held.baseText,
          held.baseTitle,
        );
        return;
      }
    }
    final mindMap = note.mindMap;
    // Loading the shown note again (a rebase onto a new version; the caller
    // puts the editor's title and text back on top) keeps a view state not
    // yet saved on top of the stored one, dirty, and its save comes due.
    final shown = state.mindMap;
    final keepMap =
        previous == note.id &&
        !viewStateEquals(shown, state.baseMindMap) &&
        !viewStateEquals(shown, mindMap);
    state = EditorStateValue(
      title: note.title,
      contentMd: note.contentMd,
      status: keepMap ? SaveStatus.dirty : SaveStatus.clean,
      lastSavedVersion: note.version,
      mindMap: keepMap ? shown : mindMap,
      baseMindMap: mindMap,
    );
    _setBase(note.id, note.version, note.contentMd, note.title);
    if (keepMap) {
      _viewOnly = true;
      _scheduleSave();
    }
  }

  void onTitleChanged(String value) {
    if (_activeNoteId == null) return;
    if (value == state.title) return; // no-op (e.g. programmatic re-hydration)
    _viewOnly = false;
    state = state.copyWith(
      title: value,
      status: SaveStatus.dirty,
      clearError: true,
    );
    _updateQueued();
    _scheduleSave();
  }

  void onContentChanged(String value) {
    if (_activeNoteId == null) return;
    if (value == state.contentMd) return; // no-op (programmatic re-hydration)
    _viewOnly = false;
    _mergedText = null;
    state = state.copyWith(
      contentMd: value,
      status: SaveStatus.dirty,
      clearError: true,
    );
    final date = _virtualDate;
    if (date != null) {
      final draft =
          _drafts.putIfAbsent((_virtualVault, date), _VirtualDraft.new)
            ..text = value
            ..error = null;
      _updateQueued();
      // One add only: while it is in flight the text waits for its note.
      if (draft.sent != null) return;
    } else {
      _updateQueued();
    }
    _scheduleSave();
  }

  /// The map side's view-state change (Spec #349 TD6): sets the editor's
  /// `mindMap` to [mindMap], marks the editor dirty and schedules the
  /// debounced save. A no-op without an active note or when [mindMap] is
  /// deep-equal (key order ignored) to the current one.
  ///
  /// [onContentChanged] returns early on an unchanged body, so a fold-only
  /// change saves through here. A queued save of the note takes the new
  /// `mindMap` as it takes new text. Never for the virtual Today note.
  /// A null [mindMap] is stored as given: the note has no `mind_map`.
  void onViewStateChanged(Map<String, Object?>? mindMap) {
    if (_activeNoteId == null || _virtualDate != null) return;
    if (viewStateEquals(mindMap, state.mindMap)) return;
    if (state.status == SaveStatus.clean) _viewOnly = true;
    state = state.copyWith(
      mindMap: (mindMap,),
      status: SaveStatus.dirty,
      clearError: true,
    );
    _updateQueued();
    _scheduleSave();
  }

  /// Discards the open note's local text: reads the note from the server
  /// and shows its text and title on the server's version, clean, with the
  /// conflict cleared, and removes the note's queued save. Cancels a save
  /// debounce waiting, so no older text is sent afterwards; writes nothing.
  /// The server body becomes the merge base of the next save's conflict.
  /// The server's `mind_map` becomes the editor's `mindMap` and its base;
  /// `externalRevision` rises by one when the server's body, title or
  /// `mind_map` differ from what the editor showed (Spec #349 TD6).
  ///
  /// While the read is in flight no write of the note merges or is sent
  /// again (a conflict it meets stands), and its debounced save, held-back
  /// save and deferred retry wait. A write of the discarded text still in
  /// flight afterwards (a save or a queued retry) neither merges, queues,
  /// holds nor shows its outcome; when the server took it, the editor,
  /// still clean on an older version, shows what the server holds
  /// ([_showLanded]), and nothing is written to undo it.
  ///
  /// When the read fails (or finds no note) nothing is discarded: the text,
  /// status and queued save stay, what waited goes again, and the error is
  /// rethrown. A read that lands after the editor switched notes (or loaded
  /// the note again) changes nothing. Does nothing for the virtual Today
  /// note or when no note is open.
  Future<void> reloadFromServer() async {
    final id = _activeNoteId;
    final access = _ref.read(vaultAccessProvider);
    if (id == null || _virtualDate != null || access == null) return;
    final vault = _ref.read(currentVaultProvider);
    final seq = _loadSeq;
    final key = (vault, id);
    _discarding[key] = (_discarding[key] ?? 0) + 1;
    final Note note;
    try {
      note =
          await access.notes.getNote(id) ??
          (throw MemexException('reload failed: note $id not found'));
    } on Object {
      _endDiscard(key, resume: true);
      rethrow;
    }
    if (!mounted ||
        !_showsLoad(id, seq) ||
        _ref.read(currentVaultProvider) != vault) {
      _endDiscard(key, resume: true);
      return;
    }
    _endDiscard(key, resume: false);
    // Discards every older write of the note still in flight.
    _discardSeq[key] = _sent(vault, id);
    if (vault is HostedVaultRef) {
      _queue.remove(vault, id);
      _queuedBy.remove((vault, id));
      _deferred.remove((vault, id));
    }
    _deferredSaves.remove(key);
    _heldLocal.remove(key);
    _cancelDebounce();
    // An older save still in flight sees the note as opened again.
    _loadSeq++;
    _mergeBase = null;
    _mergedText = null;
    _viewOnly = false;
    final mindMap = note.mindMap;
    state = _showing(
      EditorStateValue(
        title: note.title,
        contentMd: note.contentMd,
        status: SaveStatus.clean,
        lastSavedVersion: note.version,
        mindMap: mindMap,
        baseMindMap: mindMap,
      ),
    );
    _setBase(id, note.version, note.contentMd, note.title);
    // The held-back save dropped above no longer runs into the vault: a
    // [savesSettled] call waiting on it completes now.
    _wakeSettleWaiters();
  }

  /// True when the person discarded note [id]'s text in [vault]
  /// ([reloadFromServer]) after write [sendSeq] of it was sent.
  bool _discardedBy(VaultRef? vault, String id, int sendSeq) =>
      (_discardSeq[(vault, id)] ?? 0) > sendSeq;

  /// True while write [sendSeq] of note [id] in [vault] must not merge or
  /// be sent again: the person is discarding its text, or discarded it
  /// after it was sent.
  bool _mergeBlocked(VaultRef? vault, String id, int sendSeq) =>
      _discarding.containsKey((vault, id)) || _discardedBy(vault, id, sendSeq);

  /// A write of note [id] in [vault] whose text the person discarded while
  /// it was in flight landed: the server took [body] (titled [title], null
  /// when not known, and with `mind_map` [mindMap]'s `.$1`, null when not
  /// known) at [version]. While the editor shows the note clean on an older
  /// version, it shows that instead, the text the server holds; nothing is
  /// written to undo it. Like the reload it completes, it raises
  /// `externalRevision` when what the editor shows changes.
  void _showLanded(
    VaultRef? vault,
    String id, {
    required String body,
    required int version,
    required String? title,
    required (Map<String, Object?>?,)? mindMap,
  }) {
    if (_activeNoteId != id ||
        _virtualDate != null ||
        _ref.read(currentVaultProvider) != vault) {
      return;
    }
    final shown = state.lastSavedVersion;
    if (state.status != SaveStatus.clean || shown == null || shown >= version) {
      return;
    }
    final storedTitle = title ?? state.title;
    final storedMap = mindMap == null ? state.baseMindMap : mindMap.$1;
    _mergeBase = null;
    _mergedText = null;
    state = _showing(
      EditorStateValue(
        title: storedTitle,
        contentMd: body,
        status: SaveStatus.clean,
        lastSavedVersion: version,
        mindMap: storedMap,
        baseMindMap: storedMap,
      ),
    );
    _setBase(id, version, body, storedTitle);
  }

  /// One [reloadFromServer] of (vault, note id) [key] ended. With [resume]
  /// (it discarded nothing), once no reload of the note runs, what waited
  /// for it goes: the held-back save and deferred retry of the note
  /// ([_runHeldBack]), and the debounced save that came due while the note
  /// is still open.
  void _endDiscard((VaultRef?, String) key, {required bool resume}) {
    final left = _discarding[key]! - 1;
    if (left > 0) {
      _discarding[key] = left;
      return;
    }
    _discarding.remove(key);
    if (!resume || !mounted) return;
    _runHeldBack(key.$1, key.$2);
    if (_heldSaveDue &&
        _saveHolds == 0 &&
        _activeNoteId == key.$2 &&
        _virtualDate == null &&
        _ref.read(currentVaultProvider) == key.$1) {
      _scheduleSave();
    }
  }

  /// True while the person discards the open note's text
  /// ([reloadFromServer]).
  bool get _discardingOpen =>
      _activeNoteId != null &&
      _virtualDate == null &&
      _discarding.containsKey((_ref.read(currentVaultProvider), _activeNoteId));

  /// Hides the save error (the inline error's dismiss); the status stays.
  void dismissError() {
    state = state.copyWith(clearError: true);
  }

  /// The poller saw note [noteId] change on disk (WI #28). Reads the stored
  /// note through `VaultAccess.notes` and completes with false when the
  /// stored version is the editor's own base version (its last save or load)
  /// or the editor shows another note (also when it switched notes while the
  /// read was in flight), true for a foreign change. A foreign change to the
  /// open note is applied when the editor is clean as the read lands: the
  /// server body, title and `mind_map` become the editor's (and the bases),
  /// its version the base, and `externalRevision` rises by one when any of
  /// the three differs from what the editor showed (a version-only change
  /// moves the version alone). A dirty editor keeps its text, title and
  /// `mindMap`; its next save conflicts and merges.
  Future<bool> serverChanged(String noteId) async {
    if (_activeNoteId != noteId) return false;
    final access = _ref.read(vaultAccessProvider);
    if (access == null) return false;
    final note = await access.notes.getNote(noteId);
    if (note == null ||
        _activeNoteId != noteId ||
        note.version == state.lastSavedVersion) {
      return false;
    }
    if (state.status == SaveStatus.clean) {
      _mergedText = null;
      final serverMap = note.mindMap;
      // A deep-equal map keeps the editor's instance.
      final mindMap = viewStateEquals(serverMap, state.mindMap)
          ? state.mindMap
          : serverMap;
      state = _showing(
        state.copyWith(
          contentMd: note.contentMd,
          // The server stores the title trimmed: the editor's own title,
          // saved, stays as typed.
          title: note.title == state.title.trim() ? null : note.title,
          lastSavedVersion: note.version,
          mindMap: (mindMap,),
          baseMindMap: (mindMap,),
        ),
      );
      _setBase(noteId, note.version, note.contentMd, note.title);
    }
    return true;
  }

  /// Saves now when a save debounce is pending (cancelling it) or a save is
  /// held ([holdSaves]); otherwise does nothing. Synchronous: the save captures the editor's state before
  /// it first awaits, so a caller may switch notes right after (D14, B3
  /// Cmd+click). On any vault, while an earlier save of the note typed in
  /// the same editor load is in flight, the flushed save waits for it and
  /// goes on the version it stored, never beside it.
  void flushPendingSave() {
    if (!_savePending) return;
    _cancelDebounce();
    unawaited(_save(leaving: true));
  }

  /// [flushPendingSave] for a caller that must not go on until the edit is
  /// stored: true when the editor holds nothing unsaved (no save was pending
  /// and the status is idle or clean, or the flushed save landed); false when
  /// the editor still holds text that is not stored: the flushed save failed
  /// or waits, a save is in flight, or an earlier save failed or conflicted
  /// (the editor keeps the text and shows the failure).
  Future<bool> flushPendingSaveAndWait() async {
    if (_savePending) {
      _cancelDebounce();
      await _save(leaving: true);
    }
    return switch (state.status) {
      SaveStatus.idle || SaveStatus.clean => true,
      SaveStatus.dirty ||
      SaveStatus.saving ||
      SaveStatus.error ||
      SaveStatus.conflict => false,
    };
  }

  /// Completes once nothing more of the editor writes into [vault]: every
  /// save of [vault] in flight has landed (or failed), and so has every save
  /// of it held back behind one (the flushed save of [flushPendingSave]),
  /// every virtual Today create in it and every save of a note the person
  /// left. Completes at once when there is none. Saves of another vault don't
  /// hold it. The open-vault delete awaits it after the close, before the
  /// Trash call (Spec #357 Req 28.4).
  Future<void> savesSettled(VaultRef vault) {
    if (!mounted || !_writesInto(vault)) return Future<void>.value();
    final waiter = Completer<void>();
    _settleWaiters.add((vault: vault, done: waiter));
    return waiter.future;
  }

  /// The [savesSettled] calls still waiting, with their vault.
  final List<({VaultRef vault, Completer<void> done})> _settleWaiters = [];

  /// True while a save of [vault] is in flight or held back behind one, or
  /// a write [_counted] holds runs into it.
  bool _writesInto(VaultRef vault) =>
      _inFlight.keys.any((k) => k.$1 == vault) ||
      _deferredSaves.keys.any((k) => k.$1 == vault) ||
      _otherWrites.containsKey(vault);

  /// The writes running into each vault that [_inFlight] does not hold
  /// (virtual Today creates and saves of a note the person left), by count.
  final Map<VaultRef?, int> _otherWrites = {};

  /// Runs [write] into [into] (the open vault when null), counted in
  /// [_otherWrites] until it ends, so [savesSettled] waits for it. [write]
  /// starts at once, before this first awaits.
  Future<void> _counted(Future<void> Function() write, [VaultRef? into]) async {
    final vault = into ?? _ref.read(currentVaultProvider);
    _otherWrites[vault] = (_otherWrites[vault] ?? 0) + 1;
    try {
      await write();
    } finally {
      final left = _otherWrites[vault]! - 1;
      if (left == 0) {
        _otherWrites.remove(vault);
      } else {
        _otherWrites[vault] = left;
      }
      _wakeSettleWaiters();
    }
  }

  /// Completes every [savesSettled] call whose vault has nothing left to
  /// write; with [all], every one (the controller is gone, so nothing held
  /// back will go).
  void _wakeSettleWaiters({bool all = false}) {
    if (_settleWaiters.isEmpty) return;
    final done = [
      for (final w in _settleWaiters)
        if (all || !_writesInto(w.vault)) w,
    ];
    for (final w in done) {
      _settleWaiters.remove(w);
      w.done.complete();
    }
  }

  /// Holds the editor's debounced saves, and the `vaultRevisionProvider`
  /// bump of every save that lands, until [releaseSaves]: for a write to the
  /// open note that runs beside the editor (an echo link, #429), so a save
  /// typed during it is not sent on the version the write replaces (a
  /// version conflict), and the write and the saves around it reach the
  /// revision's watchers as one bump. A flush ([flushPendingSave],
  /// [flushPendingSaveAndWait], a note switch) still sends at once, a held
  /// save among them. Each call needs one [releaseSaves].
  void holdSaves() => _saveHolds++;

  /// Ends one [holdSaves] hold. Once none is left, a save that came due
  /// during the holds goes through the save debounce again, and the result
  /// is true when a save landed during them: its revision bump was not made,
  /// so the caller makes it (one bump, also for its own write). While
  /// another hold is on, the result is false and the bump stays held.
  bool releaseSaves() {
    if (_saveHolds == 0) return false;
    _saveHolds--;
    if (_saveHolds > 0) return false;
    if (_heldSaveDue) {
      _heldSaveDue = false;
      if (mounted &&
          _debounce?.isActive != true &&
          state.status == SaveStatus.dirty) {
        _scheduleSave();
      }
    }
    final bump = _heldRevisionBump;
    _heldRevisionBump = false;
    return bump;
  }

  /// True when a debounced save is waiting: on its timer or held.
  bool get _savePending => _debounce?.isActive == true || _heldSaveDue;

  /// Cancels the debounced save waiting, on its timer or held.
  void _cancelDebounce() {
    _debounce?.cancel();
    _heldSaveDue = false;
  }

  /// Bumps `vaultRevisionProvider` after a save landed, or leaves the bump
  /// to [releaseSaves] while a hold is on.
  void _bumpRevision() {
    if (_saveHolds > 0) {
      _heldRevisionBump = true;
      return;
    }
    _ref.read(vaultRevisionProvider.notifier).state++;
  }

  void _scheduleSave() {
    _cancelDebounce();
    _debounce = _ref.read(clockProvider).after(saveDebounce, () {
      // Due during a hold, or while the open note's text is discarded: the
      // save is held, and a flush still sends it.
      if (_saveHolds > 0 || _discardingOpen) {
        _heldSaveDue = true;
        return;
      }
      unawaited(_save());
    });
  }

  /// Saves the open note's text. [leaving]: [flushPendingSave] sent it, as
  /// the person leaves the note.
  Future<void> _save({bool leaving = false}) async {
    final date = _virtualDate;
    if (date != null) return _createDaily(date, _virtualVault);
    final id = _activeNoteId;
    if (id == null) return;
    final access = _ref.read(vaultAccessProvider);
    final version = state.lastSavedVersion;
    if (access == null || !access.canWrite || version == null) return;
    final viewOnly = _viewOnly;
    _viewOnly = false;
    if (viewOnly &&
        state.status == SaveStatus.dirty &&
        viewStateEquals(state.mindMap, state.baseMindMap)) {
      // Only view-state changes since the editor was clean, and the map is
      // back at its base: nothing to send (Spec #349 TD6).
      state = state.copyWith(status: SaveStatus.clean);
      return;
    }

    final local = state.contentMd;
    final rawTitle = state.title;
    final mindMap = state.mindMap;
    final baseMindMap = state.baseMindMap;
    final title = rawTitle.trim().isEmpty ? null : rawTitle.trim();
    final vault = _ref.read(currentVaultProvider);
    final hosted = vault is HostedVaultRef ? vault : null;
    if (hosted != null) {
      final queued = _queue.entryFor(hosted, id);
      if (queued != null) {
        // Queued: the text waits in the queue until the server answers,
        // then goes as the retry.
        _queue.updateText(
          hosted,
          id,
          local,
          title: rawTitle,
          sendTitle: title,
          mindMap: (mindMap,),
        );
        if (_retrying.contains((hosted, id))) {
          if (queued.heldStatus == null) {
            state = state.copyWith(status: SaveStatus.dirty, clearError: true);
          }
          return;
        }
        if (!_connected(hosted)) {
          // The edit can't be sent now: a held save waits for the server
          // again, with its label.
          _queue.release(hosted, id);
          state = state.copyWith(status: SaveStatus.dirty, clearError: true);
          return;
        }
        if (_waitsForPhoto(hosted, local)) {
          // A6 (#255): Req 52. The text references a photo not uploaded
          // yet: it waits in the queue, and the retry driver's pass sends
          // it once that upload succeeds.
          state = state.copyWith(status: SaveStatus.dirty, clearError: true);
          return;
        }
        _cancelDebounce();
        if (_waitsForOlderWrite(hosted, id)) {
          // An older write of the note is still in flight: the retry goes
          // once its outcome is applied.
          _deferred.add((hosted, id));
          state = state.copyWith(status: SaveStatus.dirty, clearError: true);
          return;
        }
        return _retry(hosted, access, _queue.entryFor(hosted, id)!);
      }
    }
    if ((hosted != null || leaving) && _waitsForOwnSave(vault, id, _loadSeq)) {
      // An earlier save of this text is still in flight: this save goes
      // once it lands, on the version it stored, never beside it.
      _cancelDebounce();
      _deferredSaves[(vault, id)] = _DeferredSave(
        access: access,
        loadSeq: _loadSeq,
        text: local,
        rawTitle: rawTitle,
        title: title,
        baseVersion: version,
        baseText: _baseTextOf(id, version),
        baseTitle: _baseTitleOf(id, version),
        mindMap: mindMap,
        baseMindMap: baseMindMap,
      );
      return;
    }
    return _send(
      access,
      vault,
      id,
      seq: _loadSeq,
      local: local,
      rawTitle: rawTitle,
      title: title,
      version: version,
      baseText: _baseTextOf(id, version),
      baseTitle: _baseTitleOf(id, version),
      mindMap: mindMap,
      baseMindMap: baseMindMap,
      merging: _mergeBase != null,
    );
  }

  /// Sends [local] (titled [rawTitle], sending [title]) as note [id]'s
  /// save in [vault] on [version] (whose body is [baseText], null when not
  /// known) through [access], typed in editor load [seq]; [merging] goes
  /// straight to the merge. The outcome reaches the editor only while it
  /// shows note [id]. A `version_conflict` merges (a daily note's through
  /// [_mergeAndSave], any other but the Vault Guide's through
  /// [mergeNonDaily] against [baseText]) after the note was left too; a
  /// non-daily one whose server body (and title) is [local] counts as
  /// saved. On a hosted
  /// vault any other `version_conflict` of a save the editor no longer
  /// shows in load [seq] is queued as a held conflict ([_queueFailedSave]);
  /// on a local vault any failure of such a save is held for the note
  /// ([_holdLocal]). Neither is dropped.
  ///
  /// Spec #349 TD6: the save sends [mindMap] (the editor's `mind_map`) only
  /// when it is not deep-equal to [baseMindMap] (the one at [version]), in
  /// the same update as the body. On a conflict `mind_map` is
  /// last-writer-wins: a sent map goes with the merged save, and with none
  /// sent the editor adopts the refetched server's. The server counts as
  /// already holding this save only when its `mind_map` also deep-equals
  /// the sent one. A landed save makes the stored map the base
  /// (write-through); a conflict merge that shows a body or map this device
  /// did not send raises `externalRevision`. An older local CLI's refusal
  /// of the flag shows [kUpdateMemexForMindMaps].
  Future<void> _send(
    VaultAccess access,
    VaultRef? vault,
    String id, {
    required int seq,
    required String local,
    required String rawTitle,
    required String? title,
    required int version,
    required String? baseText,
    required String? baseTitle,
    required Map<String, Object?>? mindMap,
    required Map<String, Object?>? baseMindMap,
    required bool merging,
  }) async {
    final hosted = vault is HostedVaultRef ? vault : null;
    final sendMap = viewStateEquals(mindMap, baseMindMap) ? null : mindMap;
    final sendSeq = _sent(vault, id);
    _sending(vault, id, sendSeq);
    _sentInLoad[sendSeq] = seq;
    if (_activeNoteId == id && _virtualDate == null && _loadSeq == seq) {
      state = state.copyWith(status: SaveStatus.saving, clearError: true);
    }
    // The refetched note and the conflicting places when a line changed on
    // both sides (a non-daily overlap): the conflict state's data.
    ({Note server, List<ConflictHunk> hunks})? overlap;
    try {
      ({NoteUpdateResult result, String body})? saved;
      Note? refetched;
      if (!merging) {
        try {
          final result = await access.notes.updateNote(
            noteId: id,
            expectedVersion: version,
            title: title,
            contentMd: local,
            mindMap: sendMap,
          );
          saved = (result: result, body: local);
        } on MemexException catch (e) {
          // A conflict merges (Req 60, Req 34a), also after the note was
          // left; other failures surface.
          if (e.kind != MemexErrorKind.versionConflict) rethrow;
          // The conflict refetch: the stored note's role decides, and it is
          // the merge's server side.
          final server = refetched = await access.notes.getNote(id);
          // The Vault Guide never merges: its conflicts surface as before.
          if (server == null || server.role == 'guide') rethrow;
          // The person is discarding this text ([reloadFromServer]):
          // nothing merges or is sent again, and the conflict stands.
          if (_mergeBlocked(vault, id, sendSeq)) rethrow;
          if (server.role == 'daily') {
            merging = true;
          } else if (server.contentMd == local &&
              (title == null || server.title == title) &&
              (sendMap == null || viewStateEquals(server.mindMap, sendMap))) {
            // The server already holds this text (and the sent map): saved,
            // on its version, with no merge.
            saved = (
              result: NoteUpdateResult(
                noteId: id,
                version: server.version,
                updatedAt: server.updatedAt,
              ),
              body: local,
            );
          } else {
            final merge = _nonDailyMerge(
              server,
              baseText,
              local,
              title,
              baseTitle,
            );
            // A line changed on both sides: the conflict stands, with the
            // server's text and the conflicting places.
            if (merge is NonDailyOverlap) {
              overlap = (server: server, hunks: merge.hunks);
            }
            if (merge is! NonDailyMerged) rethrow;
            merging = true;
            saved = await _saveMerged(
              access,
              server,
              title,
              merge.text,
              mindMap: sendMap,
            );
          }
        }
      } else {
        // Straight to the merge: a merged save conflicted, or text was
        // typed during one.
        final server = refetched = await access.notes.getNote(id);
        if (server == null) {
          throw MemexException('update failed: note $id not found');
        }
        if (_mergeBlocked(vault, id, sendSeq)) {
          // The person is discarding this text ([reloadFromServer]):
          // nothing merges or is sent, and the conflict stands.
          throw MemexException(
            couldNotSaveMessage,
            kind: MemexErrorKind.versionConflict,
            code: 'version_conflict',
          );
        }
        if (server.role != 'daily') {
          final merge = _nonDailyMerge(
            server,
            baseText,
            local,
            title,
            baseTitle,
          );
          if (merge is! NonDailyMerged) {
            // Nothing merges: a plain conflict, which the next tick does
            // not retry.
            if (merge is NonDailyOverlap) {
              overlap = (server: server, hunks: merge.hunks);
            }
            merging = false;
            throw MemexException(
              _overlapMessage,
              kind: MemexErrorKind.versionConflict,
              code: 'version_conflict',
            );
          }
          saved = await _saveMerged(
            access,
            server,
            title,
            merge.text,
            mindMap: sendMap,
          );
        }
      }
      saved ??= await _mergeAndSave(
        access,
        noteId: id,
        baseVersion: version,
        local: local,
        title: title,
        server: refetched,
      );
      final mergedNonDaily = merging && refetched?.role != 'daily';
      // The title the save left on the server (null when not known).
      final storedTitle = title ?? (merging ? refetched?.title : baseTitle);
      // The `mind_map` the save left on the server: the sent one, else the
      // refetched server's; null when unchanged since [baseMindMap].
      final storedMap = sendMap != null
          ? (sendMap,)
          : refetched == null
          ? null
          : (refetched.mindMap,);
      final landedMap = storedMap ?? (baseMindMap,);
      if (_discardedBy(vault, id, sendSeq)) {
        // The person discarded this text while it was in flight.
        _showLanded(
          vault,
          id,
          body: saved.body,
          version: saved.result.version,
          title: storedTitle,
          mindMap: storedMap,
        );
        _bumpRevision();
        return;
      }
      final deferred = _deferredSaves[(vault, id)];
      if (deferred != null && deferred.baseVersion == version) {
        // A non-daily merge stored the merged body: the held-back text
        // moves onto it, unless it changed a line the merge touched (its
        // send then meets the conflict).
        final moved = mergedNonDaily
            ? _carryTyped(local, deferred.text, saved.body)
            : null;
        if (!merging) {
          deferred
            ..baseVersion = saved.result.version
            ..baseText = local
            ..baseTitle = storedTitle
            ..baseMindMap = landedMap.$1;
        } else if (moved != null) {
          deferred
            ..text = moved
            ..baseVersion = saved.result.version
            ..baseText = saved.body
            ..baseTitle = storedTitle
            ..baseMindMap = landedMap.$1;
        }
      }
      // An older failed save of the note held its text: this later one
      // saved newer text.
      final heldLocal = _heldLocal[(vault, id)];
      if (heldLocal != null && heldLocal.sendSeq < sendSeq) {
        _heldLocal.remove((vault, id));
      }
      final stillQueued =
          hosted != null &&
          _afterSave(
            hosted,
            id,
            sendSeq,
            sent: local,
            sentMindMap: (mindMap,),
            baseVersion: version,
            savedVersion: saved.result.version,
            merged: merging,
            savedTitle: storedTitle,
            savedMindMap: landedMap,
          );
      if (_activeNoteId != id) return;
      _mergeBase = null;
      // The editor's `mindMap` is still the one this save carried: it takes
      // the stored map (the server's, when none was sent). Otherwise the
      // newer view state stays, dirty.
      final mapSame = viewStateEquals(state.mindMap, mindMap);
      final later = stillQueued ? _queue.entryFor(hosted, id) : null;
      if (later != null) {
        // A later save of this note queued newer text: the editor keeps
        // its text and the queued save's base and status.
        state = state.copyWith(
          status: later.heldStatus ?? SaveStatus.dirty,
          lastSavedVersion: later.save.baseVersion,
          errorMessage: later.heldMessage,
          clearError: later.heldMessage == null,
          baseMindMap: (later.baseMindMap,),
        );
        _setBase(id, later.save.baseVersion, later.baseText, later.baseTitle);
      } else if (merging && state.contentMd != local && !mergedNonDaily) {
        // Typed during the daily merged save: the new text lacks the merged
        // blocks, so the next save merges again from the same base.
        _mergeBase = version;
        state = state.copyWith(status: SaveStatus.dirty);
      } else if (merging && state.contentMd != local) {
        // Typed during the non-daily merged save: the new text moves onto
        // the merged body (its base is the text this save sent) and saves
        // next, on the merged version. Merging it again against the old
        // base would meet the person's own saved change as an overlap.
        switch (_carry(local, state.contentMd, saved.body)) {
          case NonDailyOverlap(:final hunks):
            // The typing changed a line the server's changes touch: the
            // conflict stands, on the old base, against the merged body.
            state = state.copyWith(
              status: SaveStatus.conflict,
              errorMessage: _overlapMessage,
              conflictServerText: saved.body,
              conflictServerVersion: saved.result.version,
              conflictHunks: hunks,
            );
          case NonDailyMerged(text: final moved):
            _mergedText = moved;
            state = _showing(
              state.copyWith(
                contentMd: moved,
                status: SaveStatus.dirty,
                lastSavedVersion: saved.result.version,
                mindMap: mapSame ? landedMap : null,
                baseMindMap: landedMap,
              ),
            );
            _setBase(id, saved.result.version, saved.body, storedTitle);
            if (_debounce?.isActive != true) _scheduleSave();
        }
      } else if (merging ||
          (state.contentMd == local && state.title == rawTitle && mapSame)) {
        if (mergedNonDaily) _mergedText = saved.body;
        final next = state.copyWith(
          contentMd: merging ? saved.body : null,
          status: mapSame ? SaveStatus.clean : SaveStatus.dirty,
          lastSavedVersion: saved.result.version,
          clearError: true,
          mindMap: mapSame ? landedMap : null,
          baseMindMap: landedMap,
        );
        // A conflict refetch: what the server stored may show more than
        // this device sent.
        state = refetched == null ? next : _showing(next);
        _setBase(id, saved.result.version, saved.body, storedTitle);
        if (!mapSame && _debounce?.isActive != true) _scheduleSave();
      } else if (_loadSeq != seq &&
          state.status == SaveStatus.clean &&
          state.lastSavedVersion == version) {
        // Opened again (from the server copy) while this save was in
        // flight, and not edited since: the editor shows what it saved.
        state = state.copyWith(
          title: rawTitle,
          contentMd: local,
          lastSavedVersion: saved.result.version,
          clearError: true,
          mindMap: landedMap,
          baseMindMap: landedMap,
        );
        _setBase(id, saved.result.version, local, storedTitle);
      } else if (state.status != SaveStatus.saving) {
        // Edited while this save was in flight (also after opening the
        // note again): the newer text stays unsaved, on the version this
        // save stored when it was based on the same one, and saves next.
        final rebased = state.lastSavedVersion == version;
        state = state.copyWith(
          status: SaveStatus.dirty,
          lastSavedVersion: rebased ? saved.result.version : null,
          mindMap: rebased && mapSame ? landedMap : null,
          baseMindMap: rebased ? landedMap : null,
        );
        if (rebased) {
          _setBase(id, saved.result.version, local, storedTitle);
        }
        if (_debounce?.isActive != true) _scheduleSave();
      }
      _bumpRevision();
    } on MemexException catch (e) {
      // The person discarded this text while it was in flight: its failure
      // queues, holds and shows nothing.
      if (_discardedBy(vault, id, sendSeq)) return;
      // An older local CLI refused `--mind-map-json` (R55).
      final message = isMindMapUnsupported(e)
          ? kUpdateMemexForMindMaps
          : e.message;
      if (hosted != null && _couldNotReach(e)) {
        return _queueFailedSave(
          hosted,
          id,
          seq,
          local,
          rawTitle,
          title,
          version,
          sendSeq,
          e,
          baseText: baseText,
          baseTitle: baseTitle,
          mindMap: mindMap,
          baseMindMap: baseMindMap,
        );
      }
      final conflict = e.kind == MemexErrorKind.versionConflict;
      if (hosted != null &&
          conflict &&
          !(_activeNoteId == id && _virtualDate == null && _loadSeq == seq)) {
        // Left (or opened again) while this save was in flight: its text
        // is kept as a held conflict, never dropped (#102).
        return _queueFailedSave(
          hosted,
          id,
          seq,
          local,
          rawTitle,
          title,
          version,
          sendSeq,
          e,
          held: true,
          baseText: baseText,
          baseTitle: baseTitle,
          mindMap: mindMap,
          baseMindMap: baseMindMap,
        );
      }
      if (hosted == null && !_showsLoad(id, seq)) {
        return _holdLocal(
          vault,
          id,
          sendSeq,
          text: local,
          rawTitle: rawTitle,
          baseVersion: version,
          baseText: baseText,
          baseTitle: baseTitle,
          mindMap: mindMap,
          baseMindMap: baseMindMap,
          status: conflict ? SaveStatus.conflict : SaveStatus.error,
          message: merging && conflict ? couldNotSaveMessage : message,
        );
      }
      if (_activeNoteId != id) return;
      if (merging && conflict) {
        // The merged retry conflicted too: keep the local text and merge
        // again (from the same base) on the next debounce tick.
        _mergeBase = version;
        state = state.copyWith(
          status: SaveStatus.conflict,
          errorMessage: couldNotSaveMessage,
          clearConflict: true,
        );
        _scheduleSave();
        return;
      }
      state = state.copyWith(
        status: conflict ? SaveStatus.conflict : SaveStatus.error,
        errorMessage: message,
        conflictServerText: overlap?.server.contentMd,
        conflictServerVersion: overlap?.server.version,
        conflictHunks: overlap?.hunks,
        // A conflict where no merge was tried (or that met no overlap)
        // carries no data, not an earlier conflict's.
        clearConflict: overlap == null,
      );
    } catch (e) {
      if (_discardedBy(vault, id, sendSeq)) return;
      if (hosted != null && _couldNotReach(e)) {
        return _queueFailedSave(
          hosted,
          id,
          seq,
          local,
          rawTitle,
          title,
          version,
          sendSeq,
          e,
          baseText: baseText,
          baseTitle: baseTitle,
          mindMap: mindMap,
          baseMindMap: baseMindMap,
        );
      }
      if (hosted == null && !_showsLoad(id, seq)) {
        return _holdLocal(
          vault,
          id,
          sendSeq,
          text: local,
          rawTitle: rawTitle,
          baseVersion: version,
          baseText: baseText,
          baseTitle: baseTitle,
          mindMap: mindMap,
          baseMindMap: baseMindMap,
          status: SaveStatus.error,
          message: e.toString(),
        );
      }
      if (_activeNoteId != id) return;
      state = state.copyWith(
        status: SaveStatus.error,
        errorMessage: e.toString(),
      );
    } finally {
      _settled(vault, id, sendSeq);
    }
  }

  /// True while the editor shows real note [id] in editor load [seq].
  bool _showsLoad(String id, int seq) =>
      _activeNoteId == id && _virtualDate == null && _loadSeq == seq;

  /// A local save of note [id] in [vault] (send [sendSeq]) failed after the
  /// person left the note or opened it again: hold [text] (titled
  /// [rawTitle], with `mind_map` [mindMap], on [baseVersion], whose body is
  /// [baseText] and `mind_map` [baseMindMap]) with the
  /// failure's [status] and [message], so opening the note shows them
  /// ([loadNote]).
  /// A save superseded by a later write of the note (sent, or waiting in
  /// [_deferredSaves]) holds nothing: that write's text is newer and its
  /// outcome decides. When the note was opened again and not edited since,
  /// the editor shows the held text now.
  void _holdLocal(
    VaultRef? vault,
    String id,
    int sendSeq, {
    required String text,
    required String rawTitle,
    required int baseVersion,
    required String? baseText,
    required String? baseTitle,
    required Map<String, Object?>? mindMap,
    required Map<String, Object?>? baseMindMap,
    required SaveStatus status,
    required String message,
  }) {
    final key = (vault, id);
    if ((_latestSent[key] ?? 0) > sendSeq) return;
    if (_deferredSaves.containsKey(key)) return;
    final shown = EditorStateValue(
      title: rawTitle,
      contentMd: text,
      status: status,
      errorMessage: message,
      lastSavedVersion: baseVersion,
      mindMap: mindMap,
      baseMindMap: baseMindMap,
    );
    _heldLocal[key] = (
      shown: shown,
      sendSeq: sendSeq,
      baseText: baseText,
      baseTitle: baseTitle,
    );
    if (_activeNoteId == id &&
        _virtualDate == null &&
        _ref.read(currentVaultProvider) == vault &&
        state.status == SaveStatus.clean &&
        state.lastSavedVersion == baseVersion) {
      _mergeBase = null;
      state = shown;
      _setBase(id, baseVersion, baseText, baseTitle);
    }
  }

  /// A hosted save of note [id] (sent with [local] on [baseVersion], editor
  /// load [seq], titled [rawTitle], sending [sendTitle]) couldn't reach the
  /// server: queue the latest text with the base version and the first
  /// failure's time. The editor keeps its text and shows no error. When the
  /// person left the note and opened it again while the save was in flight
  /// (and nothing saved since), the editor shows the queued text instead,
  /// as [loadNote] does for a queued note. A save ([sendSeq]) superseded by
  /// a later write of the note queues nothing: the later write's text is
  /// newer (an entry it queued is kept). When the status already reads
  /// connected again the queued save retries now. With [held] (a
  /// `version_conflict` after the note was left) the entry is held with
  /// [error]'s conflict instead (see [QueuedSave.heldStatus]): it retries on
  /// the next edit of the note, not on its own. [baseText] and [baseTitle]
  /// are the note's body and title at [baseVersion] (see
  /// [QueuedSave.baseText] and [QueuedSave.baseTitle]); [mindMap] and
  /// [baseMindMap] the save's `mind_map` and the one at [baseVersion] (the
  /// open editor's `mindMap` is queued instead, as its text is).
  void _queueFailedSave(
    HostedVaultRef vault,
    String id,
    int seq,
    String local,
    String rawTitle,
    String? sendTitle,
    int baseVersion,
    int sendSeq,
    Object error, {
    bool held = false,
    required String? baseText,
    required String? baseTitle,
    required Map<String, Object?>? mindMap,
    required Map<String, Object?>? baseMindMap,
  }) {
    // A later write of this note was sent after this one: its text is
    // newer, and its outcome decides (saved, or queued itself). This older
    // text is never queued and never fills the editor. (Every entry of the
    // note queued after this save was sent was queued by such a later
    // write, so an entry is never already there below.)
    if (_supersededBy(vault, id, sendSeq)) return;
    final shown = _activeNoteId == id && _virtualDate == null;
    final open = shown && _loadSeq == seq;
    // Opened again (from the server copy) while this save was in flight,
    // with nothing saved since: the editor shows the queued text instead,
    // as opening a queued note does (AC6).
    final reopened = shown && !open && state.lastSavedVersion == baseVersion;
    _queue.put(
      vault: vault,
      noteId: id,
      title: open ? state.title : rawTitle,
      sendTitle: open
          ? (state.title.trim().isEmpty ? null : state.title.trim())
          : sendTitle,
      text: open ? state.contentMd : local,
      baseVersion: baseVersion,
      baseText: baseText,
      baseTitle: baseTitle,
      mindMap: open ? state.mindMap : mindMap,
      baseMindMap: baseMindMap,
      now: _ref.read(clockProvider).now(),
      serverName: _serverNameOf(error, vault),
    );
    if (held && error is MemexException) {
      _queue.hold(vault, id, SaveStatus.conflict, error.message);
    }
    _queuedBy[(vault, id)] = sendSeq;
    if (open) {
      // The retry merges from the base itself.
      _mergeBase = null;
      state = state.copyWith(status: SaveStatus.dirty, clearError: true);
    } else if (reopened) {
      _mergeBase = null;
      _showQueued(_queue.entryFor(vault, id)!);
    }
    if (_connected(vault)) _retryQueued(vault);
  }

  /// Sends queued save [queued] of [vault] once through [access] (its
  /// latest text on its base version). Success removes it from the queue,
  /// bumps the vault revision and, when the note is open, sets the editor's
  /// saved version. A `version_conflict` whose server body equals the text
  /// counts as saved (L17); a daily note merges (Req 60); any other note but
  /// the Vault Guide merges against the queued base text when its changes
  /// and the server's are on different lines (Req 34a), sending its title
  /// only when the server's is that title or the queued base title (a
  /// rename elsewhere conflicts); any other conflict
  /// or error holds the save and, when open, shows today's conflict or
  /// error state. Couldn't-reach keeps it queued for the next recovery.
  ///
  /// Spec #349 TD6: the retry sends the queued `mind_map` only when it is
  /// not deep-equal to the entry's base one, and the save path's
  /// last-writer-wins and already-saved rules hold as in [_send].
  Future<void> _retry(
    HostedVaultRef vault,
    VaultAccess access,
    QueuedSave queued,
  ) async {
    final id = queued.save.noteId;
    final base = queued.save.baseVersion;
    final key = (vault, id);
    if (base == null || !_retrying.add(key)) return;
    final sendSeq = _sent(vault, id);
    final sent = queued.save.text;
    final sentMap = queued.mindMap;
    final sendMap = viewStateEquals(sentMap, queued.baseMindMap)
        ? null
        : sentMap;
    bool isOpen() =>
        _activeNoteId == id &&
        _virtualDate == null &&
        _ref.read(currentVaultProvider) == vault;
    if (isOpen()) {
      state = state.copyWith(status: SaveStatus.saving, clearError: true);
    }
    // The refetched note and the conflicting places when the queued text
    // and the server's changed a line both: the open conflict state's data.
    ({Note server, List<ConflictHunk> hunks})? serverOverlap;
    try {
      var merged = false;
      var mergedNonDaily = false;
      var body = sent;
      int version;
      // The title the save left on the server (null when not known).
      String? storedTitle;
      // The conflict refetch, when the retry met one.
      Note? refetched;
      try {
        final result = await access.notes.updateNote(
          noteId: id,
          expectedVersion: base,
          title: queued.sendTitle,
          contentMd: sent,
          mindMap: sendMap,
        );
        version = result.version;
        storedTitle = queued.sendTitle ?? queued.baseTitle;
      } on MemexException catch (e) {
        if (e.kind != MemexErrorKind.versionConflict) rethrow;
        final server = refetched = await access.notes.getNote(id);
        // The person is discarding this text ([reloadFromServer]): nothing
        // merges or is sent again.
        if (_mergeBlocked(vault, id, sendSeq)) rethrow;
        storedTitle = queued.sendTitle ?? server?.title;
        if (server != null &&
            server.contentMd == sent &&
            (sendMap == null || viewStateEquals(server.mindMap, sendMap))) {
          // L17 self-heal: an earlier attempt committed this text.
          version = server.version;
          storedTitle = server.title;
        } else if (server?.role == 'daily') {
          final saved = await _mergeAndSave(
            access,
            noteId: id,
            baseVersion: base,
            local: sent,
            title: queued.sendTitle,
            server: server,
          );
          version = saved.result.version;
          body = saved.body;
          merged = true;
        } else {
          final merge = server == null
              ? null
              : _nonDailyMerge(
                  server,
                  queued.baseText,
                  sent,
                  queued.sendTitle,
                  queued.baseTitle,
                );
          if (server != null && merge is NonDailyOverlap) {
            serverOverlap = (server: server, hunks: merge.hunks);
          }
          // A line changed on both sides (or the Vault Guide): the
          // conflict is held.
          if (server == null || merge is! NonDailyMerged) rethrow;
          final saved = await _saveMerged(
            access,
            server,
            queued.sendTitle,
            merge.text,
            mindMap: sendMap,
          );
          version = saved.result.version;
          body = saved.body;
          merged = true;
          mergedNonDaily = true;
        }
      }
      // The `mind_map` the retry left on the server: the sent one, else the
      // refetched server's; null when unchanged since the entry's base.
      final storedMap = sendMap != null
          ? (sendMap,)
          : refetched == null
          ? null
          : (refetched.mindMap,);
      if (_discardedBy(vault, id, sendSeq)) {
        // The person discarded this text while it was in flight: the
        // queue's entry of the note, if any, is a later one.
        _showLanded(
          vault,
          id,
          body: body,
          version: version,
          title: storedTitle,
          mindMap: storedMap,
        );
        _bumpRevision();
        return;
      }
      final latest = _queue.entryFor(vault, id);
      // A newer view state than the one sent: the open editor's, else the
      // queue's. An entry with no view state (one an older build queued)
      // sent none, so only a change from the base the editor or the queue
      // holds ([_showQueued] fills it with the stored map) is newer.
      final mapUnknown = sentMap == null && queued.baseMindMap == null;
      final mapTyped = isOpen()
          ? !viewStateEquals(
              state.mindMap,
              mapUnknown ? state.baseMindMap : sentMap,
            )
          : latest != null &&
                !viewStateEquals(
                  latest.mindMap,
                  mapUnknown ? latest.baseMindMap : sentMap,
                );
      // With no newer view state, the queue and the editor take the stored
      // map (the server's after a conflict refetch), as [_send] does.
      final adoptedMap = mapTyped ? null : storedMap;
      var typed = latest != null && (latest.save.text != sent || mapTyped);
      // After a non-daily merge the newest text (the open editor's, which
      // may be newer than the queue's) moves onto the merged body; null
      // when it changed a line the merge touched ([overlap] then holds the
      // conflicting places).
      String? moved;
      List<ConflictHunk>? overlap;
      if (mergedNonDaily) {
        final now = isOpen() ? state.contentMd : latest?.save.text;
        // A view-state-only change moves the unchanged text onto the merged
        // body too.
        if (now != null && (now != sent || mapTyped)) {
          typed = true;
          switch (_carry(sent, now, body)) {
            case NonDailyMerged(:final text):
              moved = text;
            case NonDailyOverlap(:final hunks):
              overlap = hunks;
          }
        }
      }
      if (!typed) {
        _queue.remove(vault, id);
      } else if (!merged) {
        // Typed during the retry: the newer text stays queued on the
        // version just saved.
        _queue
          ..updateText(vault, id, latest!.save.text, mindMap: adoptedMap)
          ..rebase(
            vault,
            id,
            version,
            baseText: sent,
            baseTitle: storedTitle,
            baseMindMap: storedMap,
          );
      } else if (moved != null) {
        _queue
          ..updateText(vault, id, moved, mindMap: adoptedMap)
          ..rebase(
            vault,
            id,
            version,
            baseText: body,
            baseTitle: storedTitle,
            baseMindMap: storedMap,
          );
      } else if (overlap != null) {
        // The conflict is held, on the old base.
        _queue.hold(vault, id, SaveStatus.conflict, _overlapMessage);
      }
      // (After a daily merge the newer text stays on the old base, so its
      // save merges again.)
      if (isOpen()) {
        // A conflict refetch: what the server stored may show more than
        // this device sent.
        EditorStateValue applied(EditorStateValue next) =>
            refetched == null ? next : _showing(next);
        if (moved != null) {
          _mergedText = moved;
          state = applied(
            state.copyWith(
              contentMd: moved,
              status: SaveStatus.dirty,
              lastSavedVersion: version,
              mindMap: adoptedMap,
              baseMindMap: storedMap,
            ),
          );
          _setBase(id, version, body, storedTitle);
          if (_debounce?.isActive != true) _scheduleSave();
        } else if (overlap != null) {
          state = state.copyWith(
            status: SaveStatus.conflict,
            errorMessage: _overlapMessage,
            conflictServerText: body,
            conflictServerVersion: version,
            conflictHunks: overlap,
          );
        } else if (!typed) {
          if (mergedNonDaily) _mergedText = body;
          state = applied(
            state.copyWith(
              contentMd: merged ? body : null,
              status: SaveStatus.clean,
              lastSavedVersion: version,
              clearError: true,
              mindMap: storedMap,
              baseMindMap: storedMap,
            ),
          );
          _setBase(id, version, body, storedTitle);
        } else {
          state = state.copyWith(
            status: SaveStatus.dirty,
            lastSavedVersion: merged ? null : version,
            mindMap: merged ? null : adoptedMap,
            baseMindMap: merged ? null : storedMap,
          );
          if (!merged) _setBase(id, version, sent, storedTitle);
          if (_debounce?.isActive != true) _scheduleSave();
        }
      }
      _bumpRevision();
    } on Object catch (e) {
      // The person discarded this text while it was in flight: its failure
      // holds and shows nothing.
      if (_discardedBy(vault, id, sendSeq)) return;
      if (_couldNotReach(e)) {
        // Still queued (a held save waits for the server again, with its
        // label); the next recovery retries.
        _queue.release(vault, id);
        if (isOpen()) {
          state = state.copyWith(status: SaveStatus.dirty, clearError: true);
        }
        return;
      }
      final conflict =
          e is MemexException && e.kind == MemexErrorKind.versionConflict;
      final status = conflict ? SaveStatus.conflict : SaveStatus.error;
      final message = e is MemexException ? e.message : e.toString();
      _queue.hold(vault, id, status, message);
      if (isOpen()) {
        state = state.copyWith(
          status: status,
          errorMessage: message,
          conflictServerText: serverOverlap?.server.contentMd,
          conflictServerVersion: serverOverlap?.server.version,
          conflictHunks: serverOverlap?.hunks,
          clearConflict: serverOverlap == null,
        );
      }
    } finally {
      _retrying.remove(key);
      _notifyWriteSettled(); // A5 (#254): the journal's left-note sweep.
    }
  }

  /// A6 (#255, D11): every queued save of [vault] retries once through
  /// [access], whether or not [vault] is the open vault: the Mobile app's
  /// retry driver sends another vault's queue through that vault's own
  /// `HostedVaultAccess`. Held saves wait for an edit, and a save whose text
  /// references `objects/<h2>/<sha>/` of a photo still queued waits for its
  /// upload (Req 52). A queued virtual Today create goes only while [vault]
  /// is open, through its draft keyed by `(vault, date)` (D20). Completes
  /// once every send it started has settled.
  Future<void> retryQueuedFor(HostedVaultRef vault, VaultAccess access) async {
    if (!access.canWrite) return;
    final open = _ref.read(currentVaultProvider) == vault;
    final sends = <Future<void>>[];
    for (final q in _queue.entriesOf(vault)) {
      if (q.heldStatus != null) continue;
      if (_waitsForPhoto(vault, q.save.text)) continue;
      final id = q.save.noteId;
      final date = VirtualTodayTab.dateOf(id);
      if (date != null) {
        // A virtual Today's create belongs to the open vault's editor, and
        // only ever goes to the vault its draft was typed in (D20): another
        // vault's entry stays queued and is created once it is open again.
        if (open && _drafts.containsKey((vault, date))) {
          sends.add(_createDaily(date, vault));
        }
        continue;
      }
      final send = _retryNow(vault, access, q);
      if (send != null) sends.add(send);
    }
    await Future.wait(sends);
  }

  /// True when [text] references `objects/<h2>/<sha>/` of a photo of
  /// [vault] still queued: its save waits for that upload (Req 52).
  bool _waitsForPhoto(HostedVaultRef vault, String text) {
    for (final ph in _queue.photos) {
      if (ph.vault != vault) continue;
      final sha = ph.sha256;
      if (text.contains('objects/${sha.substring(0, 2)}/$sha/')) return true;
    }
    return false;
  }

  /// Every queued save of [vault] (the open vault) retries once: the server
  /// answers again (D17). Held saves wait for an edit.
  void _retryQueued(HostedVaultRef vault) {
    if (_ref.read(currentVaultProvider) != vault) return;
    final access = _ref.read(vaultAccessProvider);
    if (access == null || !access.canWrite) return;
    unawaited(retryQueuedFor(vault, access));
  }

  /// Retries queued save [q] of [vault] now, or, while an older write of
  /// its note is still in flight, once that write's outcome is applied
  /// ([_settled]); while the person discards its note's text, once that
  /// reload ends without discarding ([_endDiscard]). Returns the retry, or
  /// null when it waits.
  Future<void>? _retryNow(
    HostedVaultRef vault,
    VaultAccess access,
    QueuedSave q,
  ) {
    final id = q.save.noteId;
    if (_waitsForOlderWrite(vault, id) ||
        _discarding.containsKey((vault, id))) {
      _deferred.add((vault, id));
      return null;
    }
    // The retry sends the open note's latest text: no second save.
    if (id == _activeNoteId &&
        _virtualDate == null &&
        _ref.read(currentVaultProvider) == vault) {
      _cancelDebounce();
    }
    return _retry(vault, access, q);
  }

  /// True while a write of note [id] in [vault] sent before the write that
  /// queued its entry is still in flight: that write's success may move the
  /// entry onto the version it saved ([_afterSave]), so the entry's retry
  /// waits for it instead of conflicting with it.
  bool _waitsForOlderWrite(HostedVaultRef vault, String id) {
    final by = _queuedBy[(vault, id)] ?? 0;
    return _inFlight[(vault, id)]?.any((s) => s < by) ?? false;
  }

  /// Write [sendSeq] of note [id] in [vault] is done (its outcome applied):
  /// a save of the note held back for it goes now ([_sendDeferred]), and,
  /// on a hosted vault, a retry of the note's entry that waited for it runs
  /// now when the server's status reads connected (the next recovery
  /// retries otherwise).
  void _settled(VaultRef? vault, String id, int sendSeq) {
    _applySettled(vault, id, sendSeq);
    // After a held-back save went, so its vault still counts as written.
    _wakeSettleWaiters();
    _notifyWriteSettled(); // A5 (#254): the journal's left-note sweep.
  }

  void _applySettled(VaultRef? vault, String id, int sendSeq) {
    final key = (vault, id);
    final pending = _inFlight[key];
    if (pending != null && pending.remove(sendSeq) && pending.isEmpty) {
      _inFlight.remove(key);
    }
    _sentInLoad.remove(sendSeq);
    _runHeldBack(vault, id);
  }

  /// The save of note [id] in [vault] held back behind its own save in
  /// flight goes now when that save landed ([_sendDeferred]), and, on a
  /// hosted vault, a deferred retry of the note's entry runs now when no
  /// older write of the note is in flight and the server's status reads
  /// connected. Both wait while the person discards the note's text
  /// ([reloadFromServer]).
  void _runHeldBack(VaultRef? vault, String id) {
    if (!mounted) return;
    final key = (vault, id);
    if (_discarding.containsKey(key)) return;
    final held = _deferredSaves[key];
    if (held != null && !_waitsForOwnSave(vault, id, held.loadSeq)) {
      _sendDeferred(vault, id);
    }
    if (vault is! HostedVaultRef) return;
    if (_waitsForOlderWrite(vault, id)) return;
    if (!_deferred.remove(key)) return;
    final q = _queue.entryFor(vault, id);
    if (q == null || !_connected(vault)) return;
    if (_waitsForPhoto(vault, q.save.text)) return; // A6 (#255): Req 52.
    if (_ref.read(currentVaultProvider) != vault) return;
    final access = _ref.read(vaultAccessProvider);
    if (access == null || !access.canWrite) return;
    _retryNow(vault, access, q);
  }

  /// True while a plain save of note [id] in [vault] typed in editor load
  /// [load] is in flight.
  bool _waitsForOwnSave(VaultRef? vault, String id, int load) =>
      _inFlight[(vault, id)]?.any((s) => _sentInLoad[s] == load) ?? false;

  /// The earlier save note [id]'s held-back plain save in [vault] waited for
  /// is done: it goes now. While the editor still shows the note in the
  /// same load, the editor's latest text goes on the editor's base (the
  /// version the earlier save stored), unless the editor is clean; a queued
  /// entry of the hosted note takes the text instead (its retry sends it);
  /// otherwise the held-back text goes on its base.
  void _sendDeferred(VaultRef? vault, String id) {
    final d = _deferredSaves.remove((vault, id))!;
    final open =
        _activeNoteId == id &&
        _virtualDate == null &&
        _loadSeq == d.loadSeq &&
        _ref.read(currentVaultProvider) == vault;
    if (open) {
      if (state.status == SaveStatus.clean) return;
      _cancelDebounce();
      unawaited(_save());
      return;
    }
    if (vault is HostedVaultRef && _queue.entryFor(vault, id) != null) {
      _queue.updateText(
        vault,
        id,
        d.text,
        title: d.rawTitle,
        sendTitle: d.title,
        mindMap: (d.mindMap,),
      );
      return;
    }
    unawaited(
      _send(
        d.access,
        vault,
        id,
        seq: d.loadSeq,
        local: d.text,
        rawTitle: d.rawTitle,
        title: d.title,
        version: d.baseVersion,
        baseText: d.baseText,
        baseTitle: d.baseTitle,
        mindMap: d.mindMap,
        baseMindMap: d.baseMindMap,
        merging: false,
      ),
    );
  }

  /// Follows [vault]'s server connection status: on its return to
  /// connected every queued save retries. Opening [vault] while its status
  /// already reads connected retries its queued saves once too.
  void _watchServer(VaultRef? vault) {
    _sendParkedDrafts(vault); // D20.
    _serverSub?.close();
    _serverSub = null;
    if (vault is! HostedVaultRef) return;
    _serverSub = _ref.listen<HostedConnectionStatus?>(
      hostedConnectionStatusProvider(vault.serverId),
      (prev, next) {
        if (next == HostedConnectionStatus.connected &&
            prev != HostedConnectionStatus.connected) {
          _retryQueued(vault);
        }
      },
    );
    // Back in a vault whose server already answers (it may have answered
    // while another vault was open): its queued saves retry once (AC2).
    if (_queue.entriesOf(vault).isEmpty) return;
    scheduleMicrotask(() {
      if (!mounted || _ref.read(currentVaultProvider) != vault) return;
      if (_connected(vault)) _retryQueued(vault);
    });
  }

  /// Fills the editor from queued save [queued] of the open note: its text,
  /// title, `mind_map` and base version, never the server copy (D16), and
  /// its held status and message when held. An entry with no `mind_map` and
  /// no base one (also one an older build queued) shows [stored], the note's
  /// stored `mind_map`, as both, and takes it as both
  /// ([PendingSaveQueue.adoptStoredMindMap]): its retry then sends none
  /// until the view state changes.
  void _showQueued(QueuedSave queued, {Map<String, Object?>? stored}) {
    final unknown = queued.mindMap == null && queued.baseMindMap == null;
    if (unknown) {
      _queue.adoptStoredMindMap(queued.vault, queued.save.noteId, stored);
    }
    state = EditorStateValue(
      title: queued.save.title,
      contentMd: queued.save.text,
      status: queued.heldStatus ?? SaveStatus.dirty,
      errorMessage: queued.heldMessage,
      lastSavedVersion: queued.save.baseVersion,
      mindMap: unknown ? stored : queued.mindMap,
      baseMindMap: unknown ? stored : queued.baseMindMap,
    );
    _setBase(
      queued.save.noteId,
      queued.save.baseVersion,
      queued.baseText,
      queued.baseTitle,
    );
  }

  PendingSaveQueue get _queue => _ref.read(pendingSaveQueueProvider.notifier);

  /// The open vault when it is hosted; null for a local vault.
  HostedVaultRef? _hostedVault() {
    final vault = _ref.read(currentVaultProvider);
    return vault is HostedVaultRef ? vault : null;
  }

  bool _connected(HostedVaultRef vault) =>
      _ref.read(hostedConnectionStatusProvider(vault.serverId)) ==
      HostedConnectionStatus.connected;

  /// Numbers a write of note [id] in [vault] about to be sent (see
  /// [_latestSent]) and returns its number.
  int _sent(VaultRef? vault, String id) =>
      _latestSent[(vault, id)] = ++_sendSeq;

  /// Write [sendSeq] of note [id] in [vault] is in flight until
  /// [_settled].
  void _sending(VaultRef? vault, String id, int sendSeq) =>
      _inFlight.putIfAbsent((vault, id), () => {}).add(sendSeq);

  /// True when a write of note [id] in [vault] was sent after write
  /// [sendSeq].
  bool _supersededBy(HostedVaultRef vault, String id, int sendSeq) =>
      (_latestSent[(vault, id)] ?? 0) > sendSeq;

  /// Hosted save [sendSeq] of note [id] in [vault], sent with [sent] (and
  /// `mind_map` [sentMindMap]'s `.$1` when given) on [baseVersion], saved at
  /// [savedVersion] ([merged]: through the daily merge). A queued entry of
  /// the note holding [sent] (and that `mind_map`) is saved and
  /// removed. Any other entry stays: one a later write queued holds newer
  /// text and moves onto [savedVersion] when it was based on [baseVersion]
  /// and this save did not merge; an older one keeps its base, so its retry
  /// meets this save's text as a conflict (a daily note merges). A rebased
  /// entry takes [savedTitle] (the title the save stored, null when not
  /// known) as its base title, and [savedMindMap]'s `.$1` (when given) as
  /// its base `mind_map`. Returns true when an entry stays queued.
  bool _afterSave(
    HostedVaultRef vault,
    String id,
    int sendSeq, {
    required String sent,
    (Map<String, Object?>?,)? sentMindMap,
    required int baseVersion,
    required int savedVersion,
    required bool merged,
    String? savedTitle,
    (Map<String, Object?>?,)? savedMindMap,
  }) {
    final entry = _queue.entryFor(vault, id);
    if (entry == null) return false;
    if (entry.save.text == sent &&
        (sentMindMap == null ||
            viewStateEquals(entry.mindMap, sentMindMap.$1))) {
      _queue.remove(vault, id);
      return false;
    }
    final later = (_queuedBy[(vault, id)] ?? 0) > sendSeq;
    if (later && !merged && entry.save.baseVersion == baseVersion) {
      // The save stored [savedTitle]; when not known (a save that sent no
      // title) it kept the title of [baseVersion], the entry's base title.
      _queue.rebase(
        vault,
        id,
        savedVersion,
        baseText: sent,
        baseTitle: savedTitle ?? entry.baseTitle,
        baseMindMap: savedMindMap,
      );
    }
    return true;
  }

  /// The open vault's queued save of [noteId], or null.
  QueuedSave? _queuedOf(String noteId) {
    final hosted = _hostedVault();
    return hosted == null ? null : _queue.entryFor(hosted, noteId);
  }

  /// Copies the open note's text (and title and `mind_map`) into its
  /// queued save, if any.
  void _updateQueued() {
    final id = _activeNoteId;
    final hosted = _hostedVault();
    if (id == null || hosted == null) return;
    final real = _virtualDate == null;
    final title = state.title.trim();
    _queue.updateText(
      hosted,
      id,
      state.contentMd,
      title: real ? state.title : null,
      sendTitle: real && title.isNotEmpty ? title : null,
      mindMap: real ? (state.mindMap,) : null,
    );
  }

  /// The server name for a save that failed with [error].
  String _serverNameOf(Object error, HostedVaultRef vault) =>
      error is VaultUnreachableException
      ? error.serverName
      : _ref.read(hostedServerNameProvider(vault.serverId));

  /// Spec #7 Req 34a: non-daily note [server]'s conflicted [local] text,
  /// merged with [mergeNonDaily] against [baseText] (the body [local] was
  /// based on): [NonDailyMerged] holds the body that saves it,
  /// [NonDailyOverlap] the places where a line changed on both sides. Null
  /// when no merge is tried: the base text is not known, [server] is the
  /// Vault Guide (never merged), or the save's [title] (null: not sent)
  /// differs from the server's while the server's differs from [baseTitle]
  /// (the title at the base version, null when not known).
  NonDailyMergeResult? _nonDailyMerge(
    Note server,
    String? baseText,
    String local,
    String? title,
    String? baseTitle,
  ) {
    if (baseText == null || server.role == 'guide') return null;
    // The merged save sends [title]: when the server's title is neither it
    // nor the base's, it was renamed elsewhere (or the base title is not
    // known), and sending [title] would undo that rename.
    if (title != null && server.title != title && server.title != baseTitle) {
      return null;
    }
    return mergeNonDaily(
      base: baseText,
      local: local,
      server: server.contentMd,
    );
  }

  /// Text [typed], edited from [sent] while [sent]'s non-daily merged save
  /// stored [merged], moved onto [merged] ([mergeNonDaily] with [sent] as
  /// the base): [NonDailyOverlap] when the typing changed a line the
  /// server's changes touch.
  NonDailyMergeResult _carry(String sent, String typed, String merged) =>
      mergeNonDaily(base: sent, local: typed, server: merged);

  /// The text of [_carry], or null on an overlap.
  String? _carryTyped(String sent, String typed, String merged) =>
      switch (_carry(sent, typed, merged)) {
        NonDailyMerged(:final text) => text,
        NonDailyOverlap() => null,
      };

  /// Saves merged [body] (sending [title], and [mindMap] when not null) to
  /// [server]'s note on the refetched version.
  Future<({NoteUpdateResult result, String body})> _saveMerged(
    VaultAccess access,
    Note server,
    String? title,
    String body, {
    required Map<String, Object?>? mindMap,
  }) async {
    final result = await access.notes.updateNote(
      noteId: server.id,
      expectedVersion: server.version,
      title: title,
      contentMd: body,
      mindMap: mindMap,
    );
    return (result: result, body: body);
  }

  /// Req 60: refetches daily note [noteId] ([server] when the caller just
  /// did) and its blocks through [access], and saves [local]'s person text,
  /// then every agent / quick-entry block created after [baseVersion] (the
  /// version [local] was based on) whose text it lacks, then the server's
  /// footer ([mergeConflict]), with the refetched version.
  Future<({NoteUpdateResult result, String body})> _mergeAndSave(
    VaultAccess access, {
    required String noteId,
    required int baseVersion,
    required String local,
    required String? title,
    Note? server,
  }) async {
    final stored = server ?? await access.notes.getNote(noteId);
    if (stored == null) {
      throw MemexException('update failed: note $noteId not found');
    }
    final blocks = await access.daily.blocksForNote(noteId);
    final body = mergeConflict(
      localPerson: splitDailyBody(local).person,
      baseVersion: baseVersion,
      serverBody: stored.contentMd,
      serverBlocks: [
        for (final b in blocks)
          ServerBlock(
            source: b.source,
            createdVersion: b.createdVersion,
            ord: b.ord,
            text: b.text,
          ),
      ],
    );
    final result = await access.notes.updateNote(
      noteId: noteId,
      expectedVersion: stored.version,
      title: title,
      contentMd: body,
    );
    return (result: result, body: body);
  }

  /// The first edit of the virtual Today note for [date]: create the daily
  /// note with the draft's text through `VaultAccess.notes`, read it back,
  /// then [_resolve] the tab onto it. On any failure other than
  /// `daily_note_exists` (including a read-back that fails or finds no
  /// note) the text stays in the editor with the message, the status is
  /// [SaveStatus.error], and the next edit tries again.
  ///
  /// A retry after a failed read-back that answers `daily_note_exists` with
  /// the id the earlier add created resolves as that add (the note holds its
  /// text, which the editor text replaces), so the text is not appended
  /// twice.
  ///
  /// On a hosted vault a create (or read-back) that can't reach the server
  /// queues the draft under the tab's id instead (#102): it retries when
  /// the server answers. A retry that answers `daily_note_exists` for a
  /// note ending with the text of an earlier add that timed out after it
  /// was sent resolves as that add too.
  ///
  /// D20: the draft is [vault]'s (the open vault when null is not given);
  /// it is only ever sent to, and resolved in, that vault. A draft whose
  /// vault is no longer open, or whose create succeeds after that vault was
  /// left, is parked for it ([_parkDraft]): nothing more is read or written
  /// through the left vault's access (closed with it), and it resolves only
  /// once that vault is open again. A failure after the switch is kept as
  /// above for that vault, never shown in the vault open now.
  Future<void> _createDaily(String date, [VaultRef? vault]) {
    final owner = vault ?? _ref.read(currentVaultProvider);
    return _counted(() => _sendDaily(date, owner), owner);
  }

  /// D20: [vault] is no longer the open vault.
  bool _left(VaultRef? vault) => _ref.read(currentVaultProvider) != vault;

  /// [_createDaily]'s write.
  Future<void> _sendDaily(String date, VaultRef? vault) async {
    final key = (vault, date);
    final draft = _drafts[key];
    if (draft == null) return;
    // One add at a time.
    if (draft.sent != null) return;
    if (_ref.read(currentVaultProvider) != vault) {
      _parkDraft(vault, date, draft);
      return;
    }
    final access = _ref.read(vaultAccessProvider);
    if (access == null || !access.canWrite) return;
    final hosted = vault is HostedVaultRef ? vault : null;
    final queueId = VirtualTodayTab(date).id;
    final queued = hosted == null ? null : _queue.entryFor(hosted, queueId);
    if (hosted != null && queued != null) {
      _queue.updateText(hosted, queueId, draft.text);
      if (!_connected(hosted)) {
        // The edit can't be sent now: a held create waits for the server
        // again, with its label.
        _queue.release(hosted, queueId);
        draft.error = null;
        if (_showsVirtual(vault, date)) {
          state = state.copyWith(status: SaveStatus.dirty, clearError: true);
        }
        return;
      }
      if (_waitsForPhoto(hosted, draft.text)) {
        // A6 (#255): Req 52. The draft references a photo not uploaded
        // yet: it waits in the queue for the retry driver's pass.
        draft.error = null;
        if (_showsVirtual(vault, date)) {
          state = state.copyWith(status: SaveStatus.dirty, clearError: true);
        }
        return;
      }
    }
    var sent = draft.sent = draft.text;
    if (_showsVirtual(vault, date)) {
      state = state.copyWith(status: SaveStatus.saving);
    }
    DailyCreateResult result;
    try {
      result = await createDailyNote(access.notes, date: date, contentMd: sent);
    } catch (e) {
      if (hosted != null && _couldNotReach(e)) {
        if (e is VaultUnreachableException && e.mayHaveCommitted) {
          draft.maybeCreated.add(sent);
        }
        _queueDraft(hosted, date, draft, e, retried: queued != null);
        return;
      }
      _failDraft(vault, date, draft, e);
      return;
    }
    final createdText = draft.createdText;
    if (result.existed &&
        result.noteId == draft.createdId &&
        createdText != null) {
      // Our own earlier add made this note: it holds that add's text.
      result = DailyCreateResult(noteId: result.noteId, existed: false);
      sent = createdText;
    }
    if (_left(vault)) {
      _parkCreated(vault, date, draft, result, sent);
      return;
    }
    // Read the note back while the draft still holds the add: text typed
    // meanwhile stays in the draft and goes with [_resolve]. The open
    // vault's access now: a reopen of the same vault (a new server URL)
    // replaces the one the create went through.
    Note? stored;
    Object? readError;
    try {
      stored = await (_ref.read(vaultAccessProvider) ?? access).notes.getNote(
        result.noteId,
      );
    } catch (e) {
      readError = e;
    }
    if (stored == null) {
      if (!result.existed) {
        draft
          ..createdId = result.noteId
          ..createdText = sent;
      }
      final error = readError;
      if (hosted != null && error != null && _couldNotReach(error)) {
        _queueDraft(hosted, date, draft, error, retried: queued != null);
        return;
      }
      _failDraft(
        vault,
        date,
        draft,
        error ?? 'read failed: note ${result.noteId} not found',
      );
      return;
    }
    if (result.existed && draft.maybeCreated.isNotEmpty) {
      final person = splitDailyBody(stored.contentMd).person.trimRight();
      final candidates = [...draft.maybeCreated]
        ..sort((a, b) => b.length.compareTo(a.length));
      for (final text in candidates) {
        final t = text.trimRight();
        if (t.isNotEmpty && person.endsWith(t)) {
          // An earlier add that timed out made this note: it holds that
          // add's text, which the editor text replaces.
          result = DailyCreateResult(noteId: result.noteId, existed: false);
          sent = text;
          break;
        }
      }
    }
    if (_left(vault)) {
      _parkCreated(vault, date, draft, result, sent);
      return;
    }
    _drafts.remove(key);
    if (hosted != null) _queue.remove(hosted, queueId);
    _resolve(vault, date, result, stored, sent: sent, latest: draft.text);
  }

  /// D20: [vault]'s create for [date] answered [result] (sending [sent])
  /// after [vault] was left. The draft keeps the note it created, so its
  /// retry once [vault] is open again resolves as this create (its
  /// `daily_note_exists` names that note) and saves what was typed since,
  /// and is parked ([_parkDraft]).
  void _parkCreated(
    VaultRef? vault,
    String date,
    _VirtualDraft draft,
    DailyCreateResult result,
    String sent,
  ) {
    if (!result.existed) {
      draft
        ..createdId = result.noteId
        ..createdText = sent;
    }
    draft.sent = null;
    _parkDraft(vault, date, draft);
  }

  /// D20: [vault]'s virtual Today [draft] for [date] can't be sent or
  /// resolved while another vault is open. On a hosted vault it is queued
  /// for [vault], so it is sent with [vault]'s queued saves once [vault] is
  /// open and its server answers; on a local vault it waits in the draft
  /// and is sent once [vault] is open again ([_sendParkedDrafts]).
  void _parkDraft(VaultRef? vault, String date, _VirtualDraft draft) {
    if (vault is! HostedVaultRef) return;
    _queue.put(
      vault: vault,
      noteId: VirtualTodayTab(date).id,
      title: date,
      text: draft.text,
      baseVersion: null,
      baseText: _createdCandidate(draft),
      now: _ref.read(clockProvider).now(),
      serverName: _ref.read(hostedServerNameProvider(vault.serverId)),
    );
  }

  /// D20: [vault], a local vault, is open again: its virtual Today drafts
  /// parked while another vault was open (nothing in flight, no failure
  /// recorded) are sent now. A hosted vault's go with its queued saves.
  void _sendParkedDrafts(VaultRef? vault) {
    if (vault == null || vault is HostedVaultRef) return;
    final dates = [
      for (final e in _drafts.entries)
        if (e.key.$1 == vault && e.value.sent == null && e.value.error == null)
          e.key.$2,
    ];
    if (dates.isEmpty) return;
    scheduleMicrotask(() {
      if (!mounted || _left(vault)) return;
      for (final date in dates) {
        unawaited(_createDaily(date, vault));
      }
    });
  }

  /// The hosted virtual Today create for [date] couldn't reach the server
  /// ([error]): queue the draft's text under the tab's id with the first
  /// failure's time; the editor keeps the text and shows no error. A first
  /// failure ([retried] false) retries now when the status already reads
  /// connected again.
  void _queueDraft(
    HostedVaultRef vault,
    String date,
    _VirtualDraft draft,
    Object error, {
    required bool retried,
  }) {
    draft.sent = null;
    _queue.put(
      vault: vault,
      noteId: VirtualTodayTab(date).id,
      title: date,
      text: draft.text,
      baseVersion: null,
      baseText: _createdCandidate(draft),
      now: _ref.read(clockProvider).now(),
      serverName: _serverNameOf(error, vault),
    );
    if (_showsVirtual(vault, date)) {
      state = state.copyWith(status: SaveStatus.dirty, clearError: true);
    }
    if (!retried && _connected(vault)) _retryQueued(vault);
  }

  /// Records [error] on the virtual Today [draft] for [date]: nothing is in
  /// flight, and the open editor shows the message with [SaveStatus.error].
  void _failDraft(
    VaultRef? vault,
    String date,
    _VirtualDraft draft,
    Object error,
  ) {
    draft
      ..sent = null
      ..error = error is MemexException ? error.message : error.toString();
    // A queued create that reached the server and failed stops retrying on
    // its own; the next edit tries again.
    final hosted = vault is HostedVaultRef ? vault : null;
    if (hosted != null) {
      _queue.hold(
        hosted,
        VirtualTodayTab(date).id,
        SaveStatus.error,
        draft.error!,
      );
    }
    if (_showsVirtual(vault, date)) {
      state = state.copyWith(
        status: SaveStatus.error,
        errorMessage: draft.error,
      );
    }
  }

  /// Moves the virtual Today note for [date] onto the daily note [result]
  /// names ([stored], as read back), with the [latest] text typed (of which
  /// [sent] went with the `add`):
  /// - created: the note holds [sent]; the editor keeps [latest];
  /// - adopted (Q2): the CLI appended [sent] to the note's old text, which
  ///   [latest] replaces;
  /// - `daily_note_exists`: [latest] is appended to the end of the note's
  ///   person section (C3.1).
  ///
  /// Anything the note does not hold yet is saved through `update`.
  void _resolve(
    VaultRef? vault,
    String date,
    DailyCreateResult result,
    Note stored, {
    required String sent,
    required String latest,
  }) {
    final id = result.noteId;
    final (content, save) = _resolvedBody(
      result,
      stored,
      sent: sent,
      latest: latest,
    );
    if (_showsVirtual(vault, date)) {
      _virtualDate = null;
      _virtualVault = null;
      _activeNoteId = id;
      _resolvedNoteId = id;
      state = EditorStateValue(
        title: stored.title,
        contentMd: content,
        status: save ? SaveStatus.dirty : SaveStatus.clean,
        lastSavedVersion: stored.version,
      );
      _setBase(id, stored.version, stored.contentMd, stored.title);
      if (save) unawaited(_save());
    } else if (save) {
      unawaited(
        _saveElsewhere(
          id,
          stored.version,
          content,
          title: stored.title,
          appended: latest,
        ),
      );
    }
    _ref.read(virtualTodayResolvedProvider)(date: date, noteId: id);
    _bumpRevision();
  }

  /// The body daily note [stored] ([result] of a virtual Today create that
  /// sent [sent]) takes with the [latest] text typed, and whether it must
  /// be saved (see [_resolve]).
  (String, bool) _resolvedBody(
    DailyCreateResult result,
    Note stored, {
    required String sent,
    required String latest,
  }) {
    final body = splitDailyBody(stored.contentMd);
    final created =
        !result.existed && body.person.trimRight() == sent.trimRight();
    final base = result.existed
        ? body.person
        : _withoutTrailing(body.person, sent);
    final content = created
        ? latest
        : assembleDailyBody(appendToPerson(base, latest), body.chips);
    return (content, result.existed || latest != sent);
  }

  /// Saves [content] to note [id] through `VaultAccess.notes` after the
  /// person left it (no editor state to report to). On a hosted vault a
  /// `version_conflict` merges [content] into the daily note
  /// ([_mergeAndSave], Req 60) instead of dropping it. A failure leaves the
  /// stored note as it is; on a hosted vault one that can't reach the
  /// server queues [content] for note [id] (titled [title]) on [version]
  /// instead, like the editor's own save (#102). When an older edit of
  /// note [id] is already queued, that edit keeps its text, title and base
  /// version: [appended] (the virtual Today text [content] carries) is
  /// appended to its person section (C3.1) unless it already holds it
  /// (lead ruling, #102).
  Future<void> _saveElsewhere(
    String id,
    int version,
    String content, {
    required String title,
    required String appended,
  }) => _counted(
    () =>
        _sendElsewhere(id, version, content, title: title, appended: appended),
  );

  /// [_saveElsewhere]'s write.
  Future<void> _sendElsewhere(
    String id,
    int version,
    String content, {
    required String title,
    required String appended,
  }) async {
    final access = _ref.read(vaultAccessProvider);
    if (access == null) return;
    final hosted = _hostedVault();
    final sendSeq = hosted == null ? 0 : _sent(hosted, id);
    if (hosted != null) _sending(hosted, id, sendSeq);
    try {
      NoteUpdateResult result;
      var merged = false;
      try {
        result = await access.notes.updateNote(
          noteId: id,
          expectedVersion: version,
          contentMd: content,
        );
      } on MemexException catch (e) {
        // On a hosted vault the daily note merges (Req 60) rather than
        // dropping the text (#102).
        if (hosted == null || e.kind != MemexErrorKind.versionConflict) {
          rethrow;
        }
        result = (await _mergeAndSave(
          access,
          noteId: id,
          baseVersion: version,
          local: content,
          title: null,
        )).result;
        merged = true;
      }
      if (hosted != null &&
          _afterSave(
            hosted,
            id,
            sendSeq,
            sent: content,
            baseVersion: version,
            savedVersion: result.version,
            merged: merged,
          ) &&
          _activeNoteId == id &&
          _virtualDate == null) {
        // Opened since, with a queued save: the editor keeps its base.
        final entry = _queue.entryFor(hosted, id)!;
        final base = entry.save.baseVersion;
        state = state.copyWith(lastSavedVersion: base);
        _setBase(id, base, entry.baseText, entry.baseTitle);
      }
    } on Exception catch (e) {
      if (hosted != null &&
          _couldNotReach(e) &&
          !_supersededBy(hosted, id, sendSeq)) {
        final older = _queue.entryFor(hosted, id);
        if (older != null) {
          // Not superseded, so the entry was queued by an older write: it
          // is the person's unsaved edit and keeps its place and base.
          final text = _withAppended(older.save.text, appended);
          _queue
            ..updateText(hosted, id, text)
            ..release(hosted, id);
          if (_activeNoteId == id &&
              _virtualDate == null &&
              state.contentMd == older.save.text) {
            state = state.copyWith(contentMd: text);
          }
        } else {
          _queue.put(
            vault: hosted,
            noteId: id,
            title: title,
            text: content,
            baseVersion: version,
            now: _ref.read(clockProvider).now(),
            serverName: _serverNameOf(e, hosted),
          );
          _queuedBy[(hosted, id)] = sendSeq;
        }
        if (_connected(hosted)) _retryQueued(hosted);
      }
      return;
    } finally {
      if (hosted != null) _settled(hosted, id, sendSeq);
    }
    _bumpRevision();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _serverSub?.close();
    // Nothing held back goes once the controller is gone.
    _wakeSettleWaiters(all: true);
    super.dispose();
  }
}

/// True when [error] means a hosted save couldn't reach the vault server:
/// unreachable or timed out (D17), or a `401` (Req 51, L16).
bool _couldNotReach(Object error) =>
    error is VaultUnreachableException ||
    (error is MemexException && error.code == 'unauthorized');

final editorControllerProvider =
    StateNotifierProvider<EditorController, EditorStateValue>(
      EditorController.new,
    );

/// What happens once the virtual Today note for [date] became the daily
/// note [noteId] (D9).
typedef VirtualTodayResolved = void Function({
  required String date,
  required String noteId,
});

/// The virtual Today seam (D9, #261): told when a virtual Today note
/// resolved onto its daily note. On the desktop it hands the resolution to
/// `tabsProvider.notifier.resolveVirtualToday`; the Mobile app overrides it
/// to go to `MobileSelection` (it never builds `tabsProvider`).
final virtualTodayResolvedProvider = Provider<VirtualTodayResolved>(
  (ref) =>
      ({required String date, required String noteId}) => ref
          .read(tabsProvider.notifier)
          .resolveVirtualToday(date: date, noteId: noteId),
);

/// The daily body [body] with [text] appended to its person section
/// (C3.1), unchanged when the person section already holds [text].
String _withAppended(String body, String text) {
  final split = splitDailyBody(body);
  if (split.person.contains(text.trimRight())) return body;
  return assembleDailyBody(appendToPerson(split.person, text), split.chips);
}

/// [person] without the [text] at its end (ignoring trailing whitespace),
/// unchanged when it does not end with it.
String _withoutTrailing(String person, String text) {
  final p = person.trimRight();
  final t = text.trimRight();
  if (!p.endsWith(t)) return person;
  return p.substring(0, p.length - t.length);
}
