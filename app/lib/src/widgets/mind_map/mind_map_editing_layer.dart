// Keyboard-first editing on the desktop Map view (Spec #349 R7, R14,
// R26-R32, R36, R43, R47, R48, TD13; rulings D11, D13, D14, D15; WI #360):
// the layer A5's `mind_map_view.dart` mounts over its node boxes. It runs
// the key map (`mind_map_key_map.dart`) on the view's focus node while a
// node is selected and none is edited, and shows the edit field, the
// right-click node menu, the "+" handle and the key-hint strip.
//
// The central node's text is the note title: editing it renames the note
// through `renameOpenNote` (D15), with a refusal shown under it (D3-02).
// Other nodes edit through A4's controller (`startEdit`, `updateEditText`,
// `endEdit`).

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../mind_map/mind_map_document.dart';
import '../../mind_map/mind_map_edits.dart';
import '../../mind_map/mind_map_layout.dart';
import '../../mind_map/mind_map_navigation.dart';
import '../../mind_map/mind_map_paint.dart';
import '../../mind_map/mind_map_view_state.dart';
import '../../state/mind_map_controller.dart';
import '../../state/mind_map_view_providers.dart';
import '../../state/note_rename.dart';
import '../../state/settings.dart';
import '../../state/vault_access_state.dart';
import 'mind_map_add_handle.dart';
import 'mind_map_edit_field.dart';
import 'mind_map_key_hints.dart';
import 'mind_map_key_map.dart';
import 'mind_map_node_menu.dart';

/// The editing layer of the Map view of note [noteId]: [layout] as drawn
/// under [viewport]. It handles keys on [focusNode], the view's focus node.
/// [onLink] and [onTurnIntoNote] are #362's hooks (Link…, ⌘L and Turn into
/// note stay off until they are given).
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

/// Renaming the note through the central node (R14).
class _CentralEdit {
  _CentralEdit({required this.id, required this.title, required this.text});

  final int id;

  /// The title before the edit, put back by Esc while a refusal shows.
  final String title;
  String text;
  String? error;
  bool renaming = false;
}

class _MindMapEditingLayerState extends ConsumerState<MindMapEditingLayer> {
  /// Counts edit sessions: each gets its own field (and key).
  int _session = 0;
  _CentralEdit? _central;

  final _menu = OverlayPortalController();
  Offset _menuAt = Offset.zero;
  List<int>? _menuPath;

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

  String get _noteId => widget.noteId;
  MindMapController get _map =>
      ref.read(mindMapControllerProvider(_noteId).notifier);
  MindMapControllerState get _ms =>
      ref.read(mindMapControllerProvider(_noteId));
  MindMapViewportController get _viewport =>
      ref.read(mindMapViewportProvider(_noteId).notifier);

  @override
  void initState() {
    super.initState();
    widget.focusNode.onKeyEvent = _onKey;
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
  }

