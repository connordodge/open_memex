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

import 'dart:async';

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
    this.multiSelection = const [],
    this.editing,
    this.canUndo = false,
    this.canRedo = false,
    this.undoLabel,
    this.redoLabel,
    this.refusal,
    this.refusalSeq = 0,
  });

  /// The parse of the editor's title and body.
  final MindMapDocument doc;

  /// The editor's `mindMap`, read leniently.
  final MindMapViewState viewState;

  /// The selected node's index path (`[]` is the central node), or null.
  /// With a [multiSelection] it is one of its nodes, the one the map's keys
  /// act on.
  final List<int>? selection;

  /// Every selected node's index path, in body order, while a box selection
  /// or a ⇧-click selects more than one node; empty otherwise. Any change
  /// to the document, a single selection or an edit clears it.
  final List<List<int>> multiSelection;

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

  /// Counts the run, undo and redo attempts refused because the vault does
  /// not support mind maps (R55) or cannot be written (R54): up by exactly 1
  /// on each, so a view can show the snackbar on every refused attempt, not
  /// only the first. Selection, edits that succeed and commands the mind
  /// map itself refuses or leaves unchanged do not change it.
  final int refusalSeq;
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
    required this.liveDoc,
  }) : livePath = path;

  /// The editor before the session (before the add, for a new node).
  final _Snapshot before;

  /// The edited node's index path in the document the map shows.
  final List<int> path;
  String text;
  final bool isNew;

  /// The new node is a new parent (AddParent): its removal keeps its
  /// children (R28).
  final bool newParent;

  /// The parse of what the editor holds. It differs from the shown document
  /// once a change from elsewhere arrives during the session (R53).
  MindMapDocument liveDoc;

  /// The edited node's index path in [liveDoc]; null once that node is gone.
  List<int>? livePath;

  /// Whether ending the session removes its node (R28).
  bool get removesNode => isNew && text.isEmpty;
}

/// A new node whose session ended still empty while the editor showed
/// another note: removed when the map is shown again (R28).
class _Orphan {
  const _Orphan(this.doc, this.path, this.newParent);

  /// The editor's body when the session ended, and the node's path in it.
  final MindMapDocument doc;
  final List<int> path;
  final bool newParent;
}

/// Carries index paths across the end of an edit session: [path] maps a
/// node's path (null when the node is gone), [slot] a sibling slot index
/// under a parent given by its old path.
typedef _Remap = ({
  List<int>? Function(List<int>) path,
  int Function(List<int> parent, int index) slot,
});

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

/// What a map not yet created hands to its note's controller once the note
/// exists (#361, TD7): the body and view state its writes held, its
/// selection, its open edit and its undo history.
class MindMapHandoff {
  MindMapHandoff._(
    this._body,
    this._mindMap,
    this._selection,
    this._session,
    this._undo,
    this._redo,
  );

  final String _body;
  final Map<String, Object?>? _mindMap;
  final List<int>? _selection;
  final _Session? _session;
  final List<_Step> _undo;
  final List<_Step> _redo;
}

