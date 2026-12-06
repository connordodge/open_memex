// The mind map controller (Spec #349 TD5, TD10, R25–R28, R48, R50, R53–R55;
// rulings D2, D6, D9, D10, D11; WI #358): one per open map, keyed by note
// id. It holds the parsed tree, the view state, the selection, the edit
// session and the undo/redo history, and writes every map edit through the
// one EditorController's `onContentChanged` / `onViewStateChanged`.
//
// The editor is the source of truth while its `activeNoteId` is this note:
// the controller reads its title, body and `mindMap`, and writes only
// through those two calls (D2, D10: it never builds body text and never
// loads a note). While the editor shows another note the controller keeps
// what it last showed and writes nothing.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../mind_map/mind_map_document.dart';
import '../mind_map/mind_map_edits.dart';
import '../mind_map/mind_map_view_state.dart';
import 'app_platform.dart';
import 'editor_controller.dart';
import 'mind_map_support.dart';
import 'pending_saves.dart' show viewStateEquals;
import 'tabs_state.dart';
import 'vault_access_state.dart';

/// The most undo steps one map keeps (TD10).
const kMindMapUndoLimit = 200;

/// The node being edited (R26–R28).
class MindMapEditing {
  const MindMapEditing({
    required this.path,
    required this.text,
    required this.isNew,
  });

  /// The edited node's index path.
  final List<int> path;

  /// The node's text as typed so far.
  final String text;

  /// Whether the node was created by the command that started this session
  /// (R28: removed when its text is still empty when editing ends).
  final bool isNew;
}

/// What [MindMapController] shows.
class MindMapControllerState {
  const MindMapControllerState({
    required this.doc,
    this.viewState = const MindMapViewState(),
    this.selection,
    this.editing,
    this.canUndo = false,
    this.canRedo = false,
    this.undoLabel,
    this.redoLabel,
    this.refusal,
  });

  /// The parse of the editor's title and body.
  final MindMapDocument doc;

  /// The editor's `mindMap`, read leniently.
  final MindMapViewState viewState;

  /// The selected node's index path (`[]` is the central node), or null.
  final List<int>? selection;

  /// The edit session, or null when no node is being edited.
  final MindMapEditing? editing;

  final bool canUndo;
  final bool canRedo;

  /// The step [MindMapController.undo] undoes, e.g. `Fold “See”`.
  final String? undoLabel;

  /// The step [MindMapController.redo] redoes, e.g. `Fold “See”`.
  final String? redoLabel;

  /// The last refused edit's message, for the snackbar: set when the vault
  /// does not support mind maps (R55), cleared by the next command that
  /// runs.
  final String? refusal;
}

/// What one side of an undo step restores: the body, the `mind_map` (its
/// meaning, [_meaning]) and the selection by node-text path.
class _Snapshot {
  const _Snapshot(this.body, this.mindMap, this.selection);

  final String body;
  final Map<String, Object?> mindMap;
  final List<String>? selection;

  bool sameContent(_Snapshot other) =>
      body == other.body && viewStateEquals(mindMap, other.mindMap);
}

class _Step {
  const _Step(this.before, this.after, this.label);

  final _Snapshot before;
  final _Snapshot after;
  final String label;
}

/// An open edit session.
class _Session {
  _Session({
    required this.before,
    required this.path,
    required this.text,
    required this.isNew,
    required this.newParent,
  });

  /// The editor before the session (before the add, for a new node).
  final _Snapshot before;

  final List<int> path;
  String text;
  final bool isNew;

  /// The new node is a new parent (AddParent): its removal keeps its
  /// children (R28).
  final bool newParent;
}

/// What the controller last knew of the editor's note: a difference that
/// is not the controller's own write is a change from elsewhere.
class _Known {
  const _Known(this.title, this.body, this.mindMap);

  final String title;
  final String body;
  final Map<String, Object?> mindMap;

  bool matches(EditorStateValue s) =>
      s.title == title &&
      s.contentMd == body &&
      viewStateEquals(_meaning(s.mindMap), mindMap);
}

/// The view state [json] means: read leniently and written back, so a
/// missing `mind_map` and `{}` are the same.
Map<String, Object?> _meaning(Object? json) =>
    MindMapViewState.fromJson(json).toJson();

