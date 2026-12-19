// The desktop Map view (Spec #349 R10, R25, R33, R36, R37, R43, R52-R55,
// R89-R91, TD9; rulings D14, D16, D17, D18; WI #359), Key `mind-map-view`.
//
// The top bar, the map area (Key `mind-map-canvas`: A3's painter under the
// viewport transform, one transparent box per visible node, the cluster and
// the banners) and the status bar. Later layers mount at the lines marked
// `MOUNT`: A6 (#360), A8 (#362), drag (#375), find (#376), export (#377).

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../db.dart';
import '../../mind_map/mind_map_document.dart';
import '../../mind_map/mind_map_edits.dart';
import '../../mind_map/mind_map_layout.dart';
import '../../mind_map/mind_map_paint.dart';
import '../../mind_map/mind_map_semantics.dart';
import '../../mind_map/mind_map_view_state.dart';
import '../../state/clock.dart';
import '../../state/editor_controller.dart';
import '../../state/mind_map_animation_config.dart';
import '../../state/mind_map_controller.dart';
import '../../state/mind_map_find_state.dart';
import '../../state/mind_map_view_providers.dart';
import '../../state/note_reveal.dart';
import '../../state/tabs_state.dart' show NoteTab;
import '../../state/today_state.dart';
import '../../state/vault_access_state.dart';
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../editor/note_menu.dart' show NoteDeleteError;
import '../inline_error.dart';
import 'mind_map_cards.dart';
import 'mind_map_cluster.dart';
import 'mind_map_conflict_banner.dart';
import 'mind_map_drag_layer.dart';
import 'mind_map_editing_layer.dart';
import 'mind_map_export_menu.dart';
import 'mind_map_find_bar.dart';
import 'mind_map_find_host.dart';
import 'mind_map_key_hints.dart' show MindMapEditingHint;
import 'mind_map_key_map.dart';
import 'mind_map_node_chips.dart';
import 'mind_map_reveal.dart';
import 'mind_map_status_bar.dart';
import 'mind_map_text_badge.dart';
import 'mind_map_top_bar.dart';

/// Every `layoutMindMap` run the Map view makes (TD9: a pan or a zoom runs
/// none). A test-only work counter, never read by production code.
int debugMindMapLayoutRuns = 0;

/// Builds the Map view's text measurer for a text scale (A3 AC23 / L-C2-Q2
/// precedent; WI #376's board goldens). Tests override it to lay out with
/// board text widths; null (the default) measures with
/// `mindMapTextMeasurer(MindMapMetrics.desktop)`.
@visibleForTesting
final mindMapMeasurerOverrideProvider =
    Provider<MindMapMeasurer Function(TextScaler textScaler)?>((ref) => null);

/// How long a node a live change added glows (pack 359, lead default),
/// timed on `clockProvider`.
const kMindMapGlowDuration = Duration(seconds: 3);

/// How long the glow then takes to fade out (pack 359).
const kMindMapGlowFade = Duration(milliseconds: 300);

/// How far a mouse press on empty space moves before it draws a selection
/// box; below it the press is a click that clears the selection.
const kMindMapBoxSlop = 4.0;

/// A ⌘-scroll of this many pixels doubles (or halves) the zoom.
const _wheelPixelsPerDoubling = 200.0;

/// Whether keyboard focus is nowhere useful: none, a scope, or a node whose
/// widget is gone (it was in the view just switched away from).
bool mindMapFocusLost() {
  final focus = FocusManager.instance.primaryFocus;
  if (focus == null || focus is FocusScopeNode) return true;
  final context = focus.context;
  return context == null || !context.mounted;
}

/// The Map view of mind map note [noteId], shown in the tab [tabId] (a note
/// tab on the note by default).
class MindMapView extends ConsumerStatefulWidget {
  const MindMapView({super.key, required this.noteId, this.tabId});

  final String noteId;

  /// The [mindMapModeKey] of the tab whose Map/Text mode the view switches
  /// (TD7).
  final String? tabId;

  @override
  ConsumerState<MindMapView> createState() => _MindMapViewState();
}

