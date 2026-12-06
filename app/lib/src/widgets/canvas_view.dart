import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../db.dart';
import '../state/canvas_edit_support.dart';
import '../state/canvas_state.dart';
import '../state/canvas_undo.dart';
import '../state/clock.dart';
import '../state/tabs_state.dart';
import '../state/vault_access_state.dart';
import '../state/vault_state.dart';
import '../theme/colors.dart';
import '../theme/typography.dart';
import '../vault_access/errors.dart';
import '../vault_access/vault_async_view.dart';
import 'canvas/canvas_node_menu.dart';
import 'canvas/canvas_selection_chip.dart';
import 'canvas/canvas_undo_toast.dart';
import 'canvas_edge_painter.dart';

/// Approximate width / height of a node card. Used for laying out and for
/// hit-testing edges that anchor at the card center.
const Size kCanvasNodeSize = Size(168.0, 44.0);

/// A card's drag that is not saved yet: its preview `position`, where the
/// drag `start`ed, and whether a save is pending (`saving`).
typedef _UnsavedDrag = ({Offset? position, Offset? start, bool saving});

/// Remove from canvas: ⌫ or forward Delete (R83).
class _CanvasRemoveIntent extends Intent {
  const _CanvasRemoveIntent();
}

/// ⌘Z on the canvas (R85, TD13).
class _CanvasUndoIntent extends Intent {
  const _CanvasUndoIntent();
}

/// ⇧⌘Z on the canvas (R85, TD13).
class _CanvasRedoIntent extends Intent {
  const _CanvasRedoIntent();
}

/// Escape closes the node menu.
class _CanvasCloseMenuIntent extends Intent {
  const _CanvasCloseMenuIntent();
}

/// A canvas key action that only acts while [enabled] says so; a disabled
/// one leaves the key to whoever handles it next (a text field's editing).
class _CanvasKeyAction<T extends Intent> extends Action<T> {
  _CanvasKeyAction(this._enabled, this._run);

  final bool Function() _enabled;
  final VoidCallback _run;

  @override
  bool isEnabled(T intent) => _enabled();

  @override
  Object? invoke(T intent) {
    _run();
    return null;
  }
}

/// Public widget for a single canvas tab. Hosts the InteractiveViewer, the
/// stack of placed nodes, the edge painter, and the floating link popover +
/// edge inspector.
///
/// Desktop selection, Remove from canvas and undo (WI #369): a press on a
/// card selects it (⇧ toggles it), a press on empty space clears the
/// selection, and any press gives the canvas keyboard focus. While the canvas
/// itself has focus (never a text field inside it), ⌫ / Delete remove the
/// selected cards, ⌘Z / ⇧⌘Z undo and redo the canvas's steps.
class CanvasView extends ConsumerStatefulWidget {
  const CanvasView({super.key, required this.canvasId});

  final String canvasId;

  @override
  ConsumerState<CanvasView> createState() => _CanvasViewState();
}

class _CanvasViewState extends ConsumerState<CanvasView> {
  final _transformController = TransformationController();

  /// One pending move-persist timer per note id, so releasing one node never
  /// cancels another node's pending save.
  final Map<String, Timer> _moveTimers = <String, Timer>{};
  final Map<String, Offset> _localOverrides = <String, Offset>{};

  /// Where each note was when its first drag since its last persisted move
  /// started: the move step's start (R85).
  final Map<String, Offset> _dragStarts = <String, Offset>{};

  /// Notes taken off the canvas locally while their writes run (a remove, or
  /// an undo or redo that removes). Each one stays hidden until a refetch
  /// no longer places it, or until its write fails.
  final Set<String> _hidden = <String>{};

  /// The canvas's keyboard focus (TD13).
  final _focusNode = FocusNode(debugLabel: 'canvas-view');

  /// The node menu (X1-01) and the note it opened on.
  final _menu = OverlayPortalController();
  String? _menuNoteId;

  /// The note and place of the last primary press while a second press there
  /// would make it a double-click (R82), and the timer that ends that.
  ({String noteId, Offset at})? _clickChain;
  Timer? _clickTimer;

  /// The undo toast's text (X1-03) while it shows, and its 6 s timer.
  String? _toastMessage;
  Timer? _toastTimer;

  /// The last detail built, for the key and menu actions.
  CanvasDetailRow? _detail;

  // Drag-to-link state.
  String? _edgeDragSourceId;
  Offset? _edgeDragPointer;
  String? _edgeDragHoverTargetId;