/// One open map's controller (TD5).
class MindMapController extends StateNotifier<MindMapControllerState> {
  MindMapController(this._ref, this.noteId)
    : super(MindMapControllerState(doc: MindMapDocument.parse('', ''))) {
    final editor = _ref.read(editorControllerProvider);
    _seenRevision = editor.externalRevision;
    if (_editor.activeNoteId == noteId) _follow(editor);
    _ref.listen<EditorStateValue>(
      editorControllerProvider,
      (_, next) => _onEditor(next),
    );
  }

  final Ref _ref;

  /// The map note's id.
  final String noteId;

  MindMapDocument _doc = MindMapDocument.parse('', '');
  MindMapViewState _view = const MindMapViewState();
  List<int>? _selection;
  String? _refusal;
  _Session? _session;
  final List<_Step> _undo = [];
  final List<_Step> _redo = [];

  /// Null until the editor first shows this note.
  _Known? _known;
  int _seenRevision = 0;

  /// True while the controller's own writes reach the editor.
  bool _writing = false;

  /// A change from elsewhere arrived during the edit session: applied once,
  /// when it ends (R53).
  bool _pendingExternal = false;

  EditorController get _editor => _ref.read(editorControllerProvider.notifier);
  EditorStateValue get _editorState => _ref.read(editorControllerProvider);
  bool get _shown => _editor.activeNoteId == noteId;

  /// Applies [command] and writes the result (D2). A refused or unchanged
  /// command writes nothing and adds no undo step. An add starts editing
  /// the new node (R28). An open edit session ends first.
  void run(MindMapCommand command) {
    if (_session != null) endEdit();
    if (!_mayWrite()) return;
    final edit = applyMindMapCommand(_doc, _view, command);
    _refusal = null;
    if (edit.refusal != null || !edit.changed) {
      _emit();
      return;
    }
    final before = _snapshot();
    final label = _label(command, edit);
    final keep = _textPath(_selection);
    _writeThrough(edit.body, edit.viewState.toJson());
    _selection = command is SetLayout
        ? _indexPath(keep)
        : _validPath(edit.selection);
    if (_isAdd(command)) {
      final node = _nodeAt(_doc, edit.selection);
      _session = _Session(
        before: before,
        path: edit.selection,
        text: node?.text ?? '',
        isNew: true,
        newParent: command is AddParent,
      );
    } else {
      _push(_Step(before, _snapshot(), label));
    }
    _emit();
  }

  /// Selects the node at index path [path] (R25); a path with no node
  /// changes nothing. An open edit session stays open: callers end it
  /// first.
  void select(List<int> path) {
    if (_nodeAt(_doc, path) == null) return;
    _selection = List.unmodifiable(path);
    _emit();
  }

  /// Selects the node at node-text path [path] (R25); with no such node
  /// nothing is selected.
  void selectTextPath(List<String> path) {
    _selection = _indexPath(path);
    _emit();
  }

  void clearSelection() {
    _selection = null;
    _emit();
  }

  /// Starts editing the selected node; [replaceWith] replaces its text
  /// (R26, L21). Not on the central node, whose text is the note title
  /// (A6 renames it).
  void startEdit({String? replaceWith}) {
    final path = _selection;
    if (_session != null || path == null || path.isEmpty) return;
    final node = _nodeAt(_doc, path);
    if (node == null || !_mayWrite()) return;
    _session = _Session(
      before: _snapshot(),
      path: path,
      text: node.text,
      isNew: false,
      newParent: false,
    );
    _emit();
    if (replaceWith != null) updateEditText(replaceWith);
  }

  /// The edited node's text changed (R26): runs SetText, so the editor's
  /// debounce saves it as Text view does. No undo step until [endEdit].
  void updateEditText(String text) {
    final session = _session;
    if (session == null || text == session.text || !_mayWrite()) return;
    final command = SetText(session.path, text);
    if (_pendingExternal) {
      // The editor holds a change from elsewhere the map shows only when
      // the edit ends: write the text into the editor's body, not over it.
      final shownNode = _nodeAt(_doc, session.path);
      final s = _editorState;
      final live = MindMapDocument.parse(s.title, s.contentMd);
      final liveNode = shownNode == null
          ? null
          : live.nodeAtTextPath(shownNode.textPath);
      if (liveNode != null) {
        final edit = applyMindMapCommand(
          live,
          MindMapViewState.fromJson(s.mindMap),
          SetText(liveNode.indexPath, text),
        );
        if (edit.changed) {
          _write(edit.body, edit.viewState.toJson());
        }
      }
      final local = applyMindMapCommand(_doc, _view, command);
      if (local.changed) {
        _doc = MindMapDocument.parse(_doc.title, local.body);
        _view = local.viewState;
      }
    } else {
      final edit = applyMindMapCommand(_doc, _view, command);
      if (edit.changed) _writeThrough(edit.body, edit.viewState.toJson());
    }
    session.text = text;
    _emit();
  }