class _MindMapViewState extends ConsumerState<MindMapView>
    with TickerProviderStateMixin {
  late final AnimationController _reflow = AnimationController(vsync: this);
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: kMindMapGlowFade,
  );
  final _focus = FocusNode(debugLabel: 'mind-map');
  final _badgeLink = LayerLink();

  /// Centres Find's current match (#376).
  late final _findCentring = MindMapFindCentring(this);

  TextScaler? _scaler;
  MindMapMeasurer? _measurer;

  /// The document and view state [_target] was laid out from.
  MindMapDocument? _laidDoc;
  MindMapViewState? _laidView;

  /// The view state [_target] was laid out with: [_laidView], with a fold
  /// Find opened for its current match unfolded (#376, D11).
  MindMapViewState? _laidShown;

  /// The layout of what the controller shows.
  MindMapLayout? _target;

  /// Where a running reflow started; null when none runs.
  MindMapLayout? _from;

  /// The map area's size at the last build.
  Size? _size;
  bool _firstShowScheduled = false;

  /// The editor's `externalRevision` the view has accounted for.
  int _seenRevision = 0;

  /// The controller's `refusalSeq` the view has shown a snackbar for.
  int _seenRefusals = 0;

  /// Node-text paths of the nodes a live change added (R53), glowing.
  Set<String> _glow = const {};
  Timer? _glowTimer;

  /// The node whose note marker is hovered (D3-09).
  String? _noteHover;
  bool _badgeHover = false;
  bool _tipHover = false;

  /// The root of the branch #375's drag layer drags, dimmed in place.
  String? _dragged;

  /// The viewport and the focal point a pan or pinch started at.
  MindMapViewport? _gestureStart;
  Offset? _gestureFocal;

  /// A mouse press on empty space: where it went down, the selection a ⇧
  /// press adds to, and the box once it moved past [kMindMapBoxSlop].
  int? _boxPointer;
  Offset? _boxDown;
  List<List<int>> _boxBase = const [];
  Rect? _box;

  String get _noteId => widget.noteId;
  String get _tabId => widget.tabId ?? NoteTab(_noteId).tabId;
  MindMapController get _map =>
      ref.read(mindMapControllerProvider(_noteId).notifier);
  MindMapViewportController get _viewport =>
      ref.read(mindMapViewportProvider(_noteId).notifier);

  @override
  void initState() {
    super.initState();
    _seenRevision = ref.read(editorControllerProvider).externalRevision;
    _reflow.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        setState(() => _from = null);
      }
    });
    _fade.addStatusListener((status) {
      if (status == AnimationStatus.completed) _endGlow();
    });
    _seenRefusals = ref
        .listenManual<MindMapControllerState>(
          mindMapControllerProvider(_noteId),
          _onMap,
        )
        .read()
        .refusalSeq;
    ref.listenManual<MindMapFindState>(
      mindMapFindStateProvider(_noteId),
      _onFind,
    );
    // A change from elsewhere that moved nothing on the map: account for
    // it after this notification, so the map listener above still sees it
    // whichever of the two runs first.
    ref.listenManual<int>(
      editorControllerProvider.select((e) => e.externalRevision),
      (_, _) => scheduleMicrotask(() {
        if (mounted) {
          _seenRevision = ref.read(editorControllerProvider).externalRevision;
        }
      }),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && mindMapFocusLost()) _focus.requestFocus();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scaler = MediaQuery.textScalerOf(context);
    if (scaler == _scaler && _target != null) return;
    _scaler = scaler;
    final override = ref.read(mindMapMeasurerOverrideProvider);
    _measurer = override != null
        ? override(scaler)
        : mindMapTextMeasurer(MindMapMetrics.desktop, textScaler: scaler);
    _relayout(ref.read(mindMapControllerProvider(_noteId)), animate: false);
  }

  @override
  void dispose() {
    _glowTimer?.cancel();
    _findCentring.dispose();
    _reflow.dispose();
    _fade.dispose();
    _focus.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- layout

  /// What is drawn now: the target, or the reflow between the two.
  MindMapLayout get _shown {
    final from = _from;
    final target = _target!;
    if (from == null) return target;
    return lerpLayout(from, target, Curves.easeInOut.transform(_reflow.value));
  }

  /// Lays out [ms] (TD9: only when its document, view state or the text
  /// scale changed). [animate]: reflow from what is drawn over the
  /// configured duration (R37), unless motion is reduced (D18), and keep
  /// the selected node in view.
  void _relayout(MindMapControllerState ms, {required bool animate}) {
    final measurer = _measurer;
    if (measurer == null) return;
    final shown = _findView(ms);
    final layout = layoutMindMap(
      ms.doc,
      shown.forDocument(ms.doc),
      MindMapMetrics.desktop,
      measurer,
    );
    debugMindMapLayoutRuns++;
    _laidDoc = ms.doc;
    _laidView = ms.viewState;
    _laidShown = shown;
    final previous = _target;
    final drawn = previous == null ? null : _shown;
    _target = layout;
    final duration = ref.read(mindMapAnimationConfigProvider).reflowDuration;
    final reduced =
        MediaQuery.reduceMotionOf(context) ||
        MediaQuery.disableAnimationsOf(context);
    if (animate && drawn != null && duration > Duration.zero && !reduced) {
      _from = drawn;
      _reflow.duration = duration;
      _reflow.forward(from: 0);
    } else {
      _from = null;
      _reflow.stop();
    }
    if (!animate) return;
    final size = _size;
    final selection = ms.selection;
    if (size != null) _viewport.attach(size: size, layout: layout);
    if (previous != null) {
      // Only the selected node is kept in view, by the least pan (R37). A
      // live change never pans or zooms to show its new nodes: they glow
      // where they are (R53, lead ruling Q1).
      final card = selection == null ? null : layout.nodes[_keyOf(selection)];
      if (card != null) _viewport.keepInView(card.rect);
    }
    setState(() {});
  }

  void _onMap(MindMapControllerState? previous, MindMapControllerState next) {
    if (!identical(next.doc, _laidDoc) ||
        !identical(next.viewState, _laidView)) {
      final revision = ref.read(editorControllerProvider).externalRevision;
      final external = revision != _seenRevision;
      _seenRevision = revision;
      if (external && previous != null && !identical(next.doc, _laidDoc)) {
        _glowNew(previous.doc, next.doc);
      }
      _relayout(next, animate: true);
    }
    // Every refused attempt raises refusalSeq (R54, R55, lead ruling Q2);
    // only the R55 refusal carries a message, so a read-only refusal shows
    // no snackbar.
    if (next.refusalSeq > _seenRefusals) {
      _seenRefusals = next.refusalSeq;
      final message = next.refusal;
      if (message != null) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text(message)));
      }
    }
  }

  // ------------------------------------------------------- find (#376)

  /// The view state to lay out [ms] with: a fold Find opened for its
  /// current match shows unfolded (R41), never in the controller (D11).
  MindMapViewState _findView(MindMapControllerState ms) => mindMapFindViewState(
    ref.read(mindMapFindStateProvider(_noteId)),
    ms.doc,
    ms.viewState,
  );

  /// Find moved: lay out again when the folds it opens changed, and centre
  /// the current match in the map area when the person moved to it (R40;
  /// at once under Reduce Motion or Remove animations, D18).
  void _onFind(MindMapFindState? before, MindMapFindState after) {
    final ms = ref.read(mindMapControllerProvider(_noteId));
    if (!mindMapSameFolds(_findView(ms), _laidShown)) {
      _relayout(ms, animate: true);
    }
    final path = after.current;
    final size = _size;
    final card = path == null ? null : _target?.nodes[_keyOf(path)];
    if (after.moves == before?.moves || card == null || size == null) return;
    final now = _now();
    final reduced =
        MediaQuery.reduceMotionOf(context) ||
        MediaQuery.disableAnimationsOf(context);
    _findCentring.centre(
      from: now,
      to: mindMapFindCentred(now, card.rect, Offset.zero & size),
      duration: reduced
          ? Duration.zero
          : ref.read(mindMapAnimationConfigProvider).reflowDuration,
      set: _viewport.set,
    );
  }

  // ------------------------------------------------------------ live glow

  static String _pathKey(MindMapNode node) => node.textPath.join('\u0000');

  /// Glows the nodes of [after] that [before] did not have (R53), for
  /// [kMindMapGlowDuration] on the app clock, then fades them out.
  void _glowNew(MindMapDocument before, MindMapDocument after) {
    final old = {for (final n in before.nodes) _pathKey(n)};
    final added = {
      for (final n in after.nodes)
        if (!old.contains(_pathKey(n))) _pathKey(n),
    };
    if (added.isEmpty) return;
    _glowTimer?.cancel();
    _fade.value = 0;
    _glow = added;
    final clock = ref.read(clockProvider);
    _glowTimer = clock.after(kMindMapGlowDuration, () {
      if (!mounted) return;
      final reduced =
          MediaQuery.reduceMotionOf(context) ||
          MediaQuery.disableAnimationsOf(context);
      if (reduced) {
        _endGlow();
        return;
      }
      // The fade draws on the frame clock; the app clock ends it, so the
      // glow is gone once its duration and the fade have passed.
      _fade.forward(from: 0);
      _glowTimer = clock.after(kMindMapGlowFade, _endGlow);
    });
  }

  void _endGlow() {
    _glowTimer?.cancel();
    _glowTimer = null;
    if (!mounted || _glow.isEmpty) return;
    setState(() {
      _glow = const {};
      _fade.value = 0;
    });
  }

  /// The index keys of the glowing nodes in [layout].
  Set<String> _glowKeys(MindMapLayout layout) => {
    if (_glow.isNotEmpty)
      for (final card in layout.nodes.values)
        if (_glow.contains(_pathKey(card.node))) card.key,
  };

  // --------------------------------------------------------------- actions

  static String _keyOf(List<int> path) => path.isEmpty ? 'c' : path.join('.');

  /// A click on a node selects it; with ⇧ it is added to the selection or
  /// taken out of it.
  void _select(List<int> path) {
    if (HardwareKeyboard.instance.isShiftPressed) {
      _map.toggleSelected(path);
    } else {
      _map.select(path);
    }
    _focus.requestFocus();
  }

  void _clearSelection() {
    _map.clearSelection();
    _focus.requestFocus();
  }

  /// Switches the tab to Text view; with [offset], reveals that place of
  /// the editor's body there (R10, R52).
  void _showText({int? offset}) {
    final content = ref.read(editorControllerProvider).contentMd;
    ref.read(mindMapViewModeProvider(_tabId).notifier).state =
        MindMapViewMode.text;
    if (offset == null) return;
    ref
        .read(noteRevealProvider.notifier)
        .request(mindMapRevealAt(_noteId, content, offset));
  }

  /// The current viewport: the stored one, else the fit the first show
  /// takes.
  MindMapViewport _now() =>
      ref.read(mindMapViewportProvider(_noteId)) ??
      _viewport.fitted ??
      const MindMapViewport();

  // A mouse drag on empty space draws a selection box; a mouse drag on the
  // central node pans. Touch keeps panning and pinching on empty space.

  void _onBoxDown(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.mouse ||
        event.buttons != kPrimaryButton) {
      return;
    }
    final ms = ref.read(mindMapControllerProvider(_noteId));
    _boxPointer = event.pointer;
    _boxDown = event.localPosition;
    _boxBase = !HardwareKeyboard.instance.isShiftPressed
        ? const []
        : ms.multiSelection.isNotEmpty
        ? ms.multiSelection
        : [?ms.selection];
    _box = null;
  }

  void _onBoxMove(PointerMoveEvent event) {
    final down = _boxDown;
    if (event.pointer != _boxPointer || down == null) return;
    if (_box == null &&
        (event.localPosition - down).distance < kMindMapBoxSlop) {
      return;
    }
    final box = Rect.fromPoints(down, event.localPosition);
    setState(() => _box = box);
    final vp = _now();
    final hit = [
      for (final card in _shown.nodes.values)
        if (card.opacity > 0 && vp.toView(card.rect).overlaps(box))
          card.node.indexPath,
    ];
    final ms = ref.read(mindMapControllerProvider(_noteId));
    if (_boxBase.isEmpty && hit.isEmpty) {
      if (ms.selection != null) _map.clearSelection();
      return;
    }
    _map.selectMany([..._boxBase, ...hit]);
  }

  void _onBoxUp(PointerUpEvent event) {
    if (event.pointer != _boxPointer) return;
    final drew = _box != null;
    _endBox();
    // A click (no box) clears the selection.
    if (!drew) _map.clearSelection();
    _focus.requestFocus();
  }

  void _endBox() {
    _boxPointer = null;
    _boxDown = null;
    _boxBase = const [];
    if (_box != null) setState(() => _box = null);
  }

  void _onCentralPanStart(DragStartDetails details) {
    _gestureStart = _now();
    _gestureFocal = details.globalPosition;
  }

  /// A drag on the central node pans the map (TD9: no layout).
  void _onCentralPanUpdate(DragUpdateDetails details) {
    final start = _gestureStart;
    final focal = _gestureFocal;
    if (start == null || focal == null) return;
    _viewport.set(
      MindMapViewport(
        offset: start.offset + details.globalPosition - focal,
        zoom: start.zoom,
      ),
    );
  }

  void _onCentralPanEnd(DragEndDetails details) {
    _gestureStart = null;
    _gestureFocal = null;
  }

  void _onScaleStart(ScaleStartDetails details) {
    _gestureStart = _now();
    _gestureFocal = details.localFocalPoint;
  }

  /// A touch drag on empty space pans; a pinch zooms about its focal point
  /// (TD9: no layout).
  void _onScaleUpdate(ScaleUpdateDetails details) {
    final start = _gestureStart;
    final focal = _gestureFocal;
    if (start == null || focal == null) return;
    final zoom = clampMindMapZoom(start.zoom * details.scale);
    _viewport.set(
      MindMapViewport(
        offset: details.localFocalPoint - start.toMap(focal) * zoom,
        zoom: zoom,
      ),
    );
  }

  void _onScaleEnd(ScaleEndDetails details) {
    _gestureStart = null;
    _gestureFocal = null;
  }

  // A trackpad's two-finger scroll and pinch arrive as pan-zoom events. The
  // map area's Listener takes them wherever the pointer is, over a node box
  // too (the background's scale recognizer would only see them on empty
  // space, so it ignores the trackpad).

  void _onPanZoomStart(PointerPanZoomStartEvent event) {
    _gestureStart = _now();
    _gestureFocal = event.localPosition;
  }

  void _onPanZoomUpdate(PointerPanZoomUpdateEvent event) {
    final start = _gestureStart;
    final focal = _gestureFocal;
    if (start == null || focal == null) return;
    final zoom = clampMindMapZoom(start.zoom * event.scale);
    // `pan`, not `localPan`: the map area is only translated from the
    // screen, and `localPan` subtracts that translation from the pan.
    _viewport.set(
      MindMapViewport(
        offset: event.localPosition + event.pan - start.toMap(focal) * zoom,
        zoom: zoom,
      ),
    );
  }

  void _onPanZoomEnd(PointerPanZoomEndEvent event) {
    _gestureStart = null;
    _gestureFocal = null;
  }

  /// A mouse wheel pans; with ⌘ it zooms about the pointer.
  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (e) {
      final scroll = e as PointerScrollEvent;
      final now = _now();
      if (HardwareKeyboard.instance.isMetaPressed) {
        final factor = math.pow(
          2,
          -scroll.scrollDelta.dy / _wheelPixelsPerDoubling,
        );
        _viewport.zoomAt(scroll.localPosition, now.zoom * factor);
      } else {
        _viewport.set(
          MindMapViewport(
            offset: now.offset - scroll.scrollDelta,
            zoom: now.zoom,
          ),
        );
      }
    });
  }

  // ----------------------------------------------------------------- build

  // A6 (#360): the key map wraps the map's focus node (D13). Later layers
  // add keys through its `shortcuts` / `actions`.
  @override
  Widget build(BuildContext context) =>
      MindMapKeyMap(shortcuts: mindMapLinkShortcuts, child: _view(context));

  Widget _view(BuildContext context) {
    final ms = ref.watch(mindMapControllerProvider(_noteId));
    final stored = ref.watch(mindMapViewportProvider(_noteId));
    // #376: Find's matches and current match repaint the map.
    ref.watch(mindMapFindStateProvider(_noteId));
    final editor = ref.watch(
      editorControllerProvider.select(
        (e) => (
          status: e.status,
          error: e.errorMessage,
          hunks: e.conflictHunks,
          title: e.title,
          content: e.contentMd,
        ),
      ),
    );
    final canWrite = ref.watch(vaultAccessProvider)?.canWrite == true;
    final shownNote = watchVaultValue(ref, editorNoteAsyncProvider, null);
    final Note? note = shownNote?.id == _noteId ? shownNote : null;
    final conflict = editor.status == SaveStatus.conflict;
    final hunk = conflict && editor.hunks.isNotEmpty
        ? editor.hunks.first
        : null;
    final live = hunk == null
        ? null
        : MindMapDocument.parse(editor.title, editor.content);
    final badgeShown = !ms.doc.offMap.isEmpty;

    return Focus(
      focusNode: _focus,
      child: Container(
        key: const Key('mind-map-view'),
        color: OmColors.surface0,
        child: Stack(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                MindMapTopBar(
                  title: ms.doc.title,
                  note: note,
                  badge: badgeShown
                      ? CompositedTransformTarget(
                          link: _badgeLink,
                          child: MindMapTextBadge(
                            onTap: () =>
                                _showText(offset: ms.doc.offMap.offset),
                            onHover: (on) => setState(() => _badgeHover = on),
                          ),
                        )
                      : null,
                  layoutStyle: ms.viewState.layout,
                  canWrite: canWrite,
                  onLayout: (style) => _map.run(SetLayout(style)),
                  onMode: (mode) =>
                      ref.read(mindMapViewModeProvider(_tabId).notifier).state =
                          mode,
                  // MOUNT #376 (Find in map): the Find button here, its layer in the map area.
                  // MOUNT #377 (Export): the Export button here.
                  actions: [
                    MindMapFindButton(noteId: _noteId),
                    // #377: Export.
                    MindMapExportButton(noteId: _noteId, title: ms.doc.title),
                  ],
                ),
                Expanded(
                  child: _canvas(
                    ms,
                    stored,
                    canWrite: canWrite,
                    banner: hunk == null
                        ? null
                        : MindMapConflictBanner(
                            name: mindMapConflictName(live!, hunk),
                            onResolve: () => _showText(
                              offset: mindMapLineOffset(live, hunk.localStart),
                            ),
                            onReload: () => ref
                                .read(editorControllerProvider.notifier)
                                .reloadFromServer(),
                          ),
                    error: conflict ? null : editor.error,
                  ),
                ),
                MindMapStatusBar(
                  status: editor.status,
                  editing: ms.editing != null,
                  nodeCount: 1 + ms.doc.nodes.length,
                  trailing: ms.editing != null
                      ? const MindMapEditingHint()
                      : null,
                ),
              ],
            ),
            if (badgeShown && (_badgeHover || _tipHover))
              Positioned(
                left: 0,
                top: 0,
                child: CompositedTransformFollower(
                  link: _badgeLink,
                  showWhenUnlinked: false,
                  targetAnchor: Alignment.bottomLeft,
                  child: MouseRegion(
                    onEnter: (_) => setState(() => _tipHover = true),
                    onExit: (_) => setState(() => _tipHover = false),
                    child: Padding(
                      // The gap under the badge stays part of the hover.
                      padding: const EdgeInsets.only(top: 8),
                      child: MindMapTextBadgeTooltip(
                        offMap: ms.doc.offMap,
                        onShowText: () =>
                            _showText(offset: ms.doc.offMap.offset),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _canvas(
    MindMapControllerState ms,
    MindMapViewport? stored, {
    required bool canWrite,
    required Widget? banner,
    required String? error,
  }) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      _size = size;
      final target = _target;
      if (target == null) return const SizedBox.expand();
      _viewport.attach(size: size, layout: target);
      if (stored == null && !_firstShowScheduled) {
        _firstShowScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _firstShowScheduled = false;
          if (mounted) _viewport.showFirst();
        });
      }
      final vp = stored ?? _viewport.fitted!;
      return Listener(
        onPointerSignal: _onPointerSignal,
        onPointerPanZoomStart: _onPanZoomStart,
        onPointerPanZoomUpdate: _onPanZoomUpdate,
        onPointerPanZoomEnd: _onPanZoomEnd,
        child: ClipRect(
          child: SizedBox.expand(
            key: const Key('mind-map-canvas'),
            child: AnimatedBuilder(
              animation: Listenable.merge([_reflow, _fade]),
              builder: (context, _) =>
                  _area(ms, vp, size, canWrite, banner, error),
            ),
          ),
        ),
      );
    },
  );

  Widget _area(
    MindMapControllerState ms,
    MindMapViewport vp,
    Size size,
    bool canWrite,
    Widget? banner,
    String? error,
  ) {
    final layout = _shown;
    final glow = _glowKeys(layout);
    final selected = ms.selection;
    // #376: Find's match looks on top of the selection's (R42).
    final decorations = mindMapFindDecorations(
      MindMapDecorations(
        selected: selected == null ? null : _keyOf(selected),
        alsoSelected: {
          for (final path in ms.multiSelection)
            if (selected == null || _keyOf(path) != _keyOf(selected))
              _keyOf(path),
        },
        editing: ms.editing == null ? null : _keyOf(ms.editing!.path),
        dimmed: _dragged,
        glow: glow,
      ),
      ref.read(mindMapFindStateProvider(_noteId)),
      ms.doc,
    );
    final style = MindMapPaintStyle.standard.withTextScaler(
      _scaler ?? TextScaler.noScaling,
    );
    final hovered = _noteHover == null ? null : layout.nodes[_noteHover];
    final firstGlow = layout.nodes.values
        .where((c) => glow.contains(c.key))
        .firstOrNull;
    return Stack(
      children: [
        Positioned.fill(
          child: Listener(
            onPointerDown: _onBoxDown,
            onPointerMove: _onBoxMove,
            onPointerUp: _onBoxUp,
            onPointerCancel: (event) {
              if (event.pointer == _boxPointer) _endBox();
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down,
              // The trackpad goes through the map area's Listener; the mouse
              // through the Listener above (selection box, click).
              supportedDevices: const {
                PointerDeviceKind.touch,
                PointerDeviceKind.stylus,
                PointerDeviceKind.invertedStylus,
                PointerDeviceKind.unknown,
              },
              onTap: _clearSelection,
              onScaleStart: _onScaleStart,
              onScaleUpdate: _onScaleUpdate,
              onScaleEnd: _onScaleEnd,
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _MapPainter(
                    layout: layout,
                    style: style,
                    decorations: decorations,
                    viewport: vp,
                    fade: _fade.value,
                  ),
                ),
              ),
            ),
          ),
        ),
        for (final card in layout.nodes.values)
          Positioned.fromRect(
            rect: vp.toView(card.rect),
            child: _NodeBox(
              key: Key('mind-map-node-${card.key}'),
              card: card,
              zoom: vp.zoom,
              selected: decorations.isSelected(card.key),
              onSelect: () => _select(card.node.indexPath),
              onPanStart: card.node.indexPath.isEmpty
                  ? _onCentralPanStart
                  : null,
              onPanUpdate: _onCentralPanUpdate,
              onPanEnd: _onCentralPanEnd,
              onNoteHover: (on) => setState(
                () => _noteHover = on
                    ? card.key
                    : (_noteHover == card.key ? null : _noteHover),
              ),
            ),
          ),
        if (_box case final box?)
          Positioned.fromRect(
            rect: box,
            child: IgnorePointer(
              child: DecoratedBox(
                key: const Key('mind-map-selection-box'),
                decoration: BoxDecoration(
                  color: OmColors.accent.withValues(alpha: 0.10),
                  border: Border.all(
                    color: OmColors.accent.withValues(alpha: 0.7),
                  ),
                ),
              ),
            ),
          ),
        // MOUNT A6 (#360): edit field, key map, node menu, "+" handle and key hints.
        MindMapEditingLayer(
          noteId: _noteId,
          layout: layout,
          viewport: vp,
          focusNode: _focus,
        ),
        // MOUNT A8 (#362): task box and link chip presses, link picker.
        MindMapLinksLayer(
          noteId: _noteId,
          layout: layout,
          viewport: vp,
          focusNode: _focus,
        ),
        // MOUNT #375 (drag): the drag layer over the node boxes.
        MindMapDragLayer(
          trigger: MindMapDragTrigger.pressAfterSlop,
          noteId: _noteId,
          layout: layout,
          viewport: vp,
          measurer: _measurer,
          enabled: canWrite,
          onDragChanged: (key) => setState(() => _dragged = key),
        ),
        // MOUNT #376 (Find in map): the Find menu items and the folded-match hint.
        MindMapFindLayer(
          key: const ValueKey('mind-map-find-layer'),
          noteId: _noteId,
          tabId: _tabId,
        ),
        if (firstGlow != null)
          _liveLabel(vp.toView(firstGlow.rect), firstGlow.side, size),
        if (hovered != null && hovered.node.hasNote)
          _noteCard(hovered, vp.toView(hovered.rect), size),
        Positioned(
          left: 16,
          right: 16,
          top: 8,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ?banner,
              // A failed Delete note or Read-only for agents from the map's
              // More menu.
              NoteDeleteError(noteId: _noteId),
              if (error != null)
                InlineError(
                  message: error,
                  onDismiss: ref
                      .read(editorControllerProvider.notifier)
                      .dismissError,
                ),
              // #376: the Find bar, 12 below the top bar, 16 from the right.
              MindMapFindBar(
                key: const ValueKey('mind-map-find-bar-slot'),
                noteId: _noteId,
                padding: const EdgeInsets.only(top: 4),
                onClosed: _focus.requestFocus,
              ),
            ],
          ),
        ),
        Positioned(
          right: 16,
          bottom: 14,
          child: MindMapCluster(
            zoom: vp.zoom,
            onUndo: ms.canUndo && canWrite ? _map.undo : null,
            onZoomIn: _viewport.zoomIn,
            onZoomOut: _viewport.zoomOut,
            onFit: _viewport.zoomToFit,
          ),
        ),
      ],
    );
  }

  /// The live-update label 14 px outside the node, vertically centred
  /// (D3-16), fading with the glow.
  Widget _liveLabel(Rect card, MindMapSide side, Size size) {
    final label = Opacity(
      opacity: 1 - _fade.value,
      child: const MindMapLiveLabel(),
    );
    return side == MindMapSide.left
        ? Positioned(
            right: size.width - card.left + 14,
            top: card.center.dy - 10,
            child: IgnorePointer(child: label),
          )
        : Positioned(
            left: card.right + 14,
            top: card.center.dy - 10,
            child: IgnorePointer(child: label),
          );
  }

  /// The note card 14 px under the hovered node, left-aligned to it and
  /// kept 8 px inside the map area (D3-09).
  Widget _noteCard(MindMapNodeLayout card, Rect rect, Size size) {
    final left = math.max(
      8.0,
      math.min(rect.left, size.width - 8 - kMindMapNoteCardWidth),
    );
    return Positioned(
      left: left,
      top: rect.bottom + 14,
      child: IgnorePointer(child: MindMapNoteCard(lines: card.node.noteLines)),
    );
  }
}

