import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app_lifecycle.dart';
import '../clock.dart';
import '../editor_controller.dart';
import '../pending_saves.dart';
import '../tabs_state.dart' show VirtualTodayTab;
import '../vault_state.dart';
import 'unsent_store.dart';

/// What a draft was written with: a later write of the same note with the
/// same values writes nothing ([_sameValues]).
typedef _DraftValues = (
  String title,
  String text,
  int? baseVersion,
  String? baseText,
  String? baseTitle,
  Map<String, Object?>? mindMap,
  Map<String, Object?>? baseMindMap,
);

/// True when [a] and [b] hold the same values: the `mind_map`s compare
/// deep-equal ([viewStateEquals]), the rest with `==`.
bool _sameValues(_DraftValues? a, _DraftValues b) =>
    a != null &&
    a.$1 == b.$1 &&
    a.$2 == b.$2 &&
    a.$3 == b.$3 &&
    a.$4 == b.$4 &&
    a.$5 == b.$5 &&
    viewStateEquals(a.$6, b.$6) &&
    viewStateEquals(a.$7, b.$7);

/// The write-ahead journal (D10, Req 47): saves the open editor's
/// `EditorController.unconfirmedSave` as a draft in the queue's store on
/// each debounced edit and, awaited, whenever the app goes `inactive` or
/// `paused` (D15, through `appLifecycleProvider`). A confirmed save removes
/// the draft. Drafts stay outside `pendingSaveQueueProvider`'s state; they
/// become queue entries only on `PendingSaveQueue.restore()`.
///
/// - A debounced edit is an edit of the open note's text, title or `mind_map`
///   (Spec #349 TD6: a view-state-only edit writes a draft too) followed
///   by [saveDebounce] with no further edit, also while an earlier save of
///   the note is in flight (its save waits for that one). The draft is also
///   asked for whenever the editor's status turns `saving`, before the
///   save's request goes out; a draft already written with the same values
///   is not written again.
/// - A note the queue holds already writes no draft (the queue writes its
///   text through on every edit).
/// - A draft goes once the server confirmed the note: no write of it is
///   left in the editor's hands (it landed, or failed into the queue) and,
///   while the editor shows it, the editor holds nothing unconfirmed;
///   checked again each time a write settles
///   (`EditorController.onWriteSettled`).
/// - Each write carries the server's name and never a token.
class UnsentJournal {
  UnsentJournal(this._ref)
    : _queue = _ref.read(pendingSaveQueueProvider.notifier),
      _store = _ref.read(pendingSaveQueueProvider.notifier).store! {
    _ref.listen<EditorStateValue>(editorControllerProvider, _onEditor);
    _ref.listen<List<QueuedSave>>(pendingSaveQueueProvider, (_, _) => _sweep());
    _ref.listen<int>(vaultRevisionProvider, (_, _) => _sweep());
    _ref.listen<AppLifecycleState>(
      appLifecycleProvider,
      (_, next) => unawaited(onLifecycle(next)),
      onError: (_, _) {},
    );
    final stopSettled = _editor.onWriteSettled(_sweep);
    _ref.onDispose(() {
      _debounce?.cancel();
      stopSettled();
    });
  }

  final Ref _ref;
  final PendingSaveQueue _queue;
  final UnsentStore _store;

  /// The drafts this journal wrote and has not removed, with their values.
  final Map<(HostedVaultRef, String), _DraftValues> _drafted = {};

  /// The draft writes asked for and not landed yet (failures swallowed).
  final Set<Future<void>> _pending = {};

  /// The debounce of the last edit; its tick writes the draft.
  Timer? _debounce;

  EditorController get _editor => _ref.read(editorControllerProvider.notifier);

  /// Writes the editor's unconfirmed save (if any) as its draft now.
  /// Completes once that store write has landed.
  Future<void> flush() async {
    _debounce?.cancel();
    _debounce = null;
    _write();
    await Future.wait([..._pending]);
  }

  /// The app moved to [state]: on `inactive` or `paused` the returned
  /// future completes only after the journal's flush has landed in the
  /// store. Other states write nothing.
  Future<void> onLifecycle(AppLifecycleState state) async {
    if (state != AppLifecycleState.inactive &&
        state != AppLifecycleState.paused) {
      return;
    }
    await flush();
    await _queue.flush();
  }

  void _onEditor(EditorStateValue? previous, EditorStateValue next) {
    if (next.status == SaveStatus.dirty &&
        (previous == null ||
            previous.contentMd != next.contentMd ||
            previous.title != next.title ||
            !identical(previous.mindMap, next.mindMap))) {
      _debounce?.cancel();
      _debounce = _ref.read(clockProvider).after(saveDebounce, () {
        _debounce = null;
        _write();
      });
    }
    if (next.status == SaveStatus.saving &&
        previous?.status != SaveStatus.saving) {
      _write();
    }
    _sweep();
  }

  /// Writes the editor's unconfirmed save as its note's draft, unless the
  /// queue holds the note or the same draft is written already.
  void _write() {
    final u = _editor.unconfirmedSave;
    if (u == null) return;
    if (_queue.entryFor(u.vault, u.noteId) != null) return;
    final key = (u.vault, u.noteId);
    final values = (
      u.title,
      u.text,
      u.baseVersion,
      u.baseText,
      u.baseTitle,
      u.mindMap,
      u.baseMindMap,
    );
    if (_sameValues(_drafted[key], values)) return;
    _drafted[key] = values;
    final title = u.title.trim();
    final draft = QueuedSave(
      vault: u.vault,
      save: PendingSave(
        noteId: u.noteId,
        title: u.title,
        text: u.text,
        baseVersion: u.baseVersion,
        since: _ref.read(clockProvider).now(),
        serverName: _ref.read(hostedServerNameProvider(u.vault.serverId)),
      ),
      sendTitle: VirtualTodayTab.dateOf(u.noteId) == null && title.isNotEmpty
          ? title
          : null,
      baseText: u.baseText,
      baseTitle: u.baseTitle,
      mindMap: u.mindMap,
      baseMindMap: u.baseMindMap,
    );
    _track(_store.writeDraft(draft));
  }

  /// Removes every draft whose note the server confirmed (see the class
  /// doc).
  void _sweep() {
    if (_drafted.isEmpty) return;
    final editor = _editor;
    final vault = _ref.read(currentVaultProvider);
    final open = editor.activeNoteId;
    final unconfirmed = editor.unconfirmedSave;
    for (final key in [..._drafted.keys]) {
      final (draftVault, noteId) = key;
      final shown = draftVault == vault && noteId == open;
      // A shown note opened again while its save is in flight loads clean:
      // its draft stays until that write settles too.
      final keep =
          (shown && unconfirmed != null) ||
          editor.hasUnconfirmedWrite(draftVault, noteId);
      if (keep) continue;
      _drafted.remove(key);
      _track(_store.removeDraft(draftVault, noteId));
    }
  }

  void _track(Future<void> write) {
    final settled = write.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _pending.add(settled);
    unawaited(settled.whenComplete(() => _pending.remove(settled)));
  }
}

/// The journal of the queue's store: null when `pendingSaveQueueProvider`'s
/// queue has no store (desktop). The Mobile app root keeps it alive.
final unsentJournalProvider = Provider<UnsentJournal?>((ref) {
  final store = ref.watch(pendingSaveQueueProvider.notifier).store;
  if (store == null) return null;
  return UnsentJournal(ref);
});