  /// Ends editing and keeps the text (R27): the node stays selected and the
  /// session is one undo step. A new node still empty is removed, leaving
  /// the history as it was before the add (R28). A change from elsewhere
  /// that arrived during the session is applied now, once (R53).
  void endEdit() {
    final session = _session;
    if (session == null) return;
    _session = null;
    final shownNode = _nodeAt(_doc, session.path);
    final shownPath = shownNode?.textPath;
    if (session.isNew && session.text.isEmpty) {
      _removeNew(session, shownPath);
      if (_pendingExternal) {
        _applyExternal(_editorState, session.before.selection);
      } else {
        _selection = _indexPath(session.before.selection);
        _emit();
      }
      return;
    }
    if (_pendingExternal) {
      _applyExternal(_editorState, shownPath);
      return;
    }
    _selection = _validPath(session.path);
    if (_shown) {
      final after = _snapshot();
      if (!after.sameContent(session.before)) {
        final label = session.isNew
            ? 'Add node'
            : 'Edit ${_quote(_display(shownNode))}';
        _push(_Step(session.before, after, label));
      }
    }
    _emit();
  }

  /// Restores the step before the last one through the same two writes
  /// (one save) and its selection (TD10).
  void undo() {
    if (_session != null) endEdit();
    if (_undo.isEmpty || !_mayWrite()) return;
    final step = _undo.removeLast();
    _restore(step.before);
    _redo.add(step);
    _emit();
  }

  /// Reapplies the last undone step (TD10).
  void redo() {
    if (_session != null) endEdit();
    if (_redo.isEmpty || !_mayWrite()) return;
    final step = _redo.removeLast();
    _restore(step.after);
    _undo.add(step);
    _emit();
  }

  // ---- writing ----

  /// Whether a command may write: the vault supports mind maps (R55; else
  /// the refusal message is set), can be written (R54), and the editor
  /// shows this note.
  bool _mayWrite() {
    if (!_ref.read(mindMapSupportProvider)) {
      _refusal = kUpdateMemexForMindMaps;
      _emit();
      return false;
    }
    if (_ref.read(vaultAccessProvider)?.canWrite != true) return false;
    return _shown;
  }

  /// The one way map writes reach the editor (A7 holds it back for a map
  /// not yet created, #361): a changed [body] through `onContentChanged`,
  /// then a changed view state [mindMap] (by meaning) through
  /// `onViewStateChanged`, so B4's debounce saves both in one `updateNote`
  /// (R51).
  void _write(String body, Map<String, Object?> mindMap) {
    final s = _editorState;
    final editor = _editor;
    _writing = true;
    try {
      if (body != s.contentMd) editor.onContentChanged(body);
      if (!viewStateEquals(_meaning(mindMap), _meaning(s.mindMap))) {
        editor.onViewStateChanged(mindMap);
      }
    } finally {
      _writing = false;
    }
    _seenRevision = _editorState.externalRevision;
  }

  /// [_write], then shows what the editor now holds.
  void _writeThrough(String body, Map<String, Object?> mindMap) {
    _write(body, mindMap);
    _adopt(_editorState);
  }

  void _restore(_Snapshot snapshot) {
    _writeThrough(snapshot.body, snapshot.mindMap);
    _selection = _indexPath(snapshot.selection);
  }

  /// Removes the empty new node of [session] (R28): Delete, or
  /// DeleteKeepChildren for a new parent so its children stay.
  void _removeNew(_Session session, List<String>? shownPath) {
    if (!_shown) return;
    MindMapCommand remove(List<int> path) =>
        session.newParent ? DeleteKeepChildren(path) : Delete(path);
    if (_pendingExternal) {
      final s = _editorState;
      final live = MindMapDocument.parse(s.title, s.contentMd);
      final node = shownPath == null ? null : live.nodeAtTextPath(shownPath);
      if (node == null) return;
      final edit = applyMindMapCommand(
        live,
        MindMapViewState.fromJson(s.mindMap),
        remove(node.indexPath),
      );
      if (edit.changed) _write(edit.body, edit.viewState.toJson());
      return;
    }
    final edit = applyMindMapCommand(_doc, _view, remove(session.path));
    if (edit.changed) _writeThrough(edit.body, edit.viewState.toJson());
  }

