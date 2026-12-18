// The phone map host (WI #372, Spec #349 R37, R39, R43, R45, R47, R52-R55,
// R61, R89, R91, TD9; rulings D3, D14, D17, D18), Key `mind-map-view`.
//
// A3's painter under the viewport ([mindMapViewportProvider], D17), one
// semantics box per laid-out node (Key `mind-map-node-<index path>`), the
// touch gestures, the conflict banner and the selection sheet. Later layers
// mount at the lines marked `MOUNT`: #373 (edit field), #374 (snackbar),
// #375 (drag layer) and #376 (Find bar).

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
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
import '../../state/mobile/mobile_map_chrome.dart';
import '../../state/mobile/note_actions_state.dart';
import '../../state/note_title_lookup.dart';
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../vault_access/vault_scoped.dart';
import '../../widgets/mind_map/mind_map_cards.dart' show MindMapLiveLabel;
import '../../widgets/mind_map/mind_map_drag_layer.dart';
import '../../widgets/mind_map/mind_map_find_bar.dart';
import '../../widgets/mind_map/mind_map_key_map.dart' show MindMapKeyIntent;
import '../../widgets/mind_map/mind_map_node_chips.dart'
    show mindMapLinkShortcuts;
import '../../widgets/mind_map/mind_map_reveal.dart' show mindMapConflictName;
import '../editor/mobile_editor.dart' show mobileEditorReadOnlyProvider;
import '../markdown/link_actions.dart';
import '../note/note_actions.dart' show mobileCreateNote, showMobileWriteError;
import 'mobile_map_banner.dart';
import 'mobile_map_edit.dart';
import 'mobile_map_link_picker.dart';
import 'mobile_map_move.dart' show mobileMapMoveActions;
import 'mobile_map_sheet.dart';
import 'mobile_map_slots.dart';
import 'mobile_map_snackbar.dart';

/// Builds the phone map's text measurer for a text scale (A3 AC23
/// precedent). Tests override it to lay out with board text widths; null
/// (the default) measures with `mindMapTextMeasurer(MindMapMetrics.phone)`.
/// Read once per text scale, like the default measurer.
@visibleForTesting
final mobileMapMeasurerOverrideProvider =
    Provider<MindMapMeasurer Function(TextScaler textScaler)?>((ref) => null);

/// A tap selects the nearest card at most this far away (R61, D14), in
/// screen points; farther from every card it clears the selection.
const kMobileMapTapSlop = 22.0;

/// How long a node a live change added glows (pack 359), timed on
/// `clockProvider`, and how long the glow then takes to fade.
const kMobileMapGlowDuration = Duration(seconds: 3);
const kMobileMapGlowFade = Duration(milliseconds: 300);

/// The task box and link chip take their press with this much slop round
/// them (D14).
const _pressSlop = 4.0;

/// The Map view of map note [noteId] on the phone. [onShowText] switches the
/// note screen to Text view (the banner's Resolve).
class MobileMapView extends ConsumerStatefulWidget {
  const MobileMapView({
    super.key,
    required this.noteId,
    required this.onShowText,
  });

  final String noteId;
  final VoidCallback onShowText;

  @override
  ConsumerState<MobileMapView> createState() => _MobileMapViewState();
}