/// One open map's controller (TD5).
class MindMapController extends StateNotifier<MindMapControllerState> {
  MindMapController(this._ref, this.noteId)
    : super(MindMapControllerState(doc: MindMapDocument.parse('', ''))) {
    final editor = _ref.read(editorControllerProvider);
    _seenRevision = editor.externalRevision;
    if (VirtualMindMapTab.isVirtualId(noteId)) {
      // A map not yet created (#361, TD7): an empty, untitled map whose
      // writes wait for its note.
      _held = const EditorStateValue(
        title: '',
        contentMd: '',
        status: SaveStatus.idle,
      );
      _follow(_held!);
    } else if (_editor.activeNoteId == noteId) {
      _follow(editor);
    }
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

  /// The multi-selection and the document it names nodes of.
  List<List<int>> _multi = const [];
  MindMapDocument? _multiDoc;
  String? _refusal;
  int _refusalSeq = 0;
  _Session? _session;
  final List<_Step> _undo = [];
  final List<_Step> _redo = [];

  /// Null until the editor first shows this note.
  _Known? _known;
  int _seenRevision = 0;

  /// True while the controller's own writes reach the editor.
  bool _writing = false;

  /// A change from elsewhere arrived during the edit session, or while the
  /// editor showed another note after it: applied once, when the session
  /// ends and the editor shows this note (R53).
  bool _pendingExternal = false;

  /// A new node left empty while the editor showed another note.
  _Orphan? _orphan;
  bool _orphanScheduled = false;

  /// What a map not yet created (#361, TD7) holds in place of the editor:
  /// it reads this, and its writes land here, held until its note exists
  /// ([handOff], [takeOver]). Null for a map note.
  EditorStateValue? _held;

  EditorController get _editor => _ref.read(editorControllerProvider.notifier);
  EditorStateValue get _editorState =>
      _held ?? _ref.read(editorControllerProvider);
  bool get _shown => _held != null || _editor.activeNoteId == noteId;

  /// A map not yet created (#361): shows [title] as its central node's
  /// text, writing nothing and adding no undo step. Nothing for a map note.
  void setNewTitle(String title) {
    final held = _held;
    if (held == null || held.title == title) return;
    _held = held.copyWith(title: title);
    _adopt(_held!);
    _emit();
  }

  /// A map not yet created (#361) whose note now exists: what its writes
  /// held, its selection, its open edit and its undo history, for the
  /// note's controller to [takeOver]. Its edit ends here, writing nothing.
  /// Null for a map note.
  MindMapHandoff? handOff() {
    final held = _held;
    if (held == null) return null;
    final handoff = MindMapHandoff._(
      held.contentMd,
      held.mindMap,
      _selection,
      _session,
      List.of(_undo),
      List.of(_redo),
    );
    _session = null;
    _emit();
    return handoff;
  }

  /// Takes over [handoff], the map this note was before it existed (#361,
  /// TD7): the held body and view state go to the editor in one write (one
  /// save), and its selection, open edit and undo history carry on here.
  /// Nothing unless the editor shows this note as the create made it (an
  /// empty body, no stored view state): a note written since, by an agent
  /// or another device, keeps what it holds and the handoff is dropped.
  void takeOver(MindMapHandoff handoff) {
    if (_held != null || _editor.activeNoteId != noteId) return;
    final shown = _editorState;
    final asCreated =
        shown.contentMd.trim().isEmpty &&
        (shown.mindMap == null || shown.mindMap!.isEmpty);
    if (!asCreated) return;
    _write(handoff._body, handoff._mindMap ?? const {});
    _adopt(_editorState);
    final session = handoff._session;
    _session = session == null
        ? null
        : _Session(
            before: session.before,
            path: session.path,
            text: session.text,
            isNew: session.isNew,
            newParent: session.newParent,
            liveDoc: _doc,
          );
    final selection = handoff._selection;
    _selection = selection == null ? null : _validPath(selection);
    _undo
      ..clear()
      ..addAll(handoff._undo);
    _redo
      ..clear()
      ..addAll(handoff._redo);
    _emit();
  }

  /// Applies [command] and writes the result (D2). A refused or unchanged
  /// command writes nothing and adds no undo step. An add starts editing
  /// the new node (R28). An open edit session ends first: [command]'s paths
  /// are those of the document shown before it ended and are carried over
  /// to the document after it, and a command aimed at a new node the end
  /// removed (still empty, R28) does nothing more.
  void run(MindMapCommand command) {
    final session = _session;
    var cmd = command;
    if (session != null && session.path.isEmpty) {
      // A title session (#373) moves no node: the paths stand.
      endEdit();
    } else if (session != null) {
      final remap = _remapAcross(session);
      endEdit();
      final carried = _carryCommand(command, remap);
      if (carried == null) return;
      cmd = carried;
    }
    if (!_mayWrite(attempt: true)) return;
    final edit = applyMindMapCommand(_doc, _view, cmd);
    _refusal = null;
    if (edit.refusal != null || !edit.changed) {
      _emit();
      return;
    }
    final before = _snapshot();
    final label = _label(cmd, edit);
    final keep = _textPath(_selection);
    _writeThrough(edit.body, edit.viewState.toJson());
    _selection = cmd is SetLayout
        ? _indexPath(keep)
        : _validPath(edit.selection);
    if (_isAdd(cmd)) {
      final node = _nodeAt(_doc, edit.selection);
      _session = _Session(
        before: before,
        path: edit.selection,
        text: node?.text ?? '',
        isNew: true,
        newParent: cmd is AddParent,
        liveDoc: _doc,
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
    _multi = const [];
    _emit();
  }

  /// Selects every node at the index paths [paths] (a box selection or a
  /// ⇧-click): paths with no node are skipped; one node left is a plain
  /// [select], none clears the selection. The keys act on [primary] when it
  /// is one of them, else on the first node in body order that is not the
  /// central one.
  void selectMany(Iterable<List<int>> paths, {List<int>? primary}) {
    final valid = <List<int>>[];
    for (final path in paths) {
      if (_nodeAt(_doc, path) == null) continue;
      if (valid.any((p) => _samePath(p, path))) continue;
      valid.add(List.unmodifiable(path));
    }
    if (valid.isEmpty) {
      clearSelection();
      return;
    }
    if (valid.length == 1) {
      select(valid.single);
      return;
    }
    valid.sort(_compareBodyOrder);
    final keyed = primary == null
        ? null
        : valid.where((p) => _samePath(p, primary)).firstOrNull;
    _selection = keyed ?? valid.firstWhere((p) => p.isNotEmpty);
    _multi = List.unmodifiable(valid);
    _multiDoc = _doc;
    _emit();
  }

  /// ⇧-click: adds the node at [path] to the selection, or takes it out
  /// when it is already selected.
  void toggleSelected(List<int> path) {
    final current = _multi.isNotEmpty ? _multi : [?_selection];
    final selected = current.any((p) => _samePath(p, path));
    if (selected) {
      selectMany([
        for (final p in current)
          if (!_samePath(p, path)) p,
      ], primary: _selection);
    } else {
      selectMany([...current, path], primary: path);
    }
  }

  /// Selects the node at node-text path [path] (R25); with no such node
  /// nothing is selected.
  void selectTextPath(List<String> path) {
    _selection = _indexPath(path);
    _multi = const [];
    _emit();
  }

  void clearSelection() {
    _selection = null;
    _multi = const [];
    _emit();
  }

  /// Deletes the nodes at index paths [paths] with their descendants as one
  /// write and one undo step (Delete on a multi-selection). The central
  /// node and nodes inside another deleted branch are skipped; nothing to
  /// delete writes nothing.
  void deleteMany(List<List<int>> paths) {
    if (_session != null) endEdit();
    final roots = <List<int>>[
      for (final path in paths)
        if (path.isNotEmpty &&
            _nodeAt(_doc, path) != null &&
            !paths.any((other) => other.isNotEmpty && _isAncestor(other, path)))
          path,
    ];
    if (roots.isEmpty) return;
    if (roots.length == 1) {
      run(Delete(roots.single));
      return;
    }
    if (!_mayWrite(attempt: true)) return;
    // Last in body order first: removing a later branch moves no earlier
    // node, so every path stays valid.
    roots.sort((a, b) => _compareBodyOrder(b, a));
    var doc = _doc;
    var view = _view;
    MindMapEdit? last;
    var count = 0;
    for (final path in roots) {
      final edit = applyMindMapCommand(doc, view, Delete(path));
      if (edit.refusal != null || !edit.changed) continue;
      doc = MindMapDocument.parse(doc.title, edit.body);
      view = edit.viewState;
      last = edit;
      count++;
    }
    _refusal = null;
    if (last == null) {
      _emit();
      return;
    }
    final before = _snapshot();
    _writeThrough(last.body, last.viewState.toJson());
    _selection = _validPath(last.selection);
    _multi = const [];
    _push(_Step(before, _snapshot(), 'Delete $count nodes'));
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
    _multi = const [];
    _session = _Session(
      before: _snapshot(),
      path: path,
      text: node.text,
      isNew: false,
      newParent: false,
      liveDoc: _doc,
    );
    _emit();
    if (replaceWith != null) updateEditText(replaceWith);
  }

  /// Starts the central node's title session (the phone's rename and new
  /// map title, #373): the map shows the central node edited and selected,
  /// [updateEditText] keeps the typed text without writing it (the title
  /// changes through `renameOpenNote` or a new map's create), and [endEdit]
  /// ends it with no write and no undo step. Nothing while a session is
  /// open or the map cannot be written.
  void startTitleEdit() {
    if (_session != null || !_mayWrite()) return;
    _selection = const [];
    _session = _Session(
      before: _snapshot(),
      path: const [],
      text: _doc.central.text,
      isNew: false,
      newParent: false,
      liveDoc: _doc,
    );
    _emit();
  }

  /// The edited node's text changed (R26): runs SetText, so the editor's
  /// debounce saves it as Text view does. No undo step until [endEdit].
  /// While a change from elsewhere is pending the text goes into the
  /// editor's body at the node's place there, which follows renames and
  /// moves of the node and its ancestors.
  void updateEditText(String text) {
    final session = _session;
    if (session == null || text == session.text) return;
    if (session.path.isEmpty) {
      // A title session writes nothing ([startTitleEdit]).
      session.text = text;
      _emit();
      return;
    }
    if (!_mayWrite()) return;
    final command = SetText(session.path, text);
    if (_pendingExternal) {
      // The editor holds a change from elsewhere the map shows only when
      // the edit ends: write the text into the editor's body, not over it.
      final at = session.livePath;
      if (at != null) {
        final edit = applyMindMapCommand(
          session.liveDoc,
          MindMapViewState.fromJson(_editorState.mindMap),
          SetText(at, text),
        );
        if (edit.changed) {
          _write(edit.body, edit.viewState.toJson());
          final s = _editorState;
          session.liveDoc = MindMapDocument.parse(s.title, s.contentMd);
        }
      }
      final local = applyMindMapCommand(_doc, _view, command);
      if (local.changed) {
        _doc = MindMapDocument.parse(_doc.title, local.body);
        _view = local.viewState;
      }
    } else {
      final edit = applyMindMapCommand(_doc, _view, command);
      if (edit.changed) {
        _writeThrough(edit.body, edit.viewState.toJson());
        session.liveDoc = _doc;
      }
    }
    session.text = text;
    _emit();
  }

  /// Ends editing and keeps the text (R27): the node stays selected and the
  /// session is one undo step. A new node still empty is removed, leaving
  /// the history as it was before the add (R28); while the editor shows
  /// another note it is removed when the map is shown again. A change from
  /// elsewhere that arrived during the session is applied now, once, or
  /// when the map is shown again (R53).
  void endEdit() {
    final session = _session;
    if (session == null) return;
    _session = null;
    if (session.path.isEmpty) {
      // A title session ([startTitleEdit]): no write, no undo step; a
      // change from elsewhere that arrived meanwhile applies now (R53).
      if (_pendingExternal && _shown) {
        _applyExternal(_editorState, path: const []);
      } else {
        _selection = _validPath(const []);
        _emit();
      }
      return;
    }
    if (!_shown) {
      // Nothing reaches this note while the editor shows another one.
      if (session.removesNode) {
        final at = session.livePath;
        if (at != null) {
          _orphan = _Orphan(session.liveDoc, at, session.newParent);
        }
        _selection = _indexPath(session.before.selection);
      } else {
        _selection = _validPath(session.path);
      }
      _emit();
      return;
    }
    final shownNode = _nodeAt(_doc, session.path);
    if (session.removesNode) {
      _removeNew(session);
      if (_pendingExternal) {
        _applyExternal(_editorState, textPath: session.before.selection);
      } else {
        _selection = _indexPath(session.before.selection);
        _emit();
      }
      return;
    }
    if (_pendingExternal) {
      _applyExternal(_editorState, path: session.livePath);
      return;
    }
    _selection = _validPath(session.path);
    final after = _snapshot();
    if (!after.sameContent(session.before)) {
      final label = session.isNew
          ? 'Add node'
          : 'Edit ${_quote(_display(shownNode))}';
      _push(_Step(session.before, after, label));
    }
    _emit();
  }

  /// Restores the step before the last one through the same two writes
  /// (one save) and its selection (TD10). An open edit session ends first;
  /// when that end removes a new node still empty, the removal is the undo
  /// (of the add) and no step is undone.
  void undo() {
    final session = _session;
    if (session != null) {
      endEdit();
      if (session.removesNode) return;
    }
    if (_undo.isEmpty || !_mayWrite(attempt: true)) return;
    final step = _undo.removeLast();
    _restore(step.before);
    _redo.add(step);
    _emit();
  }

  /// Reapplies the last undone step (TD10).
  void redo() {
    if (_session != null) endEdit();
    if (_redo.isEmpty || !_mayWrite(attempt: true)) return;
    final step = _redo.removeLast();
    _restore(step.after);
    _undo.add(step);
    _emit();
  }

  // ---- writing ----

  /// Whether a command may write: the vault supports mind maps (R55; else
  /// the refusal message is set), can be written (R54), and the editor
  /// shows this note. A refused [attempt] (a run, undo or redo) raises
  /// the refusal count by 1 (R54, R55).
  bool _mayWrite({bool attempt = false}) {
    if (!_ref.read(mindMapSupportProvider)) {
      _refusal = kUpdateMemexForMindMaps;
      if (attempt) _refusalSeq++;
      _emit();
      return false;
    }
    if (_ref.read(vaultAccessProvider)?.canWrite != true) {
      if (attempt) {
        _refusalSeq++;
        _emit();
      }
      return false;
    }
    return _shown;
  }

  /// The one way map writes reach the editor (A7 holds it back for a map
  /// not yet created, #361): a changed [body] through `onContentChanged`,
  /// then a changed view state [mindMap] (by meaning) through
  /// `onViewStateChanged`, so B4's debounce saves both in one `updateNote`
  /// (R51). A view state that means the stored one is written as the
  /// stored value itself, so the save compares equal to it; with no stored
  /// `mind_map`, that value is null (D9a). For a map not yet created the
  /// write lands in what it holds instead ([_held]), and reaches the editor
  /// as one write when its note's controller takes it over ([takeOver]).
  void _write(String body, Map<String, Object?> mindMap) {
    final s = _editorState;
    final meaning = _meaning(mindMap);
    final viewChanged = !viewStateEquals(meaning, _meaning(s.mindMap));
    final base = s.baseMindMap;
    final view = viewStateEquals(meaning, _meaning(base)) ? base : mindMap;
    final held = _held;
    if (held != null) {
      _held = held.copyWith(
        contentMd: body,
        mindMap: viewChanged ? (view,) : null,
      );
      return;
    }
    final editor = _editor;
    _writing = true;
    try {
      if (body != s.contentMd) editor.onContentChanged(body);
      if (viewChanged) editor.onViewStateChanged(view);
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

  /// Removes the empty new node of [session] from the editor's body (R28):
  /// Delete, or DeleteKeepChildren for a new parent so its children stay.
  /// Nothing when the node is gone, has text, or (not a new parent) has
  /// children.
  void _removeNew(_Session session) {
    final at = session.livePath;
    if (at == null) return;
    final node = _nodeAt(session.liveDoc, at);
    if (!_removable(node, session.newParent)) return;
    final remove = session.newParent ? DeleteKeepChildren(at) : Delete(at);
    if (_pendingExternal) {
      final edit = applyMindMapCommand(
        session.liveDoc,
        MindMapViewState.fromJson(_editorState.mindMap),
        remove,
      );
      if (edit.changed) _write(edit.body, edit.viewState.toJson());
      return;
    }
    final edit = applyMindMapCommand(_doc, _view, remove);
    if (edit.changed) _writeThrough(edit.body, edit.viewState.toJson());
  }

  /// Removes the [_orphan] now that the editor shows this note again (R28):
  /// no undo step, the selection kept by text path.
  void _removeOrphan() {
    _orphanScheduled = false;
    final orphan = _orphan;
    if (orphan == null || !mounted || _session != null || !_shown) return;
    if (!_mayWrite()) return;
    _orphan = null;
    final at = _carry(orphan.doc, orphan.path, _doc);
    if (at == null || !_removable(_nodeAt(_doc, at), orphan.newParent)) {
      return;
    }
    final keep = _textPath(_selection);
    final remove = orphan.newParent ? DeleteKeepChildren(at) : Delete(at);
    final edit = applyMindMapCommand(_doc, _view, remove);
    if (!edit.changed) return;
    _writeThrough(edit.body, edit.viewState.toJson());
    _selection = _indexPath(keep);
    _emit();
  }

  /// How index paths of the document shown before [session] ends carry
  /// over to the document after it (R27, R28): unchanged after a plain end;
  /// shifted round the new node an end removes, which itself maps to null;
  /// node by node when a change from elsewhere is applied at the end.
  _Remap _remapAcross(_Session session) {
    final shown = _doc;
    final at = session.path;
    final removes = session.removesNode && _shown;
    final parent = at.sublist(0, at.length - 1);
    final r = at.last;
    final lifted = session.newParent
        ? (_nodeAt(shown, at)?.children.length ?? 0)
        : 0;
    // A sibling slot under the new node's parent, counted while the node
    // was still there, shifts round its removal.
    int slot(List<int> of, int index) {
      if (removes && _samePath(of, parent) && index > r) {
        return index + lifted - 1;
      }
      return index;
    }

    if (_pendingExternal) {
      final livePath = session.livePath;
      return (
        path: (p) {
          if (_samePath(p, at)) return removes ? null : livePath;
          if (removes && session.newParent && _isUnder(p, at)) {
            final texts = _nodeAt(shown, p)?.textPath;
            if (texts == null) return null;
            final lifted = [...texts]..removeAt(at.length - 1);
            return _doc.nodeAtTextPath(lifted)?.indexPath;
          }
          return _carry(shown, p, _doc);
        },
        slot: slot,
      );
    }
    if (!removes) return (path: (p) => p, slot: slot);
    return (
      path: (p) {
        if (_samePath(p, at)) return null;
        if (_isUnder(p, at)) {
          if (!session.newParent) return null;
          return [...parent, r + p[at.length], ...p.sublist(at.length + 1)];
        }
        if (p.length > parent.length &&
            _isUnder(p, parent) &&
            p[parent.length] > r) {
          return [
            ...parent,
            p[parent.length] + lifted - 1,
            ...p.sublist(parent.length + 1),
          ];
        }
        return p;
      },
      slot: slot,
    );
  }

  // ---- following the editor ----

  void _onEditor(EditorStateValue next) {
    // A map not yet created follows no note the editor shows (#361).
    if (_writing || !mounted || _held != null) return;
    final rose = next.externalRevision != _seenRevision;
    _seenRevision = next.externalRevision;
    if (!_shown) return;
    final known = _known;
    if (known == null) {
      _follow(next);
      return;
    }
    if (rose || _pendingExternal || !known.matches(next)) {
      final session = _session;
      if (session != null) {
        _pendingExternal = true;
        _track(session, next);
        return;
      }
      _applyExternal(next, textPath: _textPath(_selection));
    }
    if (_orphan != null && !_orphanScheduled) {
      _orphanScheduled = true;
      scheduleMicrotask(_removeOrphan);
    }
  }

  /// Follows the edited node into the editor's body [s] holds now (R53).
  void _track(_Session session, EditorStateValue s) {
    final live = MindMapDocument.parse(s.title, s.contentMd);
    final at = session.livePath;
    session.livePath = at == null ? null : _carry(session.liveDoc, at, live);
    session.liveDoc = live;
  }

  /// The editor shows this note for the first time: show it.
  void _follow(EditorStateValue s) {
    _adopt(s);
    _emit();
  }

  /// A change this device did not make (another device, an agent, Text
  /// view, a reload on arrival): re-parse, select the node at [path], else
  /// the one at [textPath], where it still exists, and clear the history
  /// (R50, R53, L22).
  void _applyExternal(
    EditorStateValue s, {
    List<String>? textPath,
    List<int>? path,
  }) {
    _pendingExternal = false;
    _adopt(s);
    _selection = path == null ? _indexPath(textPath) : _validPath(path);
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
    final selection = _selection;
    // A multi-selection names nodes of the document it was made on, and
    // holds the node the keys act on; an edit shows one node.
    if (_multi.isNotEmpty &&
        (!identical(_multiDoc, _doc) ||
            session != null ||
            selection == null ||
            !_multi.any((p) => _samePath(p, selection)))) {
      _multi = const [];
    }
    if (_multi.isEmpty) _multiDoc = null;
    state = MindMapControllerState(
      doc: _doc,
      viewState: _view,
      selection: _selection,
      multiSelection: _multi,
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
      refusalSeq: _refusalSeq,
    );
  }
}

/// Index paths in body (pre-)order: an ancestor before its descendants,
/// an earlier sibling's branch before a later one.
int _compareBodyOrder(List<int> a, List<int> b) {
  for (var i = 0; i < a.length && i < b.length; i++) {
    if (a[i] != b[i]) return a[i].compareTo(b[i]);
  }
  return a.length.compareTo(b.length);
}

/// Whether [ancestor] is a strict ancestor of [path].
bool _isAncestor(List<int> ancestor, List<int> path) {
  if (ancestor.length >= path.length) return false;
  for (var i = 0; i < ancestor.length; i++) {
    if (ancestor[i] != path[i]) return false;
  }
  return true;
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

bool _samePath<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Whether [path] is [prefix] or a path below it.
bool _isUnder(List<int> path, List<int> prefix) =>
    path.length >= prefix.length &&
    _samePath(path.sublist(0, prefix.length), prefix);

/// Whether [node] is a new node an edit end may remove (R28): empty text,
/// and no children unless it is a new parent (whose children stay).
bool _removable(MindMapNode? node, bool newParent) =>
    node != null && node.text.isEmpty && (newParent || node.children.isEmpty);

/// The index path in [to] of the node at [path] in [from], or null when it
/// is gone: the same path when the node there has the same text path; else
/// the node with its text path; else (it or an ancestor renamed) the same
/// index under its carried parent when that parent kept its child count,
/// or the first child there with the same text. Neither fallback takes a
/// node whose text path names another node of [from]: that node is still
/// there, so it is not the one carried.
List<int>? _carry(MindMapDocument from, List<int> path, MindMapDocument to) {
  final node = _nodeAt(from, path);
  if (node == null) return null;
  if (path.isEmpty) return const [];
  final same = _nodeAt(to, path);
  if (same != null && _samePath(same.textPath, node.textPath)) return path;
  final byText = to.nodeAtTextPath(node.textPath);
  if (byText != null) return byText.indexPath;
  final parentPath = path.sublist(0, path.length - 1);
  final parentTo = _carry(from, parentPath, to);
  if (parentTo == null) return null;
  final was = _nodeAt(from, parentPath)!.children;
  final now = _nodeAt(to, parentTo)!.children;
  bool other(MindMapNode candidate) {
    final there = from.nodeAtTextPath(candidate.textPath);
    return there != null && !_samePath(there.indexPath, path);
  }

  if (now.length == was.length && !other(now[path.last])) {
    return [...parentTo, path.last];
  }
  for (var k = 0; k < now.length; k++) {
    if (now[k].text == node.text && !other(now[k])) return [...parentTo, k];
  }
  return null;
}

/// [command] with its paths carried by [remap]; null when one is gone.
MindMapCommand? _carryCommand(MindMapCommand command, _Remap remap) {
  T? on<T>(List<int> path, T Function(List<int>) make) {
    final p = remap.path(path);
    return p == null ? null : make(p);
  }

  return switch (command) {
    SetText(:final path, :final text) => on(path, (p) => SetText(p, text)),
    AddChild(:final path) => on(path, AddChild.new),
    AddSiblingBelow(:final path) => on(path, AddSiblingBelow.new),
    AddSiblingAbove(:final path) => on(path, AddSiblingAbove.new),
    AddMainBranch() => command,
    AddParent(:final path) => on(path, AddParent.new),
    Delete(:final path) => on(path, Delete.new),
    DeleteKeepChildren(:final path) => on(path, DeleteKeepChildren.new),
    MoveUp(:final path) => on(path, MoveUp.new),
    MoveDown(:final path) => on(path, MoveDown.new),
    Indent(:final path) => on(path, Indent.new),
    Outdent(:final path) => on(path, Outdent.new),
    SetSide(:final path, :final side) => on(path, (p) => SetSide(p, side)),
    MoveInto(:final path, :final target) => on<MindMapCommand?>(
      path,
      (p) => on(target, (t) => MoveInto(p, t)),
    ),
    MoveTo(:final path, :final parent, :final index, :final side) =>
      on<MindMapCommand?>(
        path,
        (p) => on(
          parent,
          (q) => MoveTo(p, q, remap.slot(parent, index), side: side),
        ),
      ),
    ToggleFold(:final path) => on(path, ToggleFold.new),
    FoldSiblings(:final path) => on(path, FoldSiblings.new),
    SetLayout() => command,
    ToggleTask(:final path) => on(path, ToggleTask.new),
    ToggleDone(:final path) => on(path, ToggleDone.new),
    Link(:final path, :final title) => on(path, (p) => Link(p, title)),
    TurnIntoNote(:final path, :final title) => on(
      path,
      (p) => TurnIntoNote(p, title),
    ),
  };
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