  // ---- following the editor ----

  void _onEditor(EditorStateValue next) {
    if (_writing || !mounted) return;
    final rose = next.externalRevision != _seenRevision;
    _seenRevision = next.externalRevision;
    if (!_shown) return;
    final known = _known;
    if (known == null) {
      _follow(next);
      return;
    }
    if (!rose && known.matches(next)) return;
    if (_session != null) {
      _pendingExternal = true;
      return;
    }
    _applyExternal(next, _textPath(_selection));
  }

  /// The editor shows this note for the first time: show it.
  void _follow(EditorStateValue s) {
    _adopt(s);
    _emit();
  }

  /// A change this device did not make (another device, an agent, Text
  /// view, a reload on arrival): re-parse, keep the selection by text path
  /// where the node still exists, and clear the history (R50, R53, L22).
  void _applyExternal(EditorStateValue s, List<String>? selection) {
    _pendingExternal = false;
    _adopt(s);
    _selection = _indexPath(selection);
    _undo.clear();
    _redo.clear();
    _emit();
  }

  void _adopt(EditorStateValue s) {
    _doc = MindMapDocument.parse(s.title, s.contentMd);
    _view = MindMapViewState.fromJson(s.mindMap);
    _known = _Known(s.title, s.contentMd, _meaning(s.mindMap));
  }

  // ---- history ----

  void _push(_Step step) {
    _undo.add(step);
    if (_undo.length > kMindMapUndoLimit) _undo.removeAt(0);
    _redo.clear();
  }

  _Snapshot _snapshot() {
    final s = _editorState;
    return _Snapshot(s.contentMd, _meaning(s.mindMap), _textPath(_selection));
  }

  /// The step label (R48): `<verb> “<node text>”`, the node's text when the
  /// step is made unless the verb names the text after it.
  String _label(MindMapCommand command, MindMapEdit edit) {
    String named(List<int> path) => _quote(_display(_nodeAt(_doc, path)));
    final view = _view.forDocument(_doc);
    return switch (command) {
      SetText() => () {
        final after = MindMapDocument.parse(_doc.title, edit.body);
        return 'Edit ${_quote(_display(_nodeAt(after, edit.selection)))}';
      }(),
      AddChild() ||
      AddSiblingBelow() ||
      AddSiblingAbove() ||
      AddMainBranch() ||
      AddParent() => 'Add node',
      Delete(:final path) ||
      DeleteKeepChildren(:final path) => 'Delete ${named(path)}',
      MoveUp(:final path) ||
      MoveDown(:final path) ||
      MoveInto(:final path) ||
      MoveTo(:final path) => 'Move ${named(path)}',
      Indent(:final path) => 'Indent ${named(path)}',
      Outdent(:final path) => 'Outdent ${named(path)}',
      SetSide(:final path, :final side) =>
        'Switch ${named(path)} to the ${side.name} side',
      ToggleFold(:final path) =>
        '${_isFolded(view, path) ? 'Unfold' : 'Fold'} ${named(path)}',
      FoldSiblings(:final path) => 'Fold ${named(path)}',
      SetLayout(:final style) => 'Layout ${_quote(_styleName(style))}',
      ToggleTask(:final path) =>
        _nodeAt(_doc, path)?.task == MindMapTask.none
            ? 'Make ${named(path)} a task'
            : 'Remove task from ${named(path)}',
      ToggleDone(:final path) =>
        _nodeAt(_doc, path)?.task == MindMapTask.done
            ? 'Reopen ${named(path)}'
            : 'Complete ${named(path)}',
      Link(:final path) => 'Link ${named(path)}',
      TurnIntoNote(:final path) => 'Turn ${named(path)} into a note',
    };
  }

  bool _isFolded(MindMapViewState view, List<int> path) {
    final node = _nodeAt(_doc, path);
    return node != null && view.isFolded(node);
  }

  // ---- paths ----

  List<String>? _textPath(List<int>? path) =>
      path == null ? null : _nodeAt(_doc, path)?.textPath;