class _MobileMapViewState extends ConsumerState<MobileMapView>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _reflow = AnimationController(vsync: this);
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: kMobileMapGlowFade,
  );

  /// #376: the map's own focus (an iPad's ⌘F, ⌘G and ⇧⌘G act through it),
  /// the Find field's, and the centring of Find's current match.
  final _mapFocus = FocusNode(debugLabel: 'mobile-map');
  final _findFocus = FocusNode(debugLabel: 'mobile-map-find');
  final _findBar = GlobalKey(debugLabel: 'mobile-map-find-bar');
  bool _findTyping = false;
  bool _findRecentre = false;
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

  /// The visible map area's size at the last build: the host above the
  /// selection sheet while it is up.
  Size? _area;
  bool _firstShowScheduled = false;

  /// The node key of the selection last kept in view above the selection
  /// sheet; a selection the map opened with counts as kept, so a restored
  /// viewport stays as it was.
  String? _keptKey;

  /// The editor's `externalRevision` the view has accounted for.
  int _seenRevision = 0;

  /// The controller's `refusalSeq` the view has shown an alert for.
  int _seenRefusals = 0;

  /// Node-text paths of the nodes a live change added (R53), glowing.
  Set<String> _glow = const {};
  Timer? _glowTimer;

  /// The root of the branch #375's drag layer drags, dimmed in place.
  String? _dragged;

  /// The viewport and the focal point a pan or pinch started at.
  MindMapViewport? _gestureStart;
  Offset? _gestureFocal;

  List<NoteTitle>? _titlesFor;
  NoteTitleLookup _lookup = NoteTitleLookup.unloaded;

  /// Follows a link chip's link (R45): its note through `MobileSelection`,
  /// or the unresolved-link alert.
  late final MobileLinkActions _links = MobileLinkActions(
    this,
    lookup: () => _lookup,
    create: () {
      final blocked = ref.read(mobileWritesBlockedProvider);
      return (
        enabled: blocked == null,
        disabledHint: blocked,
        onCreate: (title) =>
            unawaited(mobileCreateNote(context, title, fromList: false)),
      );
    },
  );

  String get _noteId => widget.noteId;
  MindMapController get _map =>
      ref.read(mindMapControllerProvider(_noteId).notifier);
  MindMapViewportController get _viewport =>
      ref.read(mindMapViewportProvider(_noteId).notifier);
  bool get _readOnly => ref.read(mobileEditorReadOnlyProvider(_noteId));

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
    final opened = ref
        .listenManual<MindMapControllerState>(
          mindMapControllerProvider(_noteId),
          _onMap,
        )
        .read();
    _seenRefusals = opened.refusalSeq;
    final openedSelection = opened.selection;
    _keptKey = openedSelection == null ? null : _keyOf(openedSelection);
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
    // #376: Find's reveal and centring; the sheet hides while its field
    // has focus (L-C6-2); the map takes the keyboard focus when nothing
    // has it, so an iPad's ⌘F works.
    ref.listenManual<MindMapFindState>(
      mindMapFindStateProvider(_noteId),
      _onFind,
    );
    _findFocus.addListener(() {
      if (mounted && _findFocus.hasFocus != _findTyping) {
        setState(() => _findTyping = _findFocus.hasFocus);
        _findRecentreSoon();
      }
    });
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final focus = FocusManager.instance.primaryFocus;
      if (focus == null || focus is FocusScopeNode) _mapFocus.requestFocus();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The person's text scale (R91): a new one measures and lays out again.
    final scaler = MediaQuery.textScalerOf(context);
    if (scaler == _scaler && _target != null) return;
    _scaler = scaler;
    final override = ref.read(mobileMapMeasurerOverrideProvider);
    _measurer = override != null
        ? override(scaler)
        : mindMapTextMeasurer(MindMapMetrics.phone, textScaler: scaler);
    _relayout(ref.read(mindMapControllerProvider(_noteId)), animate: false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _glowTimer?.cancel();
    _findCentring.dispose();
    _mapFocus.dispose();
    _findFocus.dispose();
    _reflow.dispose();
    _fade.dispose();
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

  bool get _reducedMotion =>
      MediaQuery.reduceMotionOf(context) ||
      MediaQuery.disableAnimationsOf(context);

  /// Lays out [ms] (TD9: only when its document, view state or the text
  /// scale changed). [animate]: reflow from what is drawn over the
  /// configured duration (R37), unless motion is reduced (D18), and keep
  /// the selected node in the visible map area by the least pan.
  void _relayout(MindMapControllerState ms, {required bool animate}) {
    final measurer = _measurer;
    if (measurer == null) return;
    final view = _findView(ms);
    final layout = layoutMindMap(
      ms.doc,
      view.forDocument(ms.doc),
      MindMapMetrics.phone,
      measurer,
    );
    _laidDoc = ms.doc;
    _laidView = ms.viewState;
    _laidShown = view;
    final previous = _target;
    final shown = previous == null ? null : _shown;
    _target = layout;
    final duration = ref.read(mindMapAnimationConfigProvider).reflowDuration;
    if (animate &&
        shown != null &&
        duration > Duration.zero &&
        !_reducedMotion) {
      _from = shown;
      _reflow.duration = duration;
      _reflow.forward(from: 0);
    } else {
      _from = null;
      _reflow.stop();
    }
    if (!animate) return;
    final area = _area;
    if (area != null) _viewport.attach(size: area, layout: layout);
    // Only the selected node is kept in view (R37). A live change never
    // pans or zooms to show its new nodes: they glow where they are (R53,
    // lead ruling A5 Q1).
    final selection = ms.selection;
    final card = selection == null ? null : layout.nodes[_keyOf(selection)];
    if (previous != null && card != null) _viewport.keepInView(card.rect);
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
    // Every refused attempt raises refusalSeq (R54, R55, ruling A4a); only
    // the R55 refusal carries a message, shown in the phone's write-error
    // alert.
    if (next.refusalSeq > _seenRefusals) {
      _seenRefusals = next.refusalSeq;
      final message = next.refusal;
      if (message != null) unawaited(showMobileWriteError(context, message));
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
  /// the current match between the bar and the keyboard (R40, pack 376; at
  /// once under Reduce Motion, D18).
  void _onFind(MindMapFindState? before, MindMapFindState after) {
    final ms = ref.read(mindMapControllerProvider(_noteId));
    if (!mindMapSameFolds(_findView(ms), _laidShown)) {
      _relayout(ms, animate: true);
    }
    final path = after.current;
    final card = path == null ? null : _target?.nodes[_keyOf(path)];
    final visible = _findVisible();
    if (after.moves == before?.moves || card == null || visible == null) {
      return;
    }
    _centreFind(card.rect, visible);
  }

  /// Centres map rect [card] in [visible], at once under Reduce Motion.
  void _centreFind(Rect card, Rect visible) {
    final now = _now();
    _findCentring.centre(
      from: now,
      to: mindMapFindCentred(now, card, visible),
      duration: _reducedMotion
          ? Duration.zero
          : ref.read(mindMapAnimationConfigProvider).reflowDuration,
      set: _viewport.set,
    );
  }

  /// The soft keyboard rose, moved or fell (#376).
  @override
  void didChangeMetrics() => _findRecentreSoon();

  /// Centres Find's current match again once the room it centres in has
  /// changed (the field took or lost focus, so the sheet hid or showed; the
  /// keyboard rose or fell), after the frame that lays the change out:
  /// reopening Find on a kept query centres before the keyboard is up
  /// (pack 376, AC 6). Nothing once the person panned or zoomed since.
  void _findRecentreSoon() {
    if (_findRecentre || !ref.read(mindMapFindStateProvider(_noteId)).open) {
      return;
    }
    _findRecentre = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _findRecentre = false;
      if (!mounted) return;
      final path = ref.read(mindMapFindStateProvider(_noteId)).current;
      final card = path == null ? null : _target?.nodes[_keyOf(path)];
      final visible = _findVisible();
      if (card == null || visible == null || !_findCentring.holds(_now())) {
        return;
      }
      _centreFind(card.rect, visible);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// The map area Find centres in (map area coordinates): under the Find
  /// bar, above the keyboard and the selection sheet.
  Rect? _findVisible() {
    final area = _area;
    final host = context.findRenderObject();
    if (area == null || host is! RenderBox || !host.hasSize) return null;
    final bar = _findBar.currentContext?.findRenderObject();
    // Before the bar is laid out (an iPad ⌘G on a closed bar): where it
    // opens, 8 under the nav bar and 44 high.
    var top = 8.0 + 44;
    if (bar is RenderBox && bar.hasSize && bar.size.height > 0) {
      top = bar.localToGlobal(Offset(0, bar.size.height), ancestor: host).dy;
    }
    final view = View.of(context);
    final keyboard = view.viewInsets.bottom / view.devicePixelRatio;
    final screen = view.physicalSize.height / view.devicePixelRatio;
    final hostTop = host.localToGlobal(Offset.zero).dy;
    final bottom = math.min(area.height, screen - keyboard - hostTop);
    if (bottom <= top) return Offset.zero & area;
    return Rect.fromLTRB(0, top, area.width, bottom);
  }

  /// Closes Find and gives the map its keyboard focus back.
  void _closeFind() {
    ref.read(mindMapFindStateProvider(_noteId).notifier).close();
    _mapFocus.requestFocus();
  }

  /// A new selection (R37): once its sheet is up, so the map area is the
  /// part above it, pans the least to bring the selected node into that
  /// area. Runs after the frame, never inside the tree's work.
  void _keepSelectionAboveSheet(String key, {required bool sheetUp}) {
    if (key == _keptKey || !sheetUp) return;
    _keptKey = key;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final selection = ref.read(mindMapControllerProvider(_noteId)).selection;
      final layout = _target;
      final area = _area;
      if (selection == null || _keyOf(selection) != key) return;
      if (layout == null || area == null) return;
      final card = layout.nodes[key];
      if (card == null) return;
      _viewport.attach(size: area, layout: layout);
      _viewport.keepInView(card.rect);
    });
  }

  // ------------------------------------------------------------ live glow

  static String _pathKey(MindMapNode node) => node.textPath.join('\u0000');

  /// Glows the nodes of [after] that [before] did not have (R53), for
  /// [kMobileMapGlowDuration] on the app clock, then fades them out.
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
    _glowTimer = clock.after(kMobileMapGlowDuration, () {
      if (!mounted) return;
      if (_reducedMotion) {
        _endGlow();
        return;
      }
      _fade.forward(from: 0);
      _glowTimer = clock.after(kMobileMapGlowFade, _endGlow);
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

  Set<String> _glowKeys(MindMapLayout layout) => {
    if (_glow.isNotEmpty)
      for (final card in layout.nodes.values)
        if (_glow.contains(_pathKey(card.node))) card.key,
  };

  // --------------------------------------------------------------- actions

  static String _keyOf(List<int> path) => path.isEmpty ? 'c' : path.join('.');

  static bool _samePath(List<int>? a, List<int> b) {
    if (a == null || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// A tap on (or a screen reader's tap of) node [path]: it selects the
  /// node; on the node already selected it asks the edit slot (R61: a
  /// double tap is select, then edit).
  void _tapNode(List<int> path) {
    final ms = ref.read(mindMapControllerProvider(_noteId));
    if (!_samePath(ms.selection, path)) {
      _map.select(path);
      return;
    }
    final edit = ref.read(mobileMapEditSlotProvider);
    if (edit == null || _readOnly) return;
    edit(context, _noteId, path, MobileMapEditAction.edit);
  }

  /// Completes or reopens the task at [path] (R47; one undo step). The box
  /// takes the press, so the selection stays as it was (D14).
  void _toggleDone(List<int> path) => _runKeepingSelection(ToggleDone(path));

  /// Runs [command] and puts back the selection the controller's `run`
  /// moved to the command's node, so the sheet stays on the node the
  /// person acted from.
  void _runKeepingSelection(MindMapCommand command) {
    final keep = ref.read(mindMapControllerProvider(_noteId)).selection;
    _map.run(command);
    final now = ref.read(mindMapControllerProvider(_noteId)).selection;
    if (keep == null) {
      if (now != null) _map.clearSelection();
    } else if (!_samePath(now, keep)) {
      _map.select(keep);
    }
  }

  /// A tap at map-area point [p]: a task box or link chip takes it (D14),
  /// else the nearest card within [kMobileMapTapSlop] is tapped, else the
  /// selection clears.
  void _tapAt(Offset p) {
    if (_target == null) return;
    // #376: a tap on the map closes Find (pack 376) and does nothing else.
    if (ref.read(mindMapFindStateProvider(_noteId)).open) return _closeFind();
    final layout = _shown;
    final vp = _now();
    for (final card in layout.nodes.values) {
      final rect = vp.toView(card.rect);
      if (!rect.inflate(_pressSlop).contains(p)) continue;
      final box = _taskBox(card, rect, vp.zoom);
      if (box != null && box.inflate(_pressSlop).contains(p)) {
        if (!_readOnly) _toggleDone(card.node.indexPath);
        return;
      }
      final chip = _linkChip(card, rect, vp.zoom);
      if (chip != null && chip.rect.inflate(_pressSlop).contains(p)) {
        _links.openTitle(chip.target);
        return;
      }
    }
    MindMapNodeLayout? nearest;
    var best = double.infinity;
    for (final card in layout.nodes.values) {
      final d = _distance(vp.toView(card.rect), p);
      if (d < best) {
        best = d;
        nearest = card;
      }
    }
    if (nearest != null && best <= kMobileMapTapSlop) {
      _tapNode(nearest.node.indexPath);
    } else {
      _map.clearSelection();
    }
  }

  static double _distance(Rect r, Offset p) {
    final dx = math.max(math.max(r.left - p.dx, 0.0), p.dx - r.right);
    final dy = math.max(math.max(r.top - p.dy, 0.0), p.dy - r.bottom);
    return math.sqrt(dx * dx + dy * dy);
  }

  /// The task box of [card] (drawn at [rect], [zoom]), or null.
  static Rect? _taskBox(MindMapNodeLayout card, Rect rect, double zoom) {
    if (card.node.task == MindMapTask.none) return null;
    const m = MindMapMetrics.phone;
    final size = m.taskIconSize * zoom;
    return Rect.fromLTWH(
      rect.left + m.of(card.role).padX * zoom,
      rect.center.dy - size / 2,
      size,
      size,
    );
  }

  /// The chip of [card]'s first link (drawn at [rect], [zoom]) and its
  /// target title, or null (R45: a chip tap follows the node's first link).
  ({Rect rect, String target})? _linkChip(
    MindMapNodeLayout card,
    Rect rect,
    double zoom,
  ) {
    const m = MindMapMetrics.phone;
    final node = card.node;
    var x = m.of(card.role).padX;
    if (node.task != MindMapTask.none) x += m.taskIconSize + m.taskGap;
    for (final run in node.displayRuns) {
      final width = _textWidth(run.text, card.role);
      final target = run.target;
      if (run.kind == MindMapRunKind.link && target != null) {
        final chip = Rect.fromLTWH(
          rect.left + x * zoom,
          rect.center.dy - m.chipHeight * zoom / 2,
          m.chipWidth(width) * zoom,
          m.chipHeight * zoom,
        );
        return (rect: chip, target: target);
      }
      x += width;
    }
    return null;
  }

  double _textWidth(String text, MindMapRole role) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: mindMapTextStyle(MindMapMetrics.phone, role, OmColors.fg0),
      ),
      textScaler: _scaler ?? TextScaler.noScaling,
      textDirection: TextDirection.ltr,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  /// The current viewport: the stored one, else the fit the first show
  /// takes.
  MindMapViewport _now() =>
      ref.read(mindMapViewportProvider(_noteId)) ??
      _viewport.fitted ??
      const MindMapViewport();

  /// The pointers down on the map area, where they are now.
  final Map<int, Offset> _pointers = {};

  /// A pointer went down or up: the scale gesture measures its scale from
  /// here again, so the map point under the pointers' centre now is the one
  /// the gesture keeps under its focal point.
  void _anchor() {
    if (_pointers.isEmpty) {
      _gestureStart = null;
      _gestureFocal = null;
      return;
    }
    var sum = Offset.zero;
    for (final p in _pointers.values) {
      sum += p;
    }
    _gestureStart = _now();
    _gestureFocal = sum / _pointers.length.toDouble();
  }

  void _onPointerDown(PointerDownEvent event) {
    _pointers[event.pointer] = event.localPosition;
    _anchor();
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (_pointers.containsKey(event.pointer)) {
      _pointers[event.pointer] = event.localPosition;
    }
  }

  void _onPointerEnd(PointerEvent event) {
    if (_pointers.remove(event.pointer) != null) _anchor();
  }

  /// A drag on empty space pans; a pinch zooms about its focal point
  /// (R43, TD9: no layout, no request).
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

  /// The selected node's sheet actions (R61, R54): the slots when filled,
  /// Fold through the controller; a read-only note takes no edits.
  Widget _sheet(
    MindMapControllerState ms,
    List<int> path, {
    required bool readOnly,
    required MobileMapEditSlot? edit,
    required MobileMapMenuSlot? menu,
  }) {
    final doc = ms.doc;
    final node = _nodeAt(doc, path);
    final layout = _target;
    if (node == null || layout == null) return const SizedBox.shrink();
    final central = path.isEmpty;
    final card = layout.nodes[_keyOf(path)];
    final colorIndex = card?.colorIndex ?? -1;
    final parent = central
        ? null
        : _nodeAt(doc, path.sublist(0, path.length - 1));
    // The central node folds and unfolds every main branch at once.
    final mains = doc.mainBranches;
    final foldable = central
        ? mains.indexWhere((m) => m.children.isNotEmpty)
        : (node.children.isEmpty ? -1 : 0);
    final folded = central
        ? foldable >= 0 &&
              mains.every(
                (m) =>
                    m.children.isEmpty ||
                    (layout.nodes[m.indexKey]?.hiddenCount ?? 0) > 0,
              )
        : (card?.hiddenCount ?? 0) > 0;
    void slot(MobileMapEditAction action) =>
        edit?.call(context, _noteId, path, action);
    return MobileMapSheet(
      name: mindMapDisplayText(node, card?.role ?? MindMapRole.node),
      parent: parent == null
          ? 'central idea'
          : 'in ${mindMapDisplayText(parent, _roleOf(path.length - 1))}',
      dot: colorIndex < 0
          ? OmColors.fg0
          : OmColors.branchHues[colorIndex % OmColors.branchHues.length],
      folded: folded,
      onChild: edit == null || readOnly
          ? null
          : () => slot(MobileMapEditAction.addChild),
      onSibling: edit == null || readOnly || central
          ? null
          : () => slot(MobileMapEditAction.addSibling),
      onFold: readOnly || foldable < 0
          ? null
          : central
          // Fold on the central node folds every main branch and keeps the
          // central node selected, so a second Fold unfolds them all.
          ? () => _runKeepingSelection(FoldSiblings([foldable]))
          : () => _map.run(ToggleFold(path)),
      onMore: menu == null ? null : () => menu(context, _noteId, path),
    );
  }

  static MindMapRole _roleOf(int depth) => switch (depth) {
    0 => MindMapRole.central,
    1 => MindMapRole.mainBranch,
    _ => MindMapRole.node,
  };

  static MindMapNode? _nodeAt(MindMapDocument doc, List<int> path) {
    var node = doc.central;
    for (final i in path) {
      if (i < 0 || i >= node.children.length) return null;
      node = node.children[i];
    }
    return node;
  }

  Future<void> _reload() async {
    try {
      await ref.read(editorControllerProvider.notifier).reloadFromServer();
    } catch (_) {
      // Nothing is discarded; the banner stays and the hosted banner
      // reports an unreachable server.
    }
  }

  // ----------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final ms = ref.watch(mindMapControllerProvider(_noteId));
    final stored = ref.watch(mindMapViewportProvider(_noteId));
    final editor = ref.watch(
      editorControllerProvider.select(
        (e) => (
          status: e.status,
          hunks: e.conflictHunks,
          title: e.title,
          content: e.contentMd,
        ),
      ),
    );
    // Link chips resolve titles as the read view does.
    final titles = currentVaultData(
      ref.watch(noteTitlesAsyncProvider),
      ref.watch(currentVaultProvider),
    )?.value;
    if (!identical(titles, _titlesFor)) {
      _titlesFor = titles;
      _lookup = titles == null
          ? NoteTitleLookup.unloaded
          : NoteTitleLookup.of(titles);
    }
    final holds =
        ref.read(editorControllerProvider.notifier).activeNoteId == _noteId;
    final hunk =
        holds && editor.status == SaveStatus.conflict && editor.hunks.isNotEmpty
        ? editor.hunks.first
        : null;
    final selection = ms.selection;
    final readOnly = ref.watch(mobileEditorReadOnlyProvider(_noteId));
    final editSlot = ref.watch(mobileMapEditSlotProvider);
    final menuSlot = ref.watch(mobileMapMenuSlotProvider);
    final find = ref.watch(mindMapFindStateProvider(_noteId));
    // #376 (L-C6-2): the selection sheet hides while Find's field has focus;
    // #373: and while a node is edited (the accessory bar shows).
    final editing = ms.editing != null;
    final sheetShown = selection != null && !_findTyping && !editing;
    final opened = mindMapFindOpenedFold(find, ms.doc, ms.viewState);
    // The sheet counts itself in after its first frame, and the shell hides
    // its tab bar then: the map area above the sheet is final from there.
    final sheetUp = ref.watch(mobileMapSheetsUpProvider) > 0;
    final chromeHidden = ref.watch(mobileMapChromeHiddenProvider);

    final map = Container(
      key: const Key('mind-map-view'),
      color: OmColors.surface0,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final full = constraints.biggest;
          final sheetHeight = editing
              ? mobileMapEditReserve(context)
              : (!sheetShown ? 0.0 : mobileMapSheetHeight(context));
          final area = Size(
            full.width,
            math.max(0.0, full.height - sheetHeight),
          );
          _area = area;
          final target = _target;
          if (target == null) return const SizedBox.expand();
          _viewport.attach(size: area, layout: target);
          if (selection == null) {
            _keptKey = null;
          } else {
            _keepSelectionAboveSheet(_keyOf(selection), sheetUp: sheetUp);
          }
          if (stored == null && holds && !_firstShowScheduled) {
            // The first show in this session zooms to fit, at most 100%.
            _firstShowScheduled = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              _firstShowScheduled = false;
              if (mounted) _viewport.showFirst();
            });
          }
          final vp = stored ?? _viewport.fitted!;
          return Stack(
            children: [
              Positioned.fill(
                child: ClipRect(
                  child: AnimatedBuilder(
                    animation: Listenable.merge([_reflow, _fade]),
                    builder: (context, _) => _mapArea(ms, vp, full),
                  ),
                ),
              ),
              // MOUNT #375 (drag): the drag layer over the node boxes.
              MindMapDragLayer(
                trigger: MindMapDragTrigger.longPress,
                noteId: _noteId,
                // The target, not the reflow: its index paths are the
                // controller's document's.
                layout: target,
                viewport: vp,
                measurer: _measurer,
                enabled: !readOnly,
                onDragChanged: (key) => setState(() => _dragged = key),
              ),
              // MOUNT #373 (edit field): the node edit field.
              MobileMapEditLayer(
                noteId: _noteId,
                layout: target,
                viewport: vp,
                area: area,
                measurer: _measurer,
              ),
              // MOUNT #376 (Find bar): the Find bar over the map's top, under
              // the conflict banner when it shows, and the folded-match hint
              // 8 under the bar (pack 376).
              if (hunk != null || find.open)
                Positioned(
                  key: const ValueKey('mobile-map-top'),
                  left: 12,
                  right: 12,
                  top: 8,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (hunk != null)
                        MobileMapBanner(
                          name: mindMapConflictName(
                            MindMapDocument.parse(editor.title, editor.content),
                            hunk,
                          ),
                          onResolve: widget.onShowText,
                          onReload: () => unawaited(_reload()),
                        ),
                      if (hunk != null && find.open) const SizedBox(height: 8),
                      KeyedSubtree(
                        key: _findBar,
                        child: MindMapFindBar(
                          noteId: _noteId,
                          phone: true,
                          focusNode: _findFocus,
                          onClosed: _mapFocus.requestFocus,
                        ),
                      ),
                      if (opened != null)
                        Padding(
                          padding: const EdgeInsets.only(left: 2, top: 8),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: MindMapFindHint(
                              name: mindMapFindName(opened),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              // The sheet hides while a node is dragged (R61, #375).
              if (selection != null && sheetShown && !chromeHidden)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: _sheet(
                    ms,
                    selection,
                    readOnly: readOnly,
                    edit: editSlot,
                    menu: menuSlot,
                  ),
                ),
              // MOUNT #374 (snackbar): the undo snackbar above the sheet
              // (drawn over its shadow), or above the tab bar with no sheet
              // (lead ruling L-C4-1).
              MobileMapSnackbarLayer(noteId: _noteId, bottom: sheetHeight),
            ],
          );
        },
      ),
    );
    // #376: an iPad's hardware keyboard finds through the map's own focus,
    // once per key down (iOS has no native Find menu).
    final findKeys = ref.read(mindMapFindStateProvider(_noteId).notifier);
    final keys = CallbackShortcuts(
      bindings: {
        const SingleActivator(
          LogicalKeyboardKey.keyF,
          meta: true,
          includeRepeats: false,
        ): findKeys.open,
        const SingleActivator(
          LogicalKeyboardKey.keyG,
          meta: true,
          includeRepeats: false,
        ): findKeys.next,
        const SingleActivator(
          LogicalKeyboardKey.keyG,
          meta: true,
          shift: true,
          includeRepeats: false,
        ): findKeys.previous,
      },
      child: Focus(
        focusNode: _mapFocus,
        autofocus: true,
        includeSemantics: false,
        child: map,
      ),
    );
    // #374: ⌘L is A8's link intent; the phone's Action opens Link… for the
    // selected node (R68) and redoes ⌘⇧Z through the undo snackbar
    // (L-C4-Q3). It sits between the map's focus and #373's key map, which
    // gets every other key intent through it.
    return Shortcuts(
      shortcuts: mindMapLinkShortcuts,
      child: Actions(
        actions: {
          MindMapKeyIntent: MobileMapKeyAction(_noteId, above: context),
        },
        child: keys,
      ),
    );
  }

  Widget _mapArea(MindMapControllerState ms, MindMapViewport vp, Size size) {
    final layout = _shown;
    final glow = _glowKeys(layout);
    final selected = ms.selection;
    // #376: Find's match looks on top of the selection's (R42).
    final decorations = mindMapFindDecorations(
      MindMapDecorations(
        selected: selected == null ? null : _keyOf(selected),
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
    final firstGlow = layout.nodes.values
        .where((c) => glow.contains(c.key))
        .firstOrNull;
    return Stack(
      children: [
        Positioned.fill(
          child: Listener(
            onPointerDown: _onPointerDown,
            onPointerMove: _onPointerMove,
            onPointerUp: _onPointerEnd,
            onPointerCancel: _onPointerEnd,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              dragStartBehavior: DragStartBehavior.down,
              onTapUp: (details) => _tapAt(details.localPosition),
              onScaleUpdate: _onScaleUpdate,
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _PhoneMapPainter(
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
        // Every laid-out node, shown or not (D14): its semantics box.
        for (final card in layout.nodes.values)
          Positioned.fromRect(
            rect: vp.toView(card.rect),
            child: _NodeBox(
              key: Key('mind-map-node-${card.key}'),
              label: mindMapNodeLabel(card),
              selected: decorations.selected == card.key,
              onTap: () => _tapNode(card.node.indexPath),
              // #374: the node's enabled Move… rows (R64, R89).
              actions: _readOnly
                  ? const {}
                  : mobileMapMoveActions(
                      ms.doc,
                      ms.viewState,
                      card.node.indexPath,
                      side: card.side,
                      run: (command) => _map.run(command),
                    ),
            ),
          ),
        if (firstGlow != null) _liveLabel(vp.toView(firstGlow.rect), size),
      ],
    );
  }

  /// The live-update label beside a node a live change added (D3-16, L37),
  /// 14 right of it, or 6 under it, left-aligned, when there is no room at
  /// its right (pack 372); it fades with the glow.
  Widget _liveLabel(Rect card, Size size) {
    const labelWidth = 150.0;
    final label = IgnorePointer(
      child: Opacity(opacity: 1 - _fade.value, child: const MindMapLiveLabel()),
    );
    if (card.right + 14 + labelWidth <= size.width) {
      return Positioned(
        left: card.right + 14,
        top: card.center.dy - 10,
        child: label,
      );
    }
    return Positioned(left: card.left, top: card.bottom + 6, child: label);
  }
}

/// One laid-out node's semantics box at its card rect (D14, R89): one leaf
/// node reading the node's label, selected while the node is, whose tap
/// does what a touch tap does, offering [actions] as custom actions (#374:
/// its Move… rows). It takes no touch itself: the map area's gestures pick
/// the nearest card.
class _NodeBox extends StatelessWidget {
  const _NodeBox({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.actions = const {},
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Map<CustomSemanticsAction, VoidCallback> actions;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    selected: selected,
    label: label,
    excludeSemantics: true,
    onTap: onTap,
    customSemanticsActions: actions,
    child: const SizedBox.expand(),
  );
}

/// A3's painter under the viewport transform (TD9: a pan or a zoom only
/// repaints). While a live update's glow fades ([fade] above 0) the glowing
/// map is drawn over the plain one at the fading opacity.
class _PhoneMapPainter extends CustomPainter {
  _PhoneMapPainter({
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
  bool shouldRepaint(_PhoneMapPainter old) =>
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