/// One visible node's transparent box at its card rect (D14): a press
/// selects (R25); the note marker shows the note card on hover. Its
/// semantics read the node and whether it is selected (R89). With
/// [onPanStart] (the central node) a drag on it pans the map.
class _NodeBox extends StatelessWidget {
  const _NodeBox({
    super.key,
    required this.card,
    required this.zoom,
    required this.selected,
    required this.onSelect,
    required this.onNoteHover,
    this.onPanStart,
    this.onPanUpdate,
    this.onPanEnd,
  });

  final MindMapNodeLayout card;
  final double zoom;

  /// The node is the selection: read as selected, not only drawn (R89).
  final bool selected;
  final VoidCallback onSelect;
  final ValueChanged<bool> onNoteHover;
  final GestureDragStartCallback? onPanStart;
  final GestureDragUpdateCallback? onPanUpdate;
  final GestureDragEndCallback? onPanEnd;

  @override
  Widget build(BuildContext context) {
    final marker = card.node.hasNote ? _markerRect() : null;
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: mindMapNodeLabel(card),
      onTap: onSelect,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: onSelect,
        // The map follows the pointer from where it went down.
        dragStartBehavior: DragStartBehavior.down,
        onPanStart: onPanStart,
        onPanUpdate: onPanStart == null ? null : onPanUpdate,
        onPanEnd: onPanStart == null ? null : onPanEnd,
        child: MouseRegion(
          cursor: onPanStart == null
              ? MouseCursor.defer
              : SystemMouseCursors.grab,
          child: Stack(
            children: [
              if (marker != null)
                Positioned.fromRect(
                  rect: marker,
                  child: MouseRegion(
                    onEnter: (_) => onNoteHover(true),
                    onExit: (_) => onNoteHover(false),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// The note marker glyph's box in this box's coordinates, a little larger
  /// than the 13 px glyph (pack _common.md: before the trailing pad, or
  /// before the fold badge).
  Rect _markerRect() {
    final metrics = MindMapMetrics.desktop;
    final rect = card.rect;
    final hidden = card.hiddenCount;
    final right = hidden > 0
        ? rect.right -
              MindMapMetrics.badgeTrailing -
              metrics.badgeWidth(hidden) -
              MindMapMetrics.badgeGap
        : rect.right - metrics.of(card.role).padX;
    final size = metrics.markerIconSize;
    final glyph = Rect.fromLTWH(
      right - size - rect.left,
      rect.height / 2 - size / 2,
      size,
      size,
    ).inflate(3);
    return Rect.fromLTRB(
      glyph.left * zoom,
      glyph.top * zoom,
      glyph.right * zoom,
      glyph.bottom * zoom,
    );
  }
}

/// A3's painter under the viewport transform (TD9: a pan or a zoom only
/// repaints). While a live update's glow fades ([fade] above 0) the glowing
/// map is drawn over the plain one at the fading opacity.
class _MapPainter extends CustomPainter {
  _MapPainter({
    required this.layout,
    required this.style,
    required this.decorations,
    required this.viewport,
    required this.fade,
  });

  final MindMapLayout layout;
  final MindMapPaintStyle style;
  final MindMapDecorations decorations;
  final MindMapViewport viewport;
  final double fade;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(viewport.offset.dx, viewport.offset.dy);
    canvas.scale(viewport.zoom);
    if (fade <= 0 || decorations.glow.isEmpty) {
      paintMindMap(canvas, layout, style, decorations: decorations);
    } else {
      paintMindMap(
        canvas,
        layout,
        style,
        // #376: everything but the glow, Find's looks included.
        decorations: mindMapWithoutGlow(decorations),
      );
      canvas.saveLayer(
        null,
        Paint()..color = Color.fromRGBO(0, 0, 0, 1 - math.min(1, fade)),
      );
      paintMindMap(canvas, layout, style, decorations: decorations);
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MapPainter old) =>
      !identical(old.layout, layout) ||
      old.viewport != viewport ||
      old.fade != fade ||
      old.decorations.selected != decorations.selected ||
      old.decorations.editing != decorations.editing ||
      old.decorations.dimmed != decorations.dimmed ||
      !_sameSet(old.decorations.glow, decorations.glow) ||
      !mindMapSameFindLooks(old.decorations, decorations) ||
      old.style.textScaler != style.textScaler;

  static bool _sameSet(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);
}