  List<int>? _indexPath(List<String>? textPath) {
    if (textPath == null) return null;
    final node = _doc.nodeAtTextPath(textPath);
    return node == null ? null : List.unmodifiable(node.indexPath);
  }

  List<int>? _validPath(List<int> path) =>
      _nodeAt(_doc, path) == null ? null : List.unmodifiable(path);

  void _emit() {
    if (!mounted) return;
    final session = _session;
    state = MindMapControllerState(
      doc: _doc,
      viewState: _view,
      selection: _selection,
      editing: session == null
          ? null
          : MindMapEditing(
              path: List.unmodifiable(session.path),
              text: session.text,
              isNew: session.isNew,
            ),
      canUndo: _undo.isNotEmpty,
      canRedo: _redo.isNotEmpty,
      undoLabel: _undo.isEmpty ? null : _undo.last.label,
      redoLabel: _redo.isEmpty ? null : _redo.last.label,
      refusal: _refusal,
    );
  }
}

bool _isAdd(MindMapCommand command) => switch (command) {
  AddChild() ||
  AddSiblingBelow() ||
  AddSiblingAbove() ||
  AddMainBranch() ||
  AddParent() => true,
  _ => false,
};

MindMapNode? _nodeAt(MindMapDocument doc, List<int> path) {
  var node = doc.central;
  for (final i in path) {
    if (i < 0 || i >= node.children.length) return null;
    node = node.children[i];
  }
  return node;
}

/// [node]'s text as shown (link markup resolved to its label).
String _display(MindMapNode? node) =>
    node == null ? '' : node.displayRuns.map((r) => r.text).join();

String _quote(String text) => '“$text”';

String _styleName(MindMapLayoutStyle style) => switch (style) {
  MindMapLayoutStyle.balanced => 'Balanced',
  MindMapLayoutStyle.right => 'Right',
};

/// The ref-counted keep-alive of mind map controllers (the phone map screen,
/// #372): a controller stays alive while any tab shows its map or any
/// retain of its note id is held.
class MindMapRetains extends StateNotifier<Map<String, int>> {
  MindMapRetains() : super(const {});

  /// Keeps [noteId]'s controller alive until the returned release runs.
  /// Releasing twice releases once.
  void Function() retainMindMap(String noteId) {
    state = {...state, noteId: (state[noteId] ?? 0) + 1};
    var released = false;
    return () {
      if (released || !mounted) return;
      released = true;
      final count = (state[noteId] ?? 0) - 1;
      state = {
        for (final MapEntry(:key, :value) in state.entries)
          if (key != noteId) key: value,
        if (count > 0) noteId: count,
      };
    };
  }
}

final mindMapRetainsProvider =
    StateNotifierProvider<MindMapRetains, Map<String, int>>(
      (ref) => MindMapRetains(),
    );

/// The note ids the open tabs show, a canvas tab zoomed into a note
/// included (D11). Empty on the phone, which never builds `tabsProvider`
/// and keeps its map alive with [MindMapRetains] (#372).
final mindMapTabNoteIdsProvider = Provider<Set<String>>((ref) {
  if (ref.watch(appPlatformProvider) == AppPlatform.ios) return const {};
  return {
    for (final tab in ref.watch(tabsProvider).tabs)
      if (tab is NoteTab)
        tab.id
      else if (tab is CanvasTab && tab.zoomedNoteId != null)
        tab.zoomedNoteId!,
  };
});

/// One [MindMapController] per map note id (D11), alive while any tab shows
/// the map or any [MindMapRetains.retainMindMap] of it is held; disposed,
/// with its history, when none does (R50).
final mindMapControllerProvider = StateNotifierProvider.autoDispose
    .family<MindMapController, MindMapControllerState, String>((ref, noteId) {
      KeepAliveLink? link;
      void hold() {
        final kept =
            ref.read(mindMapTabNoteIdsProvider).contains(noteId) ||
            (ref.read(mindMapRetainsProvider)[noteId] ?? 0) > 0;
        if (kept) {
          link ??= ref.keepAlive();
        } else {
          link?.close();
          link = null;
        }
      }

      ref.listen(mindMapTabNoteIdsProvider, (_, _) => hold());
      ref.listen(mindMapRetainsProvider, (_, _) => hold());
      hold();
      return MindMapController(ref, noteId);
    });