  @override
  void initState() {
    super.initState();
    // Hydrate the InteractiveViewer transform from the saved viewport on the
    // next frame (the provider isn't readable yet during initState).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final vp = ref.read(canvasViewportProvider(widget.canvasId));
      _setControllerFromViewport(vp);
    });
  }

  void _setControllerFromViewport(CanvasViewport vp) {
    _transformController.value = Matrix4.identity()
      ..translateByDouble(vp.offset.dx, vp.offset.dy, 0, 1)
      ..scaleByDouble(vp.zoom, vp.zoom, 1, 1);
  }

  void _persistViewportFromController() {
    final m = _transformController.value;
    // Reading translate + uniform scale from the matrix.
    final dx = m.getTranslation().x;
    final dy = m.getTranslation().y;
    final zoom = m.getMaxScaleOnAxis();
    ref.read(canvasViewportProvider(widget.canvasId).notifier).state =
        CanvasViewport(offset: Offset(dx, dy), zoom: zoom);
  }

  @override
  void dispose() {
    for (final timer in _moveTimers.values) {
      timer.cancel();
    }
    _moveTimers.clear();
    _toastTimer?.cancel();
    _clickTimer?.cancel();
    _focusNode.dispose();
    _transformController.dispose();
    super.dispose();
  }

  Offset _nodePosition(CanvasNodeRow n) {
    return _localOverrides[n.noteId] ?? Offset(n.x, n.y);
  }

  StateController<CanvasSelection> get _selection =>
      ref.read(canvasSelectionProvider(widget.canvasId).notifier);

  CanvasUndoNotifier get _undo =>
      ref.read(canvasUndoProvider(widget.canvasId).notifier);

  void _scheduleMovePersist(String noteId, Offset position) {
    final config = ref.read(canvasAnimationConfigProvider);
    _moveTimers[noteId]?.cancel();
    _moveTimers[noteId] = Timer(config.persistDebounce, () async {
      // A fired timer is always this note's current entry (a newer release
      // cancels it first, and dispose cancels every entry, so it never fires
      // after unmount). Remove it before awaiting so a release while the write
      // is in flight schedules a fresh timer that dispose can still cancel.
      _moveTimers.remove(noteId);
      // Several drags inside one debounce are one write, so one step.
      final from = _dragStarts.remove(noteId);
      final access = ref.read(vaultAccessProvider);
      if (access == null || !access.canWrite) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      final revision = ref.read(vaultRevisionProvider.notifier);
      final undo = _undo;
      final epoch = undo.epoch;
      try {
        final moved = await guardVaultWrite(
          context,
          () => access.canvas.moveNode(
            canvasId: widget.canvasId,
            noteId: noteId,
            x: position.dx,
            y: position.dy,
          ),
        );
        if (moved == null) return;
        revision.state++;
        if (from != null && from != position) {
          undo.record(
            CanvasMoveStep(noteId: noteId, from: from, to: position),
            epoch: epoch,
          );
          if (mounted) _hideToast();
        }
      } catch (e) {
        messenger?.showSnackBar(SnackBar(content: Text('Move failed: $e')));
      }
    });
  }

  /// The selected edge, looked up without fallback. When the selected link is
  /// gone from [edges] (deleted elsewhere or dropped by a refresh), returns
  /// null and clears the selection after the frame, but only if the selection
  /// still holds that edge id.
  CanvasEdgeRow? _selectedEdge(List<CanvasEdgeRow> edges, String? selectedId) {
    if (selectedId == null) return null;
    for (final e in edges) {
      if (e.linkId == selectedId) return e;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final notifier = _selection;
      if (notifier.state.selectedEdgeId == selectedId) {
        notifier.state = CanvasSelection.empty;
      }
    });
    return null;
  }

  // ── Selection and the node menu ──────────────────────────────────────────

  /// A press on [noteId]'s card: selects on the press itself, without
  /// waiting for the double-tap timeout (R82). A second primary press on the
  /// same card within `kDoubleTapTimeout` and `kDoubleTapSlop` is a
  /// double-click: it opens the note. A right-click keeps a selection the
  /// card is in, selects it alone otherwise, and opens the node menu.
  void _pressNode(String noteId, PointerDownEvent event) {
    final selection = _selection;
    if (event.buttons & kSecondaryMouseButton != 0) {
      _endClickChain();
      selection.state = selection.state.secondaryClickNode(noteId);
      _openMenu(noteId);
      return;
    }
    selection.state = selection.state.clickNode(
      noteId,
      shift: HardwareKeyboard.instance.isShiftPressed,
    );
    final chain = _clickChain;
    if (chain != null &&
        chain.noteId == noteId &&
        (event.position - chain.at).distance <= kDoubleTapSlop) {
      _endClickChain();
      _openNote(noteId);
      return;
    }
    _clickTimer?.cancel();
    _clickChain = (noteId: noteId, at: event.position);
    _clickTimer = ref
        .read(clockProvider)
        .after(kDoubleTapTimeout, () => _clickChain = null);
  }

  void _endClickChain() {
    _clickTimer?.cancel();
    _clickTimer = null;
    _clickChain = null;
  }

  void _openMenu(String noteId) {
    setState(() => _menuNoteId = noteId);
    _menu.show();
  }

  void _closeMenu() {
    if (!_menu.isShowing) return;
    _menu.hide();
    setState(() => _menuNoteId = null);
  }

  /// Opens [noteId] as a double-click does: the canvas tab zoomed into it.
  void _openNote(String noteId) {
    ref
        .read(tabsProvider.notifier)
        .navigate(CanvasTab(widget.canvasId, zoomedNoteId: noteId));
  }

  Widget _buildMenu(BuildContext overlayContext) {
    final noteId = _menuNoteId;
    final detail = _detail;
    final view = context.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(overlayContext).context.findRenderObject() as RenderBox?;
    CanvasNodeRow? node;
    for (final n in detail?.nodes ?? const <CanvasNodeRow>[]) {
      if (n.noteId == noteId && !_hidden.contains(n.noteId)) node = n;
    }
    if (node == null || view == null || overlay == null) {
      return const SizedBox.shrink();
    }
    // The card's laid-out rect in the overlay (the lift never moves it).
    final m = _transformController.value;
    final scale = m.getMaxScaleOnAxis();
    final translation = Offset(m.getTranslation().x, m.getTranslation().y);
    final local = _nodePosition(node) * scale + translation;
    final topLeft = overlay.globalToLocal(view.localToGlobal(local));
    final card = topLeft & kCanvasNodeSize * scale;
    final rect = canvasNodeMenuRect(card, overlay.size);
    final menuNoteId = node.noteId;
    return Stack(
      children: [
        // A press anywhere else closes the menu.
        Positioned.fill(
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (_) => _closeMenu(),
          ),
        ),
        Positioned.fromRect(
          rect: rect,
          child: CanvasNodeMenu(
            onOpen: () {
              _closeMenu();
              _openNote(menuNoteId);
            },
            onRemove: () {
              _closeMenu();
              _removeSelection();
            },
          ),
        ),
      ],
    );
  }

  // ── Remove from canvas ───────────────────────────────────────────────────

  /// Removes the selected cards' placements (R83): one `removeFromCanvas` per
  /// note, then one revision bump and one undo step. The cards and their
  /// links leave at once and come back if a write fails. The notes are never
  /// written. On a hosted vault whose server predates the canvas routes it
  /// sends nothing and says so (R86, D23).
  ///
  /// A removed card's unsaved drag goes with it (its pending save, start and
  /// preview position) and comes back if its remove fails. The writes run to
  /// the end even if the view leaves the tree meanwhile (a tab switch).
  Future<void> _removeSelection() async {
    final detail = _detail;
    if (detail == null) return;
    final selected = _selection.state.selectedNodeIds;
    final nodes = [
      for (final n in detail.nodes)
        if (selected.contains(n.noteId) && !_hidden.contains(n.noteId)) n,
    ];
    if (nodes.isEmpty) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (!ref.read(canvasEditsSupportedProvider)) {
      messenger?.showSnackBar(
        const SnackBar(content: Text(kUpdateMemexForCanvasEdits)),
      );
      return;
    }
    final access = ref.read(vaultAccessProvider);
    if (access == null || !access.canWrite) return;
    final revision = ref.read(vaultRevisionProvider.notifier);
    final undo = _undo;
    final epoch = undo.epoch;
    final placements = [
      for (final n in nodes)
        CanvasPlacement(
          noteId: n.noteId,
          x: _nodePosition(n).dx,
          y: _nodePosition(n).dy,
        ),
    ];
    final drags = <String, _UnsavedDrag>{
      for (final n in nodes) n.noteId: _takeUnsavedDrag(n.noteId),
    };
    _hideToast();
    setState(() => _hidden.addAll(nodes.map((n) => n.noteId)));
    _selection.state = CanvasSelection.empty;

    final removed = <CanvasPlacement>[];
    Object? failure;
    for (final p in placements) {
      try {
        final done = await guardVaultWriteTo(messenger, () async {
          await access.canvas.removeFromCanvas(
            canvasId: widget.canvasId,
            noteId: p.noteId,
          );
          return true;
        });
        // Unreachable: guardVaultWrite already said so.
        if (done == null) break;
        removed.add(p);
      } catch (e) {
        failure = e;
        break;
      }
    }

    if (removed.isNotEmpty) {
      undo.record(CanvasRemoveStep(removed), epoch: epoch);
      revision.state++;
    }
    if (removed.length == placements.length) {
      if (!mounted) return;
      _showToast(canvasRemovedToastText([for (final n in nodes) n.noteTitle]));
      return;
    }
    // Some writes failed: what they did not remove comes back.
    if (mounted) {
      setState(() {
        for (final p in placements.skip(removed.length)) {
          _hidden.remove(p.noteId);
          _restoreUnsavedDrag(p.noteId, drags[p.noteId]!);
        }
      });
      _hideToast();
    }
    if (failure != null) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            isCanvasEditUnsupported(failure)
                ? kUpdateMemexForCanvasEdits
                : 'Could not remove from canvas: $failure',
          ),
        ),
      );
    }
  }

  /// Takes [noteId]'s unsaved drag off the canvas: cancels its pending save
  /// and forgets its start and preview position.
  _UnsavedDrag _takeUnsavedDrag(String noteId) {
    final timer = _moveTimers.remove(noteId);
    timer?.cancel();
    return (
      position: _localOverrides.remove(noteId),
      start: _dragStarts.remove(noteId),
      saving: timer != null,
    );
  }

  /// Puts back what [_takeUnsavedDrag] took, saving the position again if a
  /// save was pending.
  void _restoreUnsavedDrag(String noteId, _UnsavedDrag drag) {
    final position = drag.position;
    final start = drag.start;
    if (position != null) _localOverrides[noteId] = position;
    if (start != null) _dragStarts[noteId] = start;
    if (drag.saving && position != null) {
      _scheduleMovePersist(noteId, position);
    }
  }

  // ── Undo toast ───────────────────────────────────────────────────────────

  void _showToast(String message) {
    _toastTimer?.cancel();
    setState(() => _toastMessage = message);
    _toastTimer = ref.read(clockProvider).after(kCanvasUndoToastDuration, () {
      if (mounted) setState(() => _toastMessage = null);
    });
  }

  void _hideToast() {
    _toastTimer?.cancel();
    _toastTimer = null;
    if (_toastMessage != null) setState(() => _toastMessage = null);
  }

  // ── Undo and redo ────────────────────────────────────────────────────────

  /// ⌘Z ([redo] false) or ⇧⌘Z: replays this canvas's newest step through
  /// [CanvasUndoNotifier], showing its effect at once. A step that can no
  /// longer apply shows [kCanvasUndoGone]; any failure puts the cards back.
  Future<void> _replay({required bool redo}) async {
    _closeMenu();
    _hideToast();
    final history = ref.read(canvasUndoProvider(widget.canvasId));
    final steps = redo ? history.redoSteps : history.undoSteps;
    if (steps.isEmpty) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    void updateMemex() => messenger?.showSnackBar(
      const SnackBar(content: Text(kUpdateMemexForCanvasEdits)),
    );
    // A replay that removes needs the canvas routes (R86, D23): on an older
    // hosted server it sends nothing and nothing leaves the canvas.
    if (canvasReplayRemoves(steps.last, redo: redo) &&
        !ref.read(canvasEditsSupportedProvider)) {
      updateMemex();
      return;
    }
    final revert = _showReplay(steps.last, redo: redo);
    final undo = _undo;
    try {
      final outcome = await guardVaultWrite(
        context,
        redo ? undo.redo : undo.undo,
      );
      if (outcome == CanvasUndoOutcome.applied) return;
      if (outcome == CanvasUndoOutcome.gone) {
        messenger?.showSnackBar(const SnackBar(content: Text(kCanvasUndoGone)));
      } else if (outcome == CanvasUndoOutcome.unsupported) {
        updateMemex();
      }
    } catch (e) {
      if (isCanvasEditUnsupported(e)) {
        updateMemex();
      } else {
        messenger?.showSnackBar(
          SnackBar(content: Text('Could not ${redo ? 'redo' : 'undo'}: $e')),
        );
      }
    }
    if (mounted) setState(revert);
  }

  /// Shows what replaying [step] ([redo]) or its inverse does, before its
  /// writes land, and returns how to take that back.
  VoidCallback _showReplay(CanvasUndoStep step, {required bool redo}) {
    final VoidCallback show;
    final VoidCallback revert;
    switch (step) {
      case CanvasMoveStep(:final noteId, :final from, :final to):
        final before = _localOverrides[noteId];
        show = () => _localOverrides[noteId] = redo ? to : from;
        revert = () {
          if (before == null) {
            _localOverrides.remove(noteId);
          } else {
            _localOverrides[noteId] = before;
          }
        };
      case CanvasAddStep(:final noteId):
        (show, revert) = _arriveOrLeave([noteId], arrive: redo);
      case CanvasRemoveStep(:final placements):
        (show, revert) = _arriveOrLeave([
          for (final p in placements) p.noteId,
        ], arrive: !redo);
    }
    setState(show);
    return revert;
  }

  /// Shows [noteIds] arriving on the canvas (at their placement, not at an
  /// old drag position) or leaving it, and how to take that back.
  (VoidCallback, VoidCallback) _arriveOrLeave(
    List<String> noteIds, {
    required bool arrive,
  }) {
    if (arrive) {
      return (
        () {
          _hidden.removeAll(noteIds);
          for (final id in noteIds) {
            _localOverrides.remove(id);
          }
        },
        () {},
      );
    }
    final selection = _selection;
    final ids = selection.state.selectedNodeIds;
    if (ids.any(noteIds.contains)) {
      selection.state = selection.state.withNodes(
        ids.difference(noteIds.toSet()),
      );
    }
    return (() => _hidden.addAll(noteIds), () => _hidden.removeAll(noteIds));
  }

  // ── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final macOS = defaultTargetPlatform == TargetPlatform.macOS;
    bool focused() => _focusNode.hasPrimaryFocus;
    return Actions(
      actions: <Type, Action<Intent>>{
        _CanvasRemoveIntent: _CanvasKeyAction<_CanvasRemoveIntent>(
          focused,
          _removeSelection,
        ),
        _CanvasUndoIntent: _CanvasKeyAction<_CanvasUndoIntent>(
          focused,
          () => _replay(redo: false),
        ),
        _CanvasRedoIntent: _CanvasKeyAction<_CanvasRedoIntent>(
          focused,
          () => _replay(redo: true),
        ),
        _CanvasCloseMenuIntent: _CanvasKeyAction<_CanvasCloseMenuIntent>(
          () => _menu.isShowing,
          _closeMenu,
        ),
      },
      child: Shortcuts(
        shortcuts: <ShortcutActivator, Intent>{
          // A held key removes once: the repeats find nothing selected.
          const SingleActivator(
            LogicalKeyboardKey.backspace,
            includeRepeats: false,
          ): const _CanvasRemoveIntent(),
          const SingleActivator(
            LogicalKeyboardKey.delete,
            includeRepeats: false,
          ): const _CanvasRemoveIntent(),
          SingleActivator(
            LogicalKeyboardKey.keyZ,
            meta: macOS,
            control: !macOS,
          ): const _CanvasUndoIntent(),
          SingleActivator(
            LogicalKeyboardKey.keyZ,
            meta: macOS,
            control: !macOS,
            shift: true,
          ): const _CanvasRedoIntent(),
          const SingleActivator(LogicalKeyboardKey.escape):
              const _CanvasCloseMenuIntent(),
        },
        child: Focus(
          focusNode: _focusNode,
          child: OverlayPortal(
            controller: _menu,
            overlayChildBuilder: _buildMenu,
            child: VaultAsyncView<CanvasDetailRow?>(
              value: ref.watch(canvasDetailAsyncProvider(widget.canvasId)),
              empty: null,
              builder: _buildDetail,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDetail(BuildContext context, CanvasDetailRow? detail) {
    final selection = ref.watch(canvasSelectionProvider(widget.canvasId));
    _detail = detail;
    if (detail == null) {
      return Container(
        key: Key('canvas-view-${widget.canvasId}'),
        color: OmColors.surface1,
        alignment: Alignment.center,
        child: Text(
          'Loading canvas…',
          style: OmType.mono(size: 12, color: OmColors.fg3),
        ),
      );
    }
    // A hidden note the canvas no longer places has left for good.
    _hidden.removeWhere((id) => !detail.nodes.any((n) => n.noteId == id));
    final nodes = [
      for (final n in detail.nodes)
        if (!_hidden.contains(n.noteId)) n,
    ];
    final positions = <String, Offset>{
      for (final n in nodes) n.noteId: _nodePosition(n),
    };
    final edges = [
      for (final e in detail.edges)
        if (positions.containsKey(e.fromNoteId) &&
            positions.containsKey(e.toNoteId))
          e,
    ];
    final selectedEdge = _selectedEdge(edges, selection.selectedEdgeId);
    final selectedCount = nodes
        .where((n) => selection.selectedNodeIds.contains(n.noteId))
        .length;
    final toastMessage = _toastMessage;

    return Container(
      key: Key('canvas-view-${widget.canvasId}'),
      color: OmColors.surface1,
      child: DragTarget<String>(
        onWillAcceptWithDetails: (details) {
          // Reject if the dragged note is already placed.
          return !detail.nodes.any((n) => n.noteId == details.data);
        },
        onAcceptWithDetails: (details) async {
          final noteId = details.data;
          // A drop gives the canvas the keys, so ⌘Z undoes it straight away.
          _focusNode.requestFocus();
          final localBox = context.findRenderObject() as RenderBox?;
          if (localBox == null) return;
          final local = localBox.globalToLocal(details.offset);
          final canvasCoord = _localToCanvas(local);
          final access = ref.read(vaultAccessProvider);
          if (access == null || !access.canWrite) return;
          final messenger = ScaffoldMessenger.maybeOf(context);
          final revision = ref.read(vaultRevisionProvider.notifier);
          final undo = _undo;
          final epoch = undo.epoch;
          try {
            final placed = await guardVaultWrite(
              context,
              () => access.canvas.addToCanvas(
                canvasId: widget.canvasId,
                noteId: noteId,
                x: canvasCoord.dx,
                y: canvasCoord.dy,
              ),
            );
            if (placed == null) return;
            revision.state++;
            undo.record(
              CanvasAddStep(noteId: noteId, at: canvasCoord),
              epoch: epoch,
            );
            if (mounted) _hideToast();
          } catch (e) {
            messenger?.showSnackBar(
              SnackBar(content: Text('Could not place note: $e')),
            );
          }
        },
        builder: (context, candidate, _) {
          return Stack(
            fit: StackFit.expand,
            children: [
              // Any press on the canvas gives it keyboard focus.
              Listener(
                onPointerDown: (_) => _focusNode.requestFocus(),
                child: InteractiveViewer(
                  transformationController: _transformController,
                  minScale: 0.1,
                  maxScale: 4.0,
                  boundaryMargin: const EdgeInsets.all(8000),
                  onInteractionEnd: (_) => _persistViewportFromController(),
                  child: SizedBox(
                    width: 6000,
                    height: 6000,
                    child: Stack(
                      children: [
                        // Edge layer.
                        Positioned.fill(
                          child: RepaintBoundary(
                            child: GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onTapDown: (d) => _handleCanvasTap(
                                d.localPosition,
                                edges,
                                positions,
                              ),
                              child: CustomPaint(
                                painter: CanvasEdgePainter(
                                  edges: edges,
                                  nodePositions: positions,
                                  nodeSize: kCanvasNodeSize,
                                  selectedEdgeId: selection.selectedEdgeId,
                                ),
                              ),
                            ),
                          ),
                        ),
                        // Node layer.
                        ...nodes.map(
                          (n) => _NodeCard(
                            node: n,
                            position: positions[n.noteId]!,
                            canvasId: widget.canvasId,
                            selected: selection.selectedNodeIds.contains(
                              n.noteId,
                            ),
                            isEdgeDragSource: _edgeDragSourceId == n.noteId,
                            isEdgeDragTarget:
                                _edgeDragHoverTargetId == n.noteId,
                            onPointerDown: (e) => _pressNode(n.noteId, e),
                            onDragStart: () {
                              // A drag between two presses is no double-click.
                              _endClickChain();
                              _dragStarts.putIfAbsent(
                                n.noteId,
                                () => positions[n.noteId]!,
                              );
                            },
                            onDragUpdate: (delta) {
                              setState(() {
                                final existing = positions[n.noteId]!;
                                _localOverrides[n.noteId] = existing + delta;
                              });
                            },
                            onDragEnd: () {
                              final pos = _localOverrides[n.noteId];
                              if (pos != null) {
                                _scheduleMovePersist(n.noteId, pos);
                              }
                            },
                            onEdgeDragStart: () {
                              setState(() {
                                _edgeDragSourceId = n.noteId;
                              });
                            },
                            onEdgeDragUpdate: (global) {
                              final localBox =
                                  context.findRenderObject() as RenderBox?;
                              if (localBox == null) return;
                              final local = localBox.globalToLocal(global);
                              final canvas = _localToCanvas(local);
                              // Re-detect hovered node based on canvas coords.
                              String? hovered;
                              for (final entry in positions.entries) {
                                final rect = Rect.fromLTWH(
                                  entry.value.dx,
                                  entry.value.dy,
                                  kCanvasNodeSize.width,
                                  kCanvasNodeSize.height,
                                );
                                if (rect.contains(canvas)) {
                                  hovered = entry.key;
                                  break;
                                }
                              }
                              setState(() {
                                _edgeDragPointer = canvas;
                                _edgeDragHoverTargetId = hovered;
                              });
                            },
                            onEdgeDragEnd: (global) async {
                              final src = _edgeDragSourceId;
                              final tgt = _edgeDragHoverTargetId;
                              setState(() {
                                _edgeDragSourceId = null;
                                _edgeDragPointer = null;
                                _edgeDragHoverTargetId = null;
                              });
                              if (src == null) return;
                              if (tgt == null) return;
                              if (tgt == src) {
                                if (!mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'Can\'t link a note to itself.',
                                    ),
                                  ),
                                );
                                return;
                              }
                              await _openLinkPopover(src, tgt);
                            },
                          ),
                        ),
                        // Ghost line during drag-to-link.
                        if (_edgeDragSourceId != null &&
                            _edgeDragPointer != null &&
                            positions.containsKey(_edgeDragSourceId))
                          Positioned.fill(
                            child: IgnorePointer(
                              child: CustomPaint(
                                painter: _GhostLinePainter(
                                  from:
                                      positions[_edgeDragSourceId]! +
                                      Offset(
                                        kCanvasNodeSize.width / 2,
                                        kCanvasNodeSize.height / 2,
                                      ),
                                  to: _edgeDragPointer!,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              // Empty-state hint.
              if (nodes.isEmpty)
                Center(
                  key: const Key('canvas-empty-state'),
                  child: Text(
                    'Drag a note from the left to get started.',
                    style: OmType.mono(size: 12, color: OmColors.fg3),
                  ),
                ),
              // Edge inspector floats over the canvas when an edge is selected.
              if (selectedEdge != null)
                _EdgeInspector(
                  canvasId: widget.canvasId,
                  edge: selectedEdge,
                  // A press outside the label field hands the keys back to
                  // the canvas (not to no one), so ⌫ and ⌘Z act on it again.
                  onLeaveField: _focusNode.requestFocus,
                ),
              // Two or more selected: the multi-select chip (X1-02).
              if (selectedCount >= 2)
                Positioned(
                  right: 16,
                  bottom: 12,
                  child: CanvasSelectionChip(count: selectedCount),
                ),
              // After a remove: the undo toast (X1-03).
              if (toastMessage != null)
                Positioned(
                  left: 20,
                  right: 20,
                  bottom: 14,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: CanvasUndoToast(
                      message: toastMessage,
                      onUndo: () {
                        _focusNode.requestFocus();
                        _replay(redo: false);
                      },
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  /// Convert a pointer position in the widget's local coordinate space into
  /// the unbounded canvas coordinate space. The InteractiveViewer applies a
  /// uniform-scale + translation transform, so the inverse is just
  /// `(local - translation) / scale`.
  Offset _localToCanvas(Offset local) {
    final m = _transformController.value;
    final tx = m.getTranslation().x;
    final ty = m.getTranslation().y;
    final scale = m.getMaxScaleOnAxis();
    if (scale == 0) return local;
    return Offset((local.dx - tx) / scale, (local.dy - ty) / scale);
  }

  /// A tap on empty canvas space: selects the edge it hits, or clears the
  /// selection (R82).
  void _handleCanvasTap(
    Offset localPosition,
    List<CanvasEdgeRow> edges,
    Map<String, Offset> positions,
  ) {
    final painter = CanvasEdgePainter(
      edges: edges,
      nodePositions: positions,
      nodeSize: kCanvasNodeSize,
      selectedEdgeId: null,
    );
    final hit = painter.hitTestEdge(localPosition);
    final notifier = _selection;
    notifier.state = (hit != null)
        ? notifier.state.withEdge(hit)
        : CanvasSelection.empty;
  }

  Future<void> _openLinkPopover(String sourceId, String targetId) async {
    final result = await showDialog<_LinkPopoverResult>(
      context: context,
      builder: (ctx) => const _LinkPopover(),
    );
    if (result == null) return;
    if (!mounted) return;
    final access = ref.read(vaultAccessProvider);
    if (access == null || !access.canWrite) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final revision = ref.read(vaultRevisionProvider.notifier);
    try {
      final added = await guardVaultWrite(
        context,
        () => access.notes.addLink(
          fromNoteId: sourceId,
          toNoteId: targetId,
          kind: result.kind,
          label: result.label,
        ),
      );
      if (added == null) return;
      revision.state++;
    } catch (e) {
      messenger?.showSnackBar(
        SnackBar(content: Text('Could not add link: $e')),
      );
    }
  }
}

class _NodeCard extends ConsumerWidget {
  const _NodeCard({
    required this.node,
    required this.position,
    required this.canvasId,
    required this.selected,
    required this.isEdgeDragSource,
    required this.isEdgeDragTarget,
    required this.onPointerDown,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onEdgeDragStart,
    required this.onEdgeDragUpdate,
    required this.onEdgeDragEnd,
  });

  final CanvasNodeRow node;
  final Offset position;
  final String canvasId;
  final bool selected;
  final bool isEdgeDragSource;
  final bool isEdgeDragTarget;
  final void Function(PointerDownEvent event) onPointerDown;
  final VoidCallback onDragStart;
  final void Function(Offset delta) onDragUpdate;
  final VoidCallback onDragEnd;
  final VoidCallback onEdgeDragStart;
  final void Function(Offset globalPosition) onEdgeDragUpdate;
  final void Function(Offset globalPosition) onEdgeDragEnd;

  /// The selected card's look (X1-01): accent ring and glow as outside
  /// spreads, over a drop shadow. Listed bottom first.
  static final _selectedShadows = <BoxShadow>[
    const BoxShadow(
      color: OmColors.dialogShadow,
      offset: Offset(0, 8),
      blurRadius: 18,
    ),
    BoxShadow(color: OmColors.accentGlow, spreadRadius: 6),
    const BoxShadow(color: OmColors.accent, spreadRadius: 2),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Positioned(
      left: position.dx,
      top: position.dy,
      // Selection happens on the press (a Listener), not on a tap, so it
      // never waits for the double-tap timeout.
      child: Listener(
        onPointerDown: onPointerDown,
        child: GestureDetector(
          key: Key('canvas-node-${node.noteId}'),
          onPanStart: (_) => onDragStart(),
          onPanUpdate: (d) => onDragUpdate(d.delta),
          onPanEnd: (_) => onDragEnd(),
          child: MergeSemantics(
            child: Semantics(
              selected: selected,
              child: MouseRegion(
                cursor: SystemMouseCursors.move,
                // A selected card is drawn 2 px higher; its layout stays.
                child: Transform.translate(
                  offset: Offset(0, selected ? -2 : 0),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Container(
                        width: kCanvasNodeSize.width,
                        height: kCanvasNodeSize.height,
                        padding: const EdgeInsets.only(left: 13, right: 10),
                        decoration: BoxDecoration(
                          color: OmColors.surface3,
                          border: Border.all(
                            color: isEdgeDragTarget
                                ? OmColors.accent
                                : (isEdgeDragSource
                                      ? OmColors.accent
                                      : OmColors.line2),
                            width: isEdgeDragTarget ? 1.5 : 1,
                          ),
                          borderRadius: BorderRadius.circular(8),
                          boxShadow: selected ? _selectedShadows : null,
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              LucideIcons.fileText,
                              size: 13,
                              color: OmColors.fg1,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                node.noteTitle,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: OmType.sans(
                                  size: 13,
                                  color: OmColors.fg0,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      // Edge handle pip on the right border. Lives just inside
                      // the card so hit-testing always succeeds; opaque hit
                      // behavior claims the pointer before the outer card's
                      // pan recognizer gets a chance to win the gesture arena
                      // (otherwise dragging from the pip just moves the whole
                      // node).
                      Positioned(
                        right: 0,
                        top: kCanvasNodeSize.height / 2 - 9,
                        child: MouseRegion(
                          cursor: SystemMouseCursors.precise,
                          child: GestureDetector(
                            key: Key('edge-handle-${node.noteId}'),
                            behavior: HitTestBehavior.opaque,
                            onPanStart: (_) => onEdgeDragStart(),
                            onPanUpdate: (d) =>
                                onEdgeDragUpdate(d.globalPosition),
                            onPanEnd: (d) => onEdgeDragEnd(d.globalPosition),
                            child: Container(
                              width: 18,
                              height: 18,
                              decoration: BoxDecoration(
                                color: OmColors.accent,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: OmColors.surface1,
                                  width: 2,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GhostLinePainter extends CustomPainter {
  _GhostLinePainter({required this.from, required this.to});
  final Offset from;
  final Offset to;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = OmColors.accent
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    canvas.drawLine(from, to, paint);
  }

  @override
  bool shouldRepaint(covariant _GhostLinePainter old) =>
      old.from != from || old.to != to;
}

class _LinkPopoverResult {
  _LinkPopoverResult({required this.kind, required this.label});
  final String kind;
  final String? label;
}

class _LinkPopover extends StatefulWidget {
  const _LinkPopover();

  @override
  State<_LinkPopover> createState() => _LinkPopoverState();
}

class _LinkPopoverState extends State<_LinkPopover> {
  static const builtIns = [
    'references',
    'extends',
    'contradicts',
    'example-of',
  ];
  String _kind = 'references';
  final TextEditingController _labelCtrl = TextEditingController();

  @override
  void dispose() {
    _labelCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('link-popover'),
      title: const Text('New link'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final k in builtIns)
                FilterChip(
                  key: Key('edge-kind-chip-$k'),
                  selected: _kind == k,
                  label: Text(k),
                  onSelected: (_) => setState(() => _kind = k),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('edge-label-input'),
            controller: _labelCtrl,
            decoration: const InputDecoration(labelText: 'Label (optional)'),
          ),
        ],
      ),
      actions: [
        TextButton(
          key: const Key('link-popover-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('link-popover-confirm'),
          onPressed: () => Navigator.of(context).pop(
            _LinkPopoverResult(
              kind: _kind,
              label: _labelCtrl.text.trim().isEmpty
                  ? null
                  : _labelCtrl.text.trim(),
            ),
          ),
          child: const Text('Add'),
        ),
      ],
    );
  }
}

class _EdgeInspector extends ConsumerStatefulWidget {
  const _EdgeInspector({
    required this.canvasId,
    required this.edge,
    required this.onLeaveField,
  });
  final String canvasId;
  final CanvasEdgeRow edge;

  /// A press outside the label field while it has focus.
  final VoidCallback onLeaveField;

  @override
  ConsumerState<_EdgeInspector> createState() => _EdgeInspectorState();
}

class _EdgeInspectorState extends ConsumerState<_EdgeInspector> {
  late TextEditingController _labelCtrl;
  late String _kind;
  String? _hydratedFor;

  @override
  void initState() {
    super.initState();
    _labelCtrl = TextEditingController();
    _hydrate();
  }

  void _hydrate() {
    if (_hydratedFor == widget.edge.linkId) return;
    _hydratedFor = widget.edge.linkId;
    _kind = widget.edge.kind;
    _labelCtrl.text = widget.edge.label ?? '';
  }

  @override
  void didUpdateWidget(covariant _EdgeInspector old) {
    super.didUpdateWidget(old);
    _hydrate();
  }

  @override
  void dispose() {
    _labelCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final access = ref.read(vaultAccessProvider);
    if (access == null || !access.canWrite) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final revision = ref.read(vaultRevisionProvider.notifier);
    final selection = ref.read(
      canvasSelectionProvider(widget.canvasId).notifier,
    );
    try {
      final updated = await guardVaultWrite(
        context,
        () => access.notes.updateLink(
          linkId: widget.edge.linkId,
          kind: _kind != widget.edge.kind ? _kind : null,
          label: _labelCtrl.text.trim().isEmpty ? null : _labelCtrl.text.trim(),
          clearLabel:
              _labelCtrl.text.trim().isEmpty &&
              (widget.edge.label?.isNotEmpty ?? false),
        ),
      );
      if (updated == null) return;
      revision.state++;
      selection.state = CanvasSelection.empty;
    } catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text('Update failed: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    const builtIns = ['references', 'extends', 'contradicts', 'example-of'];
    return Positioned(
      key: const Key('edge-inspector'),
      right: 16,
      top: 16,
      child: Material(
        elevation: 6,
        color: OmColors.surface2,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          width: 260,
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Text(
                    'Edit link',
                    style: OmType.mono(size: 11, color: OmColors.fg2),
                  ),
                  const Spacer(),
                  IconButton(
                    iconSize: 14,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    icon: const Icon(LucideIcons.x),
                    onPressed: () {
                      ref
                              .read(
                                canvasSelectionProvider(widget.canvasId)
                                    .notifier,
                              )
                              .state =
                          CanvasSelection.empty;
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final k in builtIns)
                    FilterChip(
                      key: Key('edge-kind-chip-$k'),
                      selected: _kind == k,
                      label: Text(k),
                      onSelected: (_) => setState(() => _kind = k),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('edge-label-input'),
                controller: _labelCtrl,
                onTapOutside: (_) => widget.onLeaveField(),
                decoration: const InputDecoration(labelText: 'Label'),
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  onPressed: _save,
                  child: const Text('Save'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