  @override
  void didUpdateWidget(MindMapEditingLayer old) {
    super.didUpdateWidget(old);
    if (!identical(old.focusNode, widget.focusNode)) {
      if (old.focusNode.onKeyEvent == _onKey) old.focusNode.onKeyEvent = null;
      widget.focusNode.onKeyEvent = _onKey;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _measurer = mindMapTextMeasurer(
      MindMapMetrics.desktop,
      textScaler: MediaQuery.textScalerOf(context),
    );
  }

  @override
  void dispose() {
    if (widget.focusNode.onKeyEvent == _onKey) {
      widget.focusNode.onKeyEvent = null;
    }
    _armTimer?.cancel();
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

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (_menu.isShowing &&
        event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      _closeMenu();
      return KeyEventResult.handled;
    }
    // Keys typed into the edit field pass through here on their way up.
    if (!node.hasPrimaryFocus) return KeyEventResult.ignored;
    final ms = _ms;
    final selection = ms.selection;
    if (ms.editing != null || _central != null || selection == null) {
      return KeyEventResult.ignored;
    }
    final result = MindMapKeyMap(link: widget.onLink != null).handle(
      event,
      run: (action) => _perform(action, selection),
      type: (character) => _type(selection, character),
    );
    if (result != MindMapKeyResult.ignored) _closeMenu();
    return mindMapKeyEventResult(result);
  }

  /// Runs key [action] on the selected node at [path].
  bool _perform(MindMapKeyAction action, List<int> path) {
    final central = path.isEmpty;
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
        if (!central) widget.onLink?.call(path);
    }
    return true;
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
        _map.endEdit();
        if (clicked == null) {
          _map.clearSelection();
        } else if (node != null) {
          _map.selectTextPath(node.textPath);
        }
    }
  }

  // ------------------------------------------------ renaming the central

  /// Starts renaming the note through the central node, the field holding
  /// [text] (the title by default). Whether it started.
  bool _startCentral({String? text}) {
    if (_central != null || !_canWrite) return false;
    final title = _ms.doc.central.text;
    // No ring or lift while the central node is edited (pack 360).
    _map.clearSelection();
    setState(() {
      _central = _CentralEdit(
        id: ++_session,
        title: title,
        text: text ?? title,
      );
    });
    return true;
  }

  void _onCentralChanged(String text) {
    final edit = _central;
    if (edit == null) return;
    setState(() {
      edit
        ..text = text
        ..error = null;
    });
  }

  /// Commits the central title (R14): a changed title renames the note
  /// (Tab then adds a main branch); an empty or unchanged one, or Esc while
  /// a refusal shows, puts the title back and sends nothing.
  Future<void> _onCentralEnd(int session, MindMapEditEnd end) async {
    final edit = _central;
    if (edit == null || edit.id != session || edit.renaming) return;
    final blurred = end == MindMapEditEnd.blurred;
    final title = edit.text.trim();
    final restore =
        title.isEmpty ||
        title == edit.title ||
        ((end == MindMapEditEnd.escaped || blurred) && edit.error != null);
    if (!restore) {
      setState(() => edit.renaming = true);
      final error = await renameOpenNote(
        ProviderScope.containerOf(context, listen: false),
        _noteId,
        title,
      );
      if (!mounted || !identical(_central, edit)) return;
      if (error != null) {
        setState(() {
          edit
            ..renaming = false
            ..error = error;
        });
        return;
      }
    }
    _closeCentral(reselect: !blurred);
    if (end == MindMapEditEnd.tabbed) _addChild(const [], tab: true);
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
      if (card != null) _openMenu(card.node.indexPath, event.position);
      return;
    }
    _primaryDown = event.buttons & kPrimaryButton != 0;
    _second = card != null && card.key == _armed ? card.key : null;
  }

  void _onPointerUp(PointerUpEvent event) {
    if (!_primaryDown) return;
    _primaryDown = false;
    final card = _hit(event.localPosition);
    final second = _second;
    _second = null;
    if (card != null && second == card.key) {
      _disarm();
      final path = card.node.indexPath;
      // After the node box's own tap has selected it and focused the map.
      scheduleMicrotask(() {
        if (!mounted) return;
        _editAt(path);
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

  /// A double-click on node [path]: edits it (D14).
  void _editAt(List<int> path) {
    if (_central != null) return;
    if (_ms.editing != null) _map.endEdit();
    _startEdit(path);
  }

  // ---------------------------------------------------------------- menu

  void _openMenu(List<int> path, Offset global) {
    if (_central != null) return;
    if (_ms.editing != null) _map.endEdit();
    _map.select(path);
    _focusMap();
    setState(() {
      _menuPath = path;
      _menuAt = global;
    });
    _menu.show();
  }

  void _closeMenu() {
    if (!_menu.isShowing) return;
    _menu.hide();
    _menuPath = null;
  }

  /// Closes the menu, then runs [action].
  VoidCallback _row(VoidCallback action) => () {
    _closeMenu();
    action();
  };

  Widget _menuOverlay(BuildContext context) {
    final path = _menuPath;
    final ms = ref.read(mindMapControllerProvider(_noteId));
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
    final onLink = widget.onLink;
    final onTurn = widget.onTurnIntoNote;
    final groups = mindMapNodeMenuGroups(
      onAddChild: _row(() => _addChild(path)),
      onAddSibling: central ? null : _row(() => _add(AddSiblingBelow(path))),
      onEdit: _row(() => _startEdit(path)),
      onFold: canFold ? _row(() => _fold(path)) : null,
      onTask: central ? null : _row(() => _map.run(ToggleTask(path))),
      onLink: central || onLink == null || bracketed
          ? null
          : _row(() => onLink(path)),
      onTurnIntoNote: central || onTurn == null || node.links.isNotEmpty
          ? null
          : _row(() => onTurn(path)),
      onDelete: central ? null : _row(() => _map.run(Delete(path))),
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
    if (selected != null && ms.editing == null && _central == null) {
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
      final width = math.max(card.rect.width, measured + 2 * metrics.padX + 2);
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
                    previousTitle: central.title,
                  ),
                ],
              ),
            ),
          ),
        );
      }
    }

    if (!hintsHidden) {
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
