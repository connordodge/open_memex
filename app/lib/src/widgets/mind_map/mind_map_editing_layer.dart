// Keyboard-first editing on the desktop Map view (Spec #349 R7, R14,
// R26-R32, R36, R43, R47, R48, TD13; rulings D11, D13, D14, D15; WI #360):
// the layer A5's `mind_map_view.dart` mounts over its node boxes. It is the
// target of the key map (`mind_map_key_map.dart`), which wraps the view's
// focus node: its keys act while a node is selected and none is edited. It
// shows the edit field, the right-click node menu, the "+" handle and the
// key-hint strip.
//
// The central node's text is the note title: editing it renames the note
// through `renameOpenNote` (D15), with a refusal shown under it (D3-02).
// Other nodes edit through A4's controller (`startEdit`, `updateEditText`,
// `endEdit`).

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../mind_map/mind_map_document.dart';
import '../../mind_map/mind_map_edits.dart';
import '../../mind_map/mind_map_layout.dart';
import '../../mind_map/mind_map_navigation.dart';
import '../../mind_map/mind_map_paint.dart';
import '../../mind_map/mind_map_view_state.dart';
import '../../state/mind_map_controller.dart';
import '../../state/mind_map_links.dart';
import '../../state/mind_map_support.dart';
import '../../state/mind_map_view_providers.dart';
import '../../state/new_mind_map.dart';
import '../../state/note_rename.dart';
import '../../state/settings.dart';
import '../../state/tabs_state.dart' show VirtualMindMapTab;
import '../../state/vault_access_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import 'mind_map_add_handle.dart';
import 'mind_map_edit_field.dart';
import 'mind_map_key_hints.dart';
import 'mind_map_key_map.dart';
import 'mind_map_node_chips.dart';
import 'mind_map_node_menu.dart';

/// The editing layer of the Map view of note [noteId]: [layout] as drawn
/// under [viewport]. The [MindMapKeyMap] around [focusNode], the view's
/// focus node, hands it the map's keys while that node has the focus.
/// [onLink] and [onTurnIntoNote] are #362's hooks: when not given, those
/// the map's `MindMapLinksLayer` sets in [mindMapLinkHooksProvider]
/// (Link…, ⌘L and Turn into note stay off while neither is there).
class MindMapEditingLayer extends ConsumerStatefulWidget {
  const MindMapEditingLayer({
    super.key,
    required this.noteId,
    required this.layout,
    required this.viewport,
    required this.focusNode,
    this.onLink,
    this.onTurnIntoNote,
  });

  final String noteId;
  final MindMapLayout layout;
  final MindMapViewport viewport;
  final FocusNode focusNode;
  final void Function(List<int> path)? onLink;
  final void Function(List<int> path)? onTurnIntoNote;

  @override
  ConsumerState<MindMapEditingLayer> createState() =>
      _MindMapEditingLayerState();
}

/// The hint under a new map's central node while its title is typed
/// (D3-01).
const kNewMindMapHint =
    'type the idea · return saves · tab adds the first branch';

/// Renaming the note through the central node (R14).
class _CentralEdit {
  _CentralEdit({required this.id, required this.title, required this.text});

  /// The field's session: a new one remounts the field, which takes the
  /// focus.
  int id;

  /// The title before the edit, put back by Esc while a refusal shows.
  final String title;
  String text;
  String? error;
  bool renaming = false;

  /// The field lost the focus (a click elsewhere) while the rename was
  /// sent: on success the click's selection stays, on a refusal the field
  /// takes the focus back.
  bool blurred = false;

  /// A refusal came while the click that took the focus was still down:
  /// the field takes the focus back when it ends.
  bool refocusOnUp = false;
}

class _MindMapEditingLayerState extends ConsumerState<MindMapEditingLayer>
    implements MindMapKeyTarget {
  /// Counts edit sessions: each gets its own field (and key).
  int _session = 0;
  _CentralEdit? _central;

  /// The node menu: it acts on the selected node (the one right-clicked,
  /// followed through changes while it shows).
  final _menu = OverlayPortalController();
  Offset _menuAt = Offset.zero;

  /// Double-click: the node a click just ended on (for the double-click
  /// timeout), and the node a second press went down on.
  String? _armed;
  Timer? _armTimer;
  String? _second;
  bool _primaryDown = false;

  MindMapMeasurer? _measurer;

  /// The controller at the last build (for [dispose], where `ref` is gone).
  MindMapController? _builtMap;
  bool _editingAtBuild = false;

  /// The provider container (for [dispose], where the context is gone).
  ProviderContainer? _container;

  /// Stops the key map above handing its keys to this layer.
  VoidCallback? _unregisterKeys;

  /// The messenger of the new map's create (for a create sent as the view
  /// goes).
  ScaffoldMessengerState? _messenger;

  String get _noteId => widget.noteId;

  /// A new map not yet created (#361): its central title creates the note.
  bool get _isNew => VirtualMindMapTab.isVirtualId(_noteId);
  MindMapController get _map =>
      ref.read(mindMapControllerProvider(_noteId).notifier);
  MindMapControllerState get _ms =>
      ref.read(mindMapControllerProvider(_noteId));
  MindMapViewportController get _viewport =>
      ref.read(mindMapViewportProvider(_noteId).notifier);

  @override
  void initState() {
    super.initState();
    ref.listenManual<MindMapControllerState>(
      mindMapControllerProvider(_noteId),
      (previous, next) {
        final was = previous?.editing;
        final now = next.editing;
        if (now != null &&
            (was == null ||
                !_samePath(was.path, now.path) ||
                was.isNew != now.isNew)) {
          _session++;
        }
      },
    );
    // A new map opens with its central node in edit mode (R20, D3-01).
    if (_isNew) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openNew());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _unregisterKeys?.call();
    _unregisterKeys = MindMapKeyMap.register(context, this);
    _measurer = mindMapTextMeasurer(
      MindMapMetrics.desktop,
      textScaler: MediaQuery.textScalerOf(context),
    );
    _container = ProviderScope.containerOf(context, listen: false);
    _messenger = ScaffoldMessenger.maybeOf(context);
  }

  @override
  void dispose() {
    _unregisterKeys?.call();
    _unregisterKeys = null;
    _armTimer?.cancel();
    // A rename typed but not committed when the view goes (Text view, a tab
    // switch) is sent, as a click elsewhere would (the field goes without
    // losing the focus first), after this frame as below. After a tab
    // switch the editor holds another note: the server's copy is renamed
    // once the leaving's save has landed, as the phone does.
    final central = _central;
    final container = _container;
    final noteId = _noteId;
    if (central != null &&
        container != null &&
        !central.renaming &&
        central.error == null) {
      final title = central.text.trim();
      if (title.isNotEmpty && title != central.title) {
        // A new map's typed title creates it as the tab is left (R21).
        final messenger = _messenger;
        scheduleMicrotask(
          () => unawaited(
            _isNew
                ? commitNewMindMap(
                    container,
                    noteId,
                    title,
                    messenger: messenger,
                  )
                : renameOpenNote(container, noteId, title, readIfLeft: true),
          ),
        );
      }
    }
    // An edit open when the view goes (Text view, another tab) ends, after
    // this frame: the controller's listeners must not run mid-unmount.
    final map = _builtMap;
    if (map != null && map.mounted && _editingAtBuild) {
      scheduleMicrotask(() {
        if (map.mounted) map.endEdit();
      });
    }
    super.dispose();
  }

  // ------------------------------------------------------------- helpers

  static String _key(List<int> path) => path.isEmpty ? 'c' : path.join('.');

  static bool _samePath(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static MindMapNode? _nodeAt(MindMapDocument doc, List<int> path) {
    var node = doc.central;
    for (final i in path) {
      if (i < 0 || i >= node.children.length) return null;
      node = node.children[i];
    }
    return node;
  }

  bool get _canWrite => ref.read(vaultAccessProvider)?.canWrite == true;

  /// #362's handlers: the ones given, else the links layer's.
  void Function(List<int> path)? get _onLink =>
      widget.onLink ?? ref.read(mindMapLinkHooksProvider(_noteId)).onLink;
  void Function(List<int> path)? get _onTurnIntoNote =>
      widget.onTurnIntoNote ??
      ref.read(mindMapLinkHooksProvider(_noteId)).onTurnIntoNote;

  /// The app settings, or null in a host that has none (a bare host).
  AppSettings? _settings({bool watch = false}) {
    try {
      return watch ? ref.watch(settingsProvider) : ref.read(settingsProvider);
    } on Object {
      return null;
    }
  }

  /// Counts a node-adding Tab or Return toward hiding the key-hint strip
  /// for good (R32): hidden once both reach [kMindMapHintUses].
  void _countHint({required bool tab}) {
    final s = _settings();
    if (s == null) return;
    final settings = ref.read(settingsProvider.notifier);
    var tabs = s.mindMapHintTabs;
    var returns = s.mindMapHintReturns;
    if (tab) {
      if (tabs >= kMindMapHintUses) return;
      tabs++;
      unawaited(settings.setMindMapHintTabs(tabs));
    } else {
      if (returns >= kMindMapHintUses) return;
      returns++;
      unawaited(settings.setMindMapHintReturns(returns));
    }
    if (tabs >= kMindMapHintUses && returns >= kMindMapHintUses) {
      unawaited(settings.setMindMapKeyHintsHidden(true));
    }
  }

  void _toggleHints() {
    final s = _settings();
    if (s == null) return;
    unawaited(
      ref
          .read(settingsProvider.notifier)
          .setMindMapKeyHintsHidden(!s.mindMapKeyHintsHidden),
    );
  }

  /// Runs an add command; [tab] / [returned] count it toward the key
  /// hints when it added a node. Whether a node was added.
  bool _add(MindMapCommand command, {bool tab = false, bool returned = false}) {
    _map.run(command);
    final editing = _ms.editing;
    final added = editing != null && editing.isNew;
    if (added && (tab || returned)) _countHint(tab: tab);
    if (!added) widget.focusNode.requestFocus();
    return added;
  }

  void _focusMap() => widget.focusNode.requestFocus();

  // ---------------------------------------------------------------- keys

  /// The node the map's keys act on: the selected one, while the map's
  /// focus node itself has the focus and no node (nor the central title) is
  /// edited; else null, and every key goes on (D13): keys typed into the
  /// edit field reach the field's own keys and the host's ⌘1/⌘2.
  List<int>? get _keyNode {
    if (!widget.focusNode.hasPrimaryFocus || _central != null) return null;
    final ms = _ms;
    return ms.editing == null ? ms.selection : null;
  }

  @override
  bool canAct(MindMapKeyAction action) {
    if (action == MindMapKeyAction.closeMenu) return _menu.isShowing;
    if (action == MindMapKeyAction.link && _onLink == null) return false;
    return _keyNode != null;
  }

  @override
  void act(MindMapKeyAction action) {
    if (action == MindMapKeyAction.closeMenu) {
      _closeMenu();
      return;
    }
    final path = _keyNode;
    if (path == null) return;
    _perform(action, path);
    _closeMenu();
  }

  @override
  bool type(String character) {
    final path = _keyNode;
    if (path == null || !_type(path, character)) return false;
    _closeMenu();
    return true;
  }

  /// Runs key [action] on the selected node at [path].
  void _perform(MindMapKeyAction action, List<int> path) {
    final central = path.isEmpty;
    // Delete on a multi-selection deletes every selected node, one step.
    final many = _ms.multiSelection;
    if (action == MindMapKeyAction.delete && many.length > 1) {
      _map.deleteMany(many);
      return;
    }
    switch (action) {
      case MindMapKeyAction.addSiblingBelow:
        if (!central) _add(AddSiblingBelow(path), returned: true);
      case MindMapKeyAction.addSiblingAbove:
        if (!central) _add(AddSiblingAbove(path));
      case MindMapKeyAction.addMainBranch:
        _add(const AddMainBranch());
      case MindMapKeyAction.addChild:
        _addChild(path, tab: true);
      case MindMapKeyAction.addParent:
        if (!central) _add(AddParent(path));
      case MindMapKeyAction.delete:
        if (!central) _map.run(Delete(path));
      case MindMapKeyAction.deleteKeepChildren:
        if (!central) _map.run(DeleteKeepChildren(path));
      case MindMapKeyAction.up:
        _move(path, MindMapDirection.up);
      case MindMapKeyAction.down:
        _move(path, MindMapDirection.down);
      case MindMapKeyAction.left:
        _move(path, MindMapDirection.left);
      case MindMapKeyAction.right:
        _move(path, MindMapDirection.right);
      case MindMapKeyAction.edit:
        _startEdit(path);
      case MindMapKeyAction.fold:
        _fold(path);
      case MindMapKeyAction.foldSiblings:
        if (!central) _map.run(FoldSiblings(path));
      case MindMapKeyAction.moveUp:
        if (!central) _map.run(MoveUp(path));
      case MindMapKeyAction.moveDown:
        if (!central) _map.run(MoveDown(path));
      case MindMapKeyAction.moveRight:
        _shift(path, right: true);
      case MindMapKeyAction.moveLeft:
        _shift(path, right: false);
      case MindMapKeyAction.zoomToFit:
        _viewport.zoomToFit();
      case MindMapKeyAction.centre:
        _viewport.centreOn(path);
      case MindMapKeyAction.actualSize:
        _viewport.actualSize();
      case MindMapKeyAction.zoomIn:
        _viewport.zoomIn();
      case MindMapKeyAction.zoomOut:
        _viewport.zoomOut();
      case MindMapKeyAction.toggleTask:
        if (!central) _map.run(ToggleTask(path));
      case MindMapKeyAction.toggleDone:
        if (!central) _map.run(ToggleDone(path));
      case MindMapKeyAction.undo:
        _map.undo();
      case MindMapKeyAction.redo:
        _map.redo();
      case MindMapKeyAction.toggleHints:
        _toggleHints();
      case MindMapKeyAction.link:
        if (!central) _onLink?.call(path);
      case MindMapKeyAction.closeMenu:
        _closeMenu();
    }
  }

  /// Tab, the "+" handle and the menu's Add child: a last child in edit
  /// mode; on the central node a last main branch.
  void _addChild(List<int> path, {bool tab = false}) {
    _add(path.isEmpty ? const AddMainBranch() : AddChild(path), tab: tab);
  }

  /// ⌥. and the menu's Fold: folds or unfolds the node; on the central
  /// node that hides or shows every main branch (R29). A leaf does nothing.
  void _fold(List<int> path) => _map.run(ToggleFold(path));

  /// An arrow: selects the neighbour (R29) and keeps it in view (R37).
  void _move(List<int> path, MindMapDirection direction) {
    final to = neighbour(widget.layout, path, direction);
    if (to == null) return;
    _map.select(to);
    final card = widget.layout.nodes[_key(to)];
    if (card != null) _viewport.keepInView(card.rect);
  }

  /// ⌘→ / ⌘←: indent with the arrow pointing outward, outdent with the
  /// other, mirrored on the left side; on a main branch the arrow pointing
  /// across the central node switches its side, never in Right layout
  /// (R29, R36).
  void _shift(List<int> path, {required bool right}) {
    if (path.isEmpty) return;
    final side = widget.layout.nodes[_key(path)]?.side ?? MindMapSide.right;
    final outward = right == (side == MindMapSide.right);
    if (outward) {
      _map.run(Indent(path));
    } else if (path.length > 1) {
      _map.run(Outdent(path));
    } else if (_ms.viewState.layout != MindMapLayoutStyle.right) {
      _map.run(
        SetSide(
          path,
          side == MindMapSide.right ? MindMapSide.left : MindMapSide.right,
        ),
      );
    }
  }

  /// A printable character on the selected node: starts editing it with
  /// [character] as its text (R26, L21). Whether an edit started.
  bool _type(List<int> path, String character) {
    if (path.isEmpty) return _startCentral(text: character);
    _map.startEdit(replaceWith: character);
    return _ms.editing != null;
  }

  /// ⌘Return, a double-click, the menu's Edit: edits node [path].
  void _startEdit(List<int> path) {
    if (path.isEmpty) {
      _startCentral();
      return;
    }
    _map.select(path);
    _map.startEdit();
  }

  // ------------------------------------------------------ the edit field

  void _onNodeEnd(int session, MindMapEditEnd end) {
    final editing = _ms.editing;
    if (editing == null || session != _session) return;
    switch (end) {
      case MindMapEditEnd.returned:
      case MindMapEditEnd.escaped:
        _map.endEdit();
        _focusMap();
      case MindMapEditEnd.tabbed:
        _add(AddChild(editing.path), tab: true);
      case MindMapEditEnd.blurred:
        // A click elsewhere: the edit ends and what was clicked stays
        // selected.
        final ms = _ms;
        final clicked = ms.selection;
        final node = clicked == null || _samePath(clicked, editing.path)
            ? null
            : _nodeAt(ms.doc, clicked);
        if (node == null) {
          _map.endEdit();
          if (clicked == null) _map.clearSelection();
        } else {
          final path = _endEditAt(node);
          if (path == null) {
            _map.clearSelection();
          } else {
            _map.select(path);
          }
        }
    }
  }

  // ------------------------------------------------ renaming the central

  /// Starts renaming the note through the central node, the field holding
  /// [text] (the title by default). Whether it started.
  bool _startCentral({String? text}) {
    // As every map write (R54, R55): never on a read-only vault or one
    // whose server keeps no mind maps.
    if (_central != null || !_canWrite || !ref.read(mindMapSupportProvider)) {
      return false;
    }
    final title = _ms.doc.central.text;
    // No ring or lift while the central node is edited (pack 360).
    _map.clearSelection();
    setState(() {
      _central = _CentralEdit(
        // A new map has no title yet: any typed one creates it.
        id: ++_session,
        title: _isNew ? '' : title,
        text: text ?? title,
      );
    });
    return true;
  }

  /// Opens a new map's central node in edit mode (R20, D3-01) with the
  /// title last committed and its refusal, if any, unless a create is in
  /// flight; [force] ends a node edit open meanwhile (a refused create that
  /// a Tab sent).
  void _openNew({bool force = false}) {
    final container = _container;
    if (!mounted || container == null || _central != null) return;
    if (!_canWrite || !ref.read(mindMapSupportProvider)) return;
    final draft = newMindMapDraft(container, _noteId);
    if (draft.busy) return;
    if (_ms.editing != null) {
      if (!force) return;
      _map.endEdit();
    }
    _map.clearSelection();
    setState(() {
      _central = _CentralEdit(id: ++_session, title: '', text: draft.title)
        ..error = draft.error;
    });
  }

  /// A new map's title ended (#361; R20-R22, R54, R55, TD7). A non-empty
  /// title creates the note. Return waits for the create, the field showing
  /// the title. Tab ends the title at once and starts the first branch,
  /// whose edits the map holds for the note. A refusal shows under the
  /// central node, back in edit mode; Esc then discards the map. An empty
  /// title creates nothing: Return and Tab keep editing.
  Future<void> _onNewEnd(
    _CentralEdit edit,
    MindMapEditEnd end,
    String title,
  ) async {
    final container = _container;
    if (container == null) return;
    final blurred = end == MindMapEditEnd.blurred;
    if (edit.error != null && (end == MindMapEditEnd.escaped || blurred)) {
      // A click elsewhere leaves the refusal showing.
      if (!blurred) discardNewMindMap(container, _noteId);
      return;
    }
    if (title.isEmpty) {
      if (end == MindMapEditEnd.escaped || blurred) {
        _closeCentral(reselect: !blurred);
      }
      return;
    }
    if (end == MindMapEditEnd.tabbed) {
      _map.setNewTitle(title);
      _closeCentral(reselect: true);
      _addChild(const [], tab: true);
      final outcome = await commitNewMindMap(
        container,
        _noteId,
        title,
        messenger: _messenger,
      );
      if (outcome == NewMindMapOutcome.refused ||
          outcome == NewMindMapOutcome.kept) {
        _openNew(force: true);
      }
      return;
    }
    setState(() {
      edit
        ..renaming = true
        ..blurred = blurred;
    });
    final outcome = await commitNewMindMap(
      container,
      _noteId,
      title,
      messenger: _messenger,
      selectCentral: !blurred,
    );
    // Created: the note's own view takes the tab over.
    if (!mounted ||
        !identical(_central, edit) ||
        outcome == NewMindMapOutcome.created) {
      return;
    }
    final refocus = edit.blurred;
    setState(() {
      edit
        ..renaming = false
        ..error = newMindMapDraft(container, _noteId).error
        ..blurred = false;
    });
    if (refocus) _refocusCentral(edit);
  }

  void _onCentralChanged(String text) {
    final edit = _central;
    if (edit == null) return;
    setState(() {
      edit
        ..text = text
        ..error = null;
    });
    // A new map's card follows its title as it is typed, and the map
    // re-centres (FA2); nothing is saved until the title commits.
    if (_isNew) _map.setNewTitle(text.trim());
  }

  /// Commits the central title (R14): a changed title renames the note
  /// (Tab then adds a main branch); an empty or unchanged one, or Esc while
  /// a refusal shows, puts the title back and sends nothing.
  ///
  /// A refusal shows under the field, which stays in edit mode (D3-02):
  /// when the field lost the focus to a click elsewhere, it takes the focus
  /// back and the clicked node is no longer selected.
  Future<void> _onCentralEnd(int session, MindMapEditEnd end) async {
    final edit = _central;
    if (edit == null || edit.id != session) return;
    final blurred = end == MindMapEditEnd.blurred;
    if (edit.renaming) {
      // A click elsewhere while the rename is sent: it wins once it lands.
      if (blurred) edit.blurred = true;
      return;
    }
    final title = edit.text.trim();
    if (_isNew) {
      await _onNewEnd(edit, end, title);
      return;
    }
    final restore =
        title.isEmpty ||
        title == edit.title ||
        ((end == MindMapEditEnd.escaped || blurred) && edit.error != null);
    if (!restore) {
      setState(() {
        edit
          ..renaming = true
          ..blurred = blurred;
      });
      final error = await renameOpenNote(
        ProviderScope.containerOf(context, listen: false),
        _noteId,
        title,
      );
      if (!mounted || !identical(_central, edit)) return;
      if (error != null) {
        final refocus = edit.blurred;
        setState(() {
          edit
            ..renaming = false
            ..error = error
            ..blurred = false;
        });
        if (refocus) {
          // The click that took the focus selects its node when it ends:
          // the field takes the focus back after that.
          if (_primaryDown) {
            edit.refocusOnUp = true;
          } else {
            _refocusCentral(edit);
          }
        }
        return;
      }
    }
    final left = blurred || edit.blurred;
    _closeCentral(reselect: !left);
    if (end == MindMapEditEnd.tabbed && !left) {
      _addChild(const [], tab: true);
    }
  }

  /// Puts the focus back in the central field (a new session remounts it,
  /// and it takes the focus); no node stays selected.
  void _refocusCentral(_CentralEdit edit) {
    if (!identical(_central, edit)) return;
    setState(() {
      edit
        ..refocusOnUp = false
        ..id = ++_session;
    });
    _map.clearSelection();
  }

  void _closeCentral({required bool reselect}) {
    setState(() => _central = null);
    if (!reselect) return;
    _map.select(const []);
    _focusMap();
  }

  // ------------------------------------------------------------- pointer

  /// The node whose card is at map-area point [p], topmost first.
  MindMapNodeLayout? _hit(Offset p) {
    final vp = widget.viewport;
    MindMapNodeLayout? hit;
    for (final card in widget.layout.nodes.values) {
      if (vp.toView(card.rect).contains(p)) hit = card;
    }
    return hit;
  }

  void _onPointerDown(PointerDownEvent event) {
    final card = _hit(event.localPosition);
    if (event.buttons & kSecondaryButton != 0) {
      _primaryDown = false;
      if (card != null) _openMenu(card.node, event.position);
      return;
    }
    // A press on a link chip or task box is theirs (D14, #362): it counts
    // toward no double-click.
    final measurer = _measurer;
    if (card != null &&
        measurer != null &&
        mindMapNodeChipsTakePress(
          card,
          widget.viewport.toMap(event.localPosition),
          widget.layout.metrics,
          measurer,
        )) {
      _primaryDown = false;
      _second = null;
      _disarm();
      return;
    }
    _primaryDown = event.buttons & kPrimaryButton != 0;
    _second = card != null && card.key == _armed ? card.key : null;
  }

  void _onPointerUp(PointerUpEvent event) {
    if (!_primaryDown) return;
    _primaryDown = false;
    final central = _central;
    if (central != null && central.refocusOnUp) {
      // After the click's own tap has selected its node.
      scheduleMicrotask(() {
        if (mounted) _refocusCentral(central);
      });
    }
    final card = _hit(event.localPosition);
    final second = _second;
    _second = null;
    if (card != null && second == card.key) {
      _disarm();
      final node = card.node;
      // After the node box's own tap has selected it and focused the map.
      scheduleMicrotask(() {
        if (!mounted) return;
        _editAt(node);
      });
      return;
    }
    if (card == null) {
      _disarm();
      return;
    }
    _armTimer?.cancel();
    _armed = card.key;
    _armTimer = Timer(kDoubleTapTimeout, _disarm);
  }

  void _disarm() {
    _armTimer?.cancel();
    _armTimer = null;
    _armed = null;
  }

  /// A double-click on [node] (as last drawn): edits it (D14).
  void _editAt(MindMapNode node) {
    if (_central != null) return;
    final path = _endEditAt(node);
    if (path != null) _startEdit(path);
  }

  /// Ends an open node edit, then gives the index path [node], a node of
  /// the map as last drawn, has now; null when it is gone. Ending the edit
  /// of a new node still empty removes that node (a new parent's children
  /// take its place), which moves the nodes after it: [node]'s path is
  /// carried by that removal (sibling texts may repeat, R17, so not found
  /// again by text). Only when a change from elsewhere applied at the end
  /// leaves another node there is [node] found by its text path.
  List<int>? _endEditAt(MindMapNode node) {
    final editing = _ms.editing;
    if (editing == null) return node.indexPath;
    final before = _ms.doc;
    final edited = _nodeAt(before, editing.path);
    _map.endEdit();
    final doc = _ms.doc;
    if (identical(doc, before)) return node.indexPath;
    var path = node.indexPath;
    var textPath = node.textPath;
    if (editing.isNew && editing.text.isEmpty && edited != null) {
      final carried = mindMapPathAfterRemoval(
        path,
        editing.path,
        edited.children.length,
      );
      if (carried == null) return null;
      final depth = editing.path.length - 1;
      if (path.length > editing.path.length &&
          _samePath(path.sublist(0, editing.path.length), editing.path)) {
        // Below a removed new parent: its empty text leaves the text path.
        textPath = [...textPath]..removeAt(depth);
      }
      path = carried;
    }
    final there = _nodeAt(doc, path);
    if (there != null && _sameTexts(there.textPath, textPath)) return path;
    return doc.nodeAtTextPath(textPath)?.indexPath;
  }

  static bool _sameTexts(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  // ---------------------------------------------------------------- menu

  /// A right-click on [node] (as last drawn): selects it and opens the
  /// menu on it.
  void _openMenu(MindMapNode node, Offset global) {
    if (_central != null) return;
    final path = _endEditAt(node);
    if (path == null) return;
    _map.select(path);
    _focusMap();
    setState(() => _menuAt = global);
    _menu.show();
  }

  void _closeMenu() {
    if (!_menu.isShowing) return;
    _menu.hide();
  }

  /// Closes the menu, then runs [action] on the node selected now.
  VoidCallback _row(void Function(List<int> path) action) => () {
    _closeMenu();
    final path = _ms.selection;
    if (path != null) action(path);
  };

  Widget _menuOverlay(BuildContext context) {
    final ms = ref.read(mindMapControllerProvider(_noteId));
    final path = ms.selection;
    final node = path == null ? null : _nodeAt(ms.doc, path);
    final box = Overlay.of(context).context.findRenderObject();
    if (path == null || node == null || box is! RenderBox) {
      return const SizedBox.shrink();
    }
    final central = path.isEmpty;
    final card = widget.layout.nodes[_key(path)];
    final canFold = node.children.isNotEmpty;
    final folded = (card?.hiddenCount ?? 0) > 0;
    final bracketed = node.text.contains('[') || node.text.contains(']');
    final onLink = _onLink;
    final onTurn = _onTurnIntoNote;
    // A read-only vault disables every row: each one writes (R54).
    final write = _canWrite;
    final groups = mindMapNodeMenuGroups(
      onAddChild: write ? _row(_addChild) : null,
      onAddSibling: central || !write
          ? null
          : _row((p) => _add(AddSiblingBelow(p))),
      onEdit: write ? _row(_startEdit) : null,
      onFold: canFold && write ? _row(_fold) : null,
      onTask: central || !write ? null : _row((p) => _map.run(ToggleTask(p))),
      onLink: central || !write || onLink == null || bracketed
          ? null
          : _row(onLink),
      // Not on a linked node (A2's no-op), nor on text a link to the new
      // note would not reach: blank, or holding `[ ] | ~`.
      onTurnIntoNote:
          central ||
              !write ||
              onTurn == null ||
              node.links.isNotEmpty ||
              !mindMapLinkableTitle(node.text)
          ? null
          : _row(onTurn),
      onDelete: central || !write ? null : _row((p) => _map.run(Delete(p))),
      folded: folded,
      task: node.task != MindMapTask.none,
    );
    final at = mindMapNodeMenuOrigin(box.globalToLocal(_menuAt), box.size);
    return Stack(
      children: [
        Positioned.fill(
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (_) => _closeMenu(),
          ),
        ),
        Positioned(
          left: at.dx,
          top: at.dy,
          child: RepaintBoundary(child: MindMapNodeMenu(groups: groups)),
        ),
      ],
    );
  }

  // --------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final ms = ref.watch(mindMapControllerProvider(_noteId));
    _builtMap = _map;
    _editingAtBuild = ms.editing != null;
    final hintsHidden = _settings(watch: true)?.mindMapKeyHintsHidden ?? false;
    // A read-only vault shows no "+" handle and no editing hints (R54);
    // the map stays viewable.
    final canWrite = ref.watch(vaultAccessProvider)?.canWrite == true;
    final vp = widget.viewport;
    final layout = widget.layout;
    final children = <Widget>[
      Positioned.fill(
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: _onPointerDown,
          onPointerUp: _onPointerUp,
        ),
      ),
    ];

    final selection = ms.selection;
    final selected = selection == null ? null : layout.nodes[_key(selection)];
    if (selected != null &&
        canWrite &&
        ms.editing == null &&
        _central == null) {
      final shown = vp
          .toView(selected.rect)
          .translate(0, -mindMapSelectedLift * vp.zoom);
      children.add(
        Positioned.fromRect(
          rect: mindMapAddHandleRect(shown, selected.side),
          child: MindMapAddHandle(
            onTap: () => _addChild(selected.node.indexPath),
          ),
        ),
      );
    }

    final editing = ms.editing;
    final edited = editing == null ? null : layout.nodes[_key(editing.path)];
    if (editing != null && edited != null) {
      final metrics = layout.metrics;
      final role = metrics.of(edited.role);
      final task = edited.node.task != MindMapTask.none
          ? metrics.taskIconSize + metrics.taskGap
          : 0.0;
      final session = _session;
      children.add(
        Positioned.fromRect(
          rect: vp.toView(edited.rect),
          child: KeyedSubtree(
            key: const Key('mind-map-edit-field'),
            child: MindMapEditField(
              key: ValueKey(session),
              text: editing.text,
              role: edited.role,
              textInset: role.padX + task,
              radius: role.radius,
              size: edited.rect.size,
              onChanged: _map.updateEditText,
              onEnd: (end) => _onNodeEnd(session, end),
            ),
          ),
        ),
      );
    }

    final central = _central;
    final card = layout.nodes['c'];
    if (central != null && card != null) {
      final metrics = layout.metrics.central;
      final measured =
          _measurer?.measure(central.text, MindMapRole.central).width ?? 0;
      // A new map's card already follows its typed title (FA2).
      final width = _isNew
          ? card.rect.width
          : math.max(card.rect.width, measured + 2 * metrics.padX + 2);
      final rect = Rect.fromCenter(
        center: card.rect.center,
        width: width,
        height: card.rect.height,
      );
      final shown = vp.toView(rect);
      children.add(
        Positioned.fromRect(
          rect: shown,
          child: KeyedSubtree(
            key: const Key('mind-map-edit-field'),
            child: MindMapEditField(
              key: ValueKey(central.id),
              text: central.text,
              role: MindMapRole.central,
              textInset: metrics.padX,
              radius: metrics.radius,
              size: rect.size,
              central: true,
              error: central.error != null,
              placeholder: _isNew
                  ? mindMapPlaceholder(MindMapRole.central)
                  : null,
              onChanged: _onCentralChanged,
              onEnd: (end) => unawaited(_onCentralEnd(central.id, end)),
            ),
          ),
        ),
      );
      final error = central.error;
      if (error != null) {
        const half = 300.0;
        children.add(
          Positioned(
            left: shown.center.dx - half,
            width: 2 * half,
            top: shown.bottom + 12,
            child: IgnorePointer(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  MindMapRenameError(
                    message: error,
                    // A new map has no title to put back: Esc discards it.
                    previousTitle: _isNew ? null : central.title,
                  ),
                ],
              ),
            ),
          ),
        );
      } else if (_isNew) {
        // The new map's hint, 22 below its card (D3-01).
        const half = 300.0;
        children.add(
          Positioned(
            left: shown.center.dx - half,
            width: 2 * half,
            top: shown.bottom + 22,
            child: IgnorePointer(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    kNewMindMapHint,
                    style: OmType.mono(
                      size: 11,
                      height: 1.2,
                      color: OmColors.fg2,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }
    }

    if (!hintsHidden && canWrite) {
      children.add(
        const Positioned(
          left: kMindMapKeyHintsLeft,
          bottom: kMindMapKeyHintsBottom,
          // Only words: a click on the map under it still reaches the map.
          child: IgnorePointer(
            child: RepaintBoundary(child: MindMapKeyHints()),
          ),
        ),
      );
    }

    return Positioned.fill(
      child: OverlayPortal(
        controller: _menu,
        overlayChildBuilder: _menuOverlay,
        child: Stack(children: children),
      ),
    );
  }
}

/// The index path that [path], a node of the map before an edit end, has
/// once that end removed the new node at [removed] (R28) and put its
/// [children] children (a new parent's; 0 for a new node) in its place:
/// later siblings shift by `children - 1`, a removed parent's descendants
/// move up a level; null for the removed node itself.
@visibleForTesting
List<int>? mindMapPathAfterRemoval(
  List<int> path,
  List<int> removed,
  int children,
) {
  if (removed.isEmpty) return path;
  final depth = removed.length - 1;
  if (path.length <= depth) return path;
  for (var k = 0; k < depth; k++) {
    if (path[k] != removed[k]) return path;
  }
  final at = removed[depth];
  final index = path[depth];
  if (index < at) return path;
  if (index > at) {
    return [
      ...path.sublist(0, depth),
      index + children - 1,
      ...path.sublist(depth + 1),
    ];
  }
  if (path.length == removed.length) return null;
  return [
    ...path.sublist(0, depth),
    at + path[depth + 1],
    ...path.sublist(depth + 2),
  ];
}
