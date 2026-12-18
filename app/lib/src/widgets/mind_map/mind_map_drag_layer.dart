// The mind map drag layer (Spec #349 R65, R70-R73; rulings D3, D14, D16,
// D17, D18; WI #375), shared by the desktop host (#359) and the phone host
// (#372): the gesture, the dimmed branch (through the host's painter flag),
// the ghost (Key `mind-map-drag-ghost`), the target marks, the outcome pill
// (Key `mind-map-drop-pill`), edge auto-scroll, cancel and the commit. It
// imports nothing from `widgets/editor/`, `widgets/note_editor.dart` or
// `screens/`: the phone imports it.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../mind_map/mind_map_document.dart';
import '../../mind_map/mind_map_drag.dart';
import '../../mind_map/mind_map_drop.dart';
import '../../mind_map/mind_map_layout.dart';
import '../../mind_map/mind_map_paint.dart';
import '../../mind_map/mind_map_view_state.dart';
import '../../state/clock.dart';
import '../../state/mind_map_controller.dart';
import '../../state/mind_map_view_providers.dart';
import '../../state/mobile/mobile_map_chrome.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import 'mind_map_drop_pill.dart';
import 'mind_map_node_chips.dart' show mindMapLinkChipRect, mindMapTaskBoxRect;

/// How a drag starts.
enum MindMapDragTrigger {
  /// Desktop: a press on a card body that moves past the drag slop.
  pressAfterSlop,

  /// Phone: a long-press on a card, then a move.
  longPress,
}

/// Desktop: how far a press on a card body moves before it drags (pack
/// 375); below it the press stays a click that selects.
const kMindMapDragSlop = 4.0;

/// Phone: how long a press on a card holds before it picks the card up
/// (pack 375), timed on `clockProvider`.
const kMindMapLongPress = Duration(milliseconds: 450);

/// Phone: how far the finger may drift while the long-press waits; farther
/// and the press is the map's pan (pack 375).
const kMindMapLongPressDrift = 12.0;

/// The auto-scroll edge band inside the map area and the speed at the edge
/// (pack 375): desktop 48 px at 600 px/s, phone 56 pt at 450 pt/s, linear
/// from 0 at the band's inner edge.
const kMindMapScrollBandDesktop = 48.0;
const kMindMapScrollSpeedDesktop = 600.0;
const kMindMapScrollBandPhone = 56.0;
const kMindMapScrollSpeedPhone = 450.0;

/// The task box and link chip keep their press with this much slop round
/// them on the phone (the phone host's tap slop, D14).
const _phonePressSlop = 4.0;

/// The drag layer over a host's node boxes: [layout] as drawn under
/// [viewport] in the map area of note [noteId]'s map, laid out of the
/// controller's document with [measurer] (the host's own, so the layer
/// measures nothing the host can't count, TD9). [enabled] is false when the
/// map can't be written. [onDragChanged] reports the dragged branch's root
/// key while a drag runs and null once it ends, for the host's
/// `MindMapDecorations.dimmed` (D3: the host's painter dims it).
///
/// A change to the map's body while a press or a drag runs (another device,
/// an agent, Text view, a map shortcut) cancels it as Esc does: the dragged
/// index path may name another node now, so the release commits nothing.
class MindMapDragLayer extends ConsumerStatefulWidget {
  const MindMapDragLayer({
    super.key,
    required this.trigger,
    required this.noteId,
    required this.layout,
    required this.viewport,
    required this.measurer,
    this.enabled = true,
    this.onDragChanged,
  });

  final MindMapDragTrigger trigger;
  final String noteId;
  final MindMapLayout layout;
  final MindMapViewport viewport;

  /// The host's text measurer, which [layout] was laid out with; null
  /// before the host has one (no link chip is then found).
  final MindMapMeasurer? measurer;
  final bool enabled;
  final ValueChanged<String?>? onDragChanged;

  @override
  ConsumerState<MindMapDragLayer> createState() => _MindMapDragLayerState();
}

/// A press on a card body that may become a drag.
class _Press {
  _Press({
    required this.pointer,
    required this.down,
    required this.card,
    required this.grab,
    this.owned = false,
  });

  final int pointer;

  /// Where it went down, in the map area.
  final Offset down;
  final MindMapNodeLayout card;

  /// Where on the card it went down, at 100% (the ghost keeps it).
  final Offset grab;

  /// It went down on the card's task box or link chip (phone): a
  /// long-press there holds the press and starts no drag.
  final bool owned;
}

class _MindMapDragLayerState extends ConsumerState<MindMapDragLayer>
    with SingleTickerProviderStateMixin {
  late final _DragClaim _claim = _DragClaim(onRejected: _onClaimRejected);
  late final Ticker _scroll = createTicker(_tick);

  TextScaler? _scaler;

  _Press? _press;

  /// The map's body when the press went down: a different body later means
  /// the press's index paths are out of date.
  String? _pressBody;
  MindMapDragSession? _session;

  /// Esc ended the drag, or a long-press holds a task box or link chip:
  /// the rest of the press does nothing.
  bool _cancelled = false;

  /// The pointer, in the map area.
  Offset _at = Offset.zero;

  Timer? _longPress;
  DateTime? _lastTick;
  StateController<bool>? _chrome;

  bool get _phone => widget.trigger == MindMapDragTrigger.longPress;

  MindMapViewport get _vp =>
      ref.read(mindMapViewportProvider(widget.noteId)) ?? widget.viewport;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scaler = MediaQuery.textScalerOf(context);
  }

  @override
  void dispose() {
    _longPress?.cancel();
    HardwareKeyboard.instance.removeHandler(_onKey);
    final chrome = _chrome;
    if (chrome != null) {
      // Not inside the tree's teardown: after it.
      scheduleMicrotask(() {
        if (chrome.mounted) chrome.state = false;
      });
    }
    _scroll.dispose();
    _claim.dispose();
    super.dispose();
  }

  // -------------------------------------------------------------- pointer

  /// The topmost card at map-area point [p] that a drag may start from: not
  /// the central node, not the node being edited, and not a card of a
  /// layout older than the controller's document (its index path may name
  /// another node now).
  MindMapNodeLayout? _cardAt(Offset p) {
    final vp = _vp;
    MindMapNodeLayout? hit;
    for (final card in widget.layout.nodes.values) {
      if (vp.toView(card.rect).contains(p)) hit = card;
    }
    if (hit == null || hit.node.indexPath.isEmpty) return null;
    final ms = ref.read(mindMapControllerProvider(widget.noteId));
    if (!identical(_nodeAt(ms.doc, hit.node.indexPath), hit.node)) return null;
    final editing = ms.editing;
    if (editing != null && hit.key == _keyOf(editing.path)) return null;
    return hit;
  }

  /// The node at index path [path] in [doc], or null when there is none.
  static MindMapNode? _nodeAt(MindMapDocument doc, List<int> path) {
    var node = doc.central;
    for (final i in path) {
      if (i < 0 || i >= node.children.length) return null;
      node = node.children[i];
    }
    return node;
  }

  /// Whether map point [point] is on [card]'s task box or link chip, which
  /// take their press (D14).
  bool _takesPress(MindMapNodeLayout card, Offset point, double zoom) {
    final slop = _phone ? _phonePressSlop / zoom : 0.0;
    final box = mindMapTaskBoxRect(card);
    if (box != null && box.inflate(slop).contains(point)) return true;
    final measurer = widget.measurer;
    if (measurer == null) return false;
    final chip = mindMapLinkChipRect(card, widget.layout.metrics, measurer);
    return chip != null && chip.inflate(slop).contains(point);
  }

  void _onDown(PointerDownEvent event) {
    if (_press != null) {
      // A second finger before the pickup: a pinch, not a drag.
      if (_session == null && !_cancelled) _abandon();
      return;
    }
    if (!widget.enabled || event.buttons & kPrimaryButton == 0) return;
    final card = _cardAt(event.localPosition);
    if (card == null) return;
    final vp = _vp;
    final owned = _takesPress(card, vp.toMap(event.localPosition), vp.zoom);
    // On the desktop the box and the chip are widgets that take the press
    // themselves; on the phone the map's gestures would pan from them, so a
    // long-press there is held without a drag (D14).
    if (owned && !_phone) return;
    _press = _Press(
      pointer: event.pointer,
      down: event.localPosition,
      card: card,
      grab: (event.localPosition - vp.toView(card.rect).topLeft) / vp.zoom,
      owned: owned,
    );
    _pressBody = ref
        .read(mindMapControllerProvider(widget.noteId))
        .doc
        .toBody();
    _at = event.localPosition;
    _claim.addPointer(event);
    if (_phone) {
      _longPress = ref.read(clockProvider).after(kMindMapLongPress, _pickUp);
    }
  }

  void _onMove(PointerMoveEvent event) {
    final press = _press;
    if (press == null || event.pointer != press.pointer) return;
    _at = event.localPosition;
    if (_cancelled) return;
    if (_session != null) {
      _hover();
      return;
    }
    final moved = (_at - press.down).distance;
    switch (widget.trigger) {
      case MindMapDragTrigger.pressAfterSlop:
        if (moved >= kMindMapDragSlop) _pickUp();
      case MindMapDragTrigger.longPress:
        if (moved > kMindMapLongPressDrift) _abandon();
    }
  }

  void _onUp(PointerUpEvent event) {
    final press = _press;
    if (press == null || event.pointer != press.pointer) return;
    final command = _cancelled || _bodyChanged ? null : _session?.commit();
    _finish();
    if (command != null) {
      ref.read(mindMapControllerProvider(widget.noteId).notifier).run(command);
    }
  }

  /// The pointer was cancelled (a system interruption): nothing changes.
  void _onCancel(PointerCancelEvent event) {
    final press = _press;
    if (press == null || event.pointer != press.pointer) return;
    _finish();
  }

  /// Whether the map's body differs from the one the press went down on.
  bool get _bodyChanged =>
      ref.read(mindMapControllerProvider(widget.noteId)).doc.toBody() !=
      _pressBody;

  /// The controller's state changed: a new body while a press or a drag
  /// runs cancels it (Esc's way for a drag; a press before the pickup goes
  /// back to the map's gestures). Fold, selection and view changes keep it.
  void _onMap(MindMapControllerState? previous, MindMapControllerState next) {
    if (_press == null || _cancelled) return;
    if (previous != null && identical(previous.doc, next.doc)) return;
    if (next.doc.toBody() == _pressBody) return;
    if (_session != null) {
      _cancelled = true;
      _endDrag();
    } else {
      _abandon();
    }
  }

  /// The gesture arena gave the press to another gesture (the map's pan).
  void _onClaimRejected() {
    if (_press != null && _session == null && !_cancelled) _abandon();
  }

  /// The press is not a drag after all: the map's gestures keep it.
  void _abandon() {
    _longPress?.cancel();
    _longPress = null;
    _press = null;
    _pressBody = null;
    _claim.reject();
  }

  // ----------------------------------------------------------------- drag

  /// Picks the pressed card up: the drag starts (pack 375: on the phone
  /// with a light haptic, and the sheet and tab bar hide, R61).
  void _pickUp() {
    _longPress?.cancel();
    _longPress = null;
    final press = _press;
    if (!mounted || press == null || _session != null) return;
    if (press.owned) {
      _claim.accept();
      _cancelled = true;
      return;
    }
    final session = MindMapDragSession.start(press.card.node.indexPath);
    if (session == null) return;
    _session = session;
    _claim.accept();
    HardwareKeyboard.instance.addHandler(_onKey);
    if (_phone) {
      unawaited(HapticFeedback.selectionClick());
      final chrome = ref.read(mobileMapChromeHiddenProvider.notifier);
      chrome.state = true;
      _chrome = chrome;
    }
    widget.onDragChanged?.call(press.card.key);
    _hover();
  }

  /// Asks the session for the outcome under the pointer (no layout, TD9).
  void _hover() {
    final session = _session;
    if (session == null) return;
    final ms = ref.read(mindMapControllerProvider(widget.noteId));
    session.hover(
      widget.layout,
      _vp.toMap(_at),
      ms.viewState.forDocument(ms.doc),
    );
    _updateScroll();
    setState(() {});
  }

  /// Ends the drag shown, if one runs: the ghost, the pill and the marks
  /// go, the branch draws at full strength and the chrome comes back.
  void _endDrag() {
    _scroll.stop();
    _lastTick = null;
    HardwareKeyboard.instance.removeHandler(_onKey);
    if (_session == null) return;
    _session = null;
    final chrome = _chrome;
    _chrome = null;
    if (chrome != null && chrome.mounted) chrome.state = false;
    widget.onDragChanged?.call(null);
    if (mounted) setState(() {});
  }

  /// The press is over (released or cancelled).
  void _finish() {
    final dragged = _session != null || _cancelled;
    _endDrag();
    _cancelled = false;
    if (dragged) {
      _press = null;
      _pressBody = null;
    } else {
      _abandon();
    }
  }

  /// Esc during a drag cancels it at once (R72); the press stays down and
  /// its release does nothing. Any other key, or Esc with no drag, is the
  /// map's.
  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    if (event.logicalKey != LogicalKeyboardKey.escape) return false;
    if (_session == null) return false;
    _cancelled = true;
    _endDrag();
    return true;
  }

  // ---------------------------------------------------------- auto-scroll

  /// The scroll velocity for the pointer where it is (R72): toward an edge
  /// while the pointer is in that edge's band, faster nearer the edge.
  Offset _velocity() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return Offset.zero;
    final size = box.size;
    final band = _phone ? kMindMapScrollBandPhone : kMindMapScrollBandDesktop;
    final speed = _phone
        ? kMindMapScrollSpeedPhone
        : kMindMapScrollSpeedDesktop;
    double axis(double at, double extent) {
      final toEnd = extent - at;
      if (toEnd < band) return -speed * math.min(1, (band - toEnd) / band);
      if (at < band) return speed * math.min(1, (band - at) / band);
      return 0;
    }

    return Offset(axis(_at.dx, size.width), axis(_at.dy, size.height));
  }

  void _updateScroll() {
    if (_velocity() == Offset.zero) {
      _scroll.stop();
      _lastTick = null;
      return;
    }
    if (_scroll.isActive) return;
    // The first frame in the band starts the clock: time before it (the
    // long-press wait, an event between frames) scrolls nothing.
    _lastTick = null;
    unawaited(_scroll.start());
  }

  /// A frame while the pointer is in an edge band: scrolls by the app
  /// clock's time since the last one (frames alone move nothing), through
  /// the viewport (D17: no layout, TD9).
  void _tick(Duration _) {
    if (_session == null) return;
    final now = ref.read(clockProvider).now();
    final last = _lastTick;
    _lastTick = now;
    if (last == null) return;
    final seconds = now.difference(last).inMicroseconds / 1e6;
    if (seconds <= 0) return;
    final velocity = _velocity();
    if (velocity == Offset.zero) return;
    final vp = _vp;
    ref
        .read(mindMapViewportProvider(widget.noteId).notifier)
        .set(
          MindMapViewport(
            offset: vp.offset + velocity * seconds,
            zoom: vp.zoom,
          ),
        );
    _hover();
  }

  // ---------------------------------------------------------------- build

  static String _keyOf(List<int> path) => path.isEmpty ? 'c' : path.join('.');

  @override
  Widget build(BuildContext context) {
    ref.listen<MindMapControllerState>(
      mindMapControllerProvider(widget.noteId),
      _onMap,
    );
    final session = _session;
    final press = _press;
    final children = <Widget>[];
    if (session != null && press != null) {
      final vp = _vp;
      final ms = ref.read(mindMapControllerProvider(widget.noteId));
      final outcome = session.outcome;
      final marks = _Marks.of(
        outcome,
        widget.layout,
        vp,
        selected: ms.selection == null ? null : _keyOf(ms.selection!),
        phone: _phone,
        pointer: _at,
      );
      final ghostAt = _at - press.grab;
      children
        ..add(
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _MarksPainter(
                  marks: marks,
                  phone: _phone,
                  layout: widget.layout,
                  viewport: vp,
                  style: MindMapPaintStyle.standard.withTextScaler(
                    _scaler ?? TextScaler.noScaling,
                  ),
                ),
              ),
            ),
          ),
        )
        ..add(
          Positioned(
            left: ghostAt.dx,
            top: ghostAt.dy,
            child: IgnorePointer(
              child: _Ghost(
                key: const Key('mind-map-drag-ghost'),
                node: press.card.node,
              ),
            ),
          ),
        );
      if (_phone) {
        children
          ..add(
            Positioned(
              left: _at.dx - _touchSize / 2,
              top: _at.dy - _touchSize / 2,
              child: const IgnorePointer(child: _TouchPoint()),
            ),
          )
          ..add(
            Positioned(
              left: 0,
              right: 0,
              top: _phonePillTop,
              child: IgnorePointer(
                child: Center(
                  child: MindMapDropPill(
                    key: const Key('mind-map-drop-pill'),
                    outcome: outcome,
                    metrics: MindMapDropPillMetrics.phone,
                  ),
                ),
              ),
            ),
          );
        final percent = (vp.zoom * 100).round();
        if (percent < 100) {
          children.add(
            Positioned(
              left: _captionLeft,
              bottom: _captionBottom,
              child: IgnorePointer(
                child: Text(
                  'zoomed out · $percent%',
                  style: OmType.mono(
                    size: 11,
                    color: OmColors.fg2,
                    height: 1.2,
                  ),
                ),
              ),
            ),
          );
        }
      } else {
        final anchor = marks.pillAnchor(vp, ghost: ghostAt);
        children.add(
          Positioned.fill(
            child: IgnorePointer(
              child: CustomSingleChildLayout(
                delegate: _PillPlacement(anchor),
                child: MindMapDropPill(
                  key: const Key('mind-map-drop-pill'),
                  outcome: outcome,
                ),
              ),
            ),
          ),
        );
      }
    }
    return Positioned.fill(
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _onDown,
        onPointerMove: _onMove,
        onPointerUp: _onUp,
        onPointerCancel: _onCancel,
        child: SizedBox.expand(child: Stack(children: children)),
      ),
    );
  }
}

/// The phone pill's top: 12 below the nav bar, the top of the map host
/// (pack 375, board y110).
const _phonePillTop = 12.0;

/// The phone's touch point (pack 375): 46 across.
const _touchSize = 46.0;

/// Board P5c's caption place: x14, its baseline box ending above the
/// bottom of the map host.
const _captionLeft = 14.0;
const _captionBottom = 45.0;

/// Claims the pointer of a press on a card in the gesture arena: once the
/// press becomes a drag the card's tap and the map's pan lose; before that
/// the press stays theirs.
class _DragClaim extends OneSequenceGestureRecognizer {
  _DragClaim({required this.onRejected})
    : super(allowedButtonsFilter: (_) => true);

  final VoidCallback onRejected;

  void accept() => resolve(GestureDisposition.accepted);

  void reject() => resolve(GestureDisposition.rejected);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    startTrackingPointer(event.pointer, event.transform);
  }

  @override
  void handleEvent(PointerEvent event) =>
      stopTrackingIfPointerNoLongerDown(event);

  @override
  void rejectGesture(int pointer) {
    super.rejectGesture(pointer);
    onRejected();
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'mind map drag';
}

// ---------------------------------------------------------------- ghost

/// The ghost card at 100% (pack 375): the node text, and `+N` for its
/// descendants (lead ruling L-C5-Q2: whenever it has any, folded or not).
class _Ghost extends StatelessWidget {
  const _Ghost({super.key, required this.node});

  final MindMapNode node;

  static int _descendants(MindMapNode node) =>
      node.children.fold(0, (n, c) => n + 1 + _descendants(c));

  @override
  Widget build(BuildContext context) {
    const metrics = MindMapMetrics.desktop;
    final count = _descendants(node);
    return Container(
      height: 36,
      padding: EdgeInsets.only(
        left: 12,
        right: count > 0 ? MindMapMetrics.badgeTrailing - 1 : 12,
      ),
      decoration: BoxDecoration(
        color: OmColors.surface4,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: OmColors.lineStrong),
        boxShadow: const [
          BoxShadow(
            color: OmColors.dialogShadow,
            offset: Offset(0, 14),
            blurRadius: 30,
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            mindMapText(node),
            maxLines: 1,
            softWrap: false,
            style: mindMapTextStyle(metrics, MindMapRole.node, OmColors.fg0),
          ),
          if (count > 0) ...[
            const SizedBox(width: MindMapMetrics.badgeGap),
            Container(
              width: metrics.badgeWidth(count),
              height: metrics.badgeHeight,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: OmColors.surface5,
                borderRadius: BorderRadius.circular(metrics.badgeRadius),
              ),
              child: Text(
                '+$count',
                maxLines: 1,
                softWrap: false,
                textScaler: TextScaler.noScaling,
                style: OmType.mono(
                  size: metrics.badgeFontSize,
                  color: OmColors.fg0,
                  height: 1,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The phone's touch point (pack 375): fg0 at 18% with a 1 px fg0 50% rim.
class _TouchPoint extends StatelessWidget {
  const _TouchPoint();

  @override
  Widget build(BuildContext context) => Container(
    width: _touchSize,
    height: _touchSize,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: OmColors.fg0.withValues(alpha: 0.18),
      border: Border.all(color: OmColors.fg0.withValues(alpha: 0.5)),
    ),
  );
}

// ---------------------------------------------------------------- marks

/// Where the desktop pill goes (pack 375): centred on [x], 14 above [top]
/// (the target's outline), else 6 below [bottom], kept 8 inside the map.
class _PillAnchor {
  const _PillAnchor(this.x, this.top, this.bottom);

  final double x;
  final double top;
  final double bottom;

  @override
  bool operator ==(Object other) =>
      other is _PillAnchor &&
      other.x == x &&
      other.top == top &&
      other.bottom == bottom;

  @override
  int get hashCode => Object.hash(x, top, bottom);
}

const _pillAbove = 14.0;
const _pillBelow = 6.0;
const _pillInset = 8.0;

class _PillPlacement extends SingleChildLayoutDelegate {
  _PillPlacement(this.anchor);

  final _PillAnchor anchor;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size child) {
    var top = anchor.top - _pillAbove - child.height;
    if (top < _pillInset) top = anchor.bottom + _pillBelow;
    top = math.max(
      _pillInset,
      math.min(top, size.height - _pillInset - child.height),
    );
    final left = math.max(
      _pillInset,
      math.min(
        anchor.x - child.width / 2,
        size.width - _pillInset - child.width,
      ),
    );
    return Offset(left, top);
  }

  @override
  bool shouldRelayout(_PillPlacement old) => old.anchor != anchor;
}

/// How far the target's dashed outline sits outside its card (pack 375).
const _outlineGap = 5.0;

/// The switch-side drop zone at 100% (pack 375).
const _sideZone = Size(120, 34);

/// The target marks of one outcome, in map-area coordinates.
class _Marks {
  const _Marks({
    required this.outcome,
    this.card,
    this.lifted = false,
    this.bar,
    this.barFromRight = false,
    this.zone,
    required this.pointer,
  });

  /// The marks for [outcome] over [layout] shown under [vp].
  factory _Marks.of(
    DropOutcome outcome,
    MindMapLayout layout,
    MindMapViewport vp, {
    required String? selected,
    required bool phone,
    required Offset pointer,
  }) {
    switch (outcome) {
      case DropInto(:final target) || DropRefused(:final target):
        final card = layout.nodes[target.indexKey];
        return _Marks(
          outcome: outcome,
          card: card,
          lifted: outcome is DropInto && card?.key == selected,
          pointer: pointer,
        );
      case DropBetween(:final slotRect, :final above, :final below):
        final any = layout.nodes[(above ?? below)!.indexKey];
        final fromRight = any?.side == MindMapSide.left;
        final shown = vp.toView(slotRect);
        final length = shown.width + (phone ? 0 : 24);
        final y = shown.center.dy;
        final bar = fromRight
            ? Rect.fromLTRB(shown.right - length, y - 1, shown.right, y + 1)
            : Rect.fromLTRB(shown.left, y - 1, shown.left + length, y + 1);
        return _Marks(
          outcome: outcome,
          bar: bar,
          barFromRight: fromRight,
          pointer: pointer,
        );
      case DropToSide(:final side):
        return _Marks(
          outcome: outcome,
          zone: _zone(layout, vp, side),
          pointer: pointer,
        );
      case DropCancel():
        return _Marks(outcome: outcome, pointer: pointer);
    }
  }

  /// The drop zone of a side switch: the landing slot, after the last main
  /// branch on [side], in the main branches' column.
  static Rect _zone(
    MindMapLayout layout,
    MindMapViewport vp,
    MindMapSide side,
  ) {
    final metrics = layout.metrics;
    final mains = [
      for (final card in layout.nodes.values)
        if (card.depth == 1 && card.side == side) vp.toView(card.rect),
    ];
    final central = layout.nodes['c'];
    if (mains.isEmpty) {
      final c = central == null ? Rect.zero : vp.toView(central.rect);
      final gap = metrics.centralGap * vp.zoom;
      final left = side == MindMapSide.right
          ? c.right + gap
          : c.left - gap - _sideZone.width;
      return Offset(left, c.center.dy - _sideZone.height / 2) & _sideZone;
    }
    var bottom = mains.first.bottom;
    var edge = side == MindMapSide.right ? mains.first.left : mains.first.right;
    for (final r in mains) {
      bottom = math.max(bottom, r.bottom);
      edge = side == MindMapSide.right
          ? math.min(edge, r.left)
          : math.max(edge, r.right);
    }
    final left = side == MindMapSide.right ? edge : edge - _sideZone.width;
    return Offset(left, bottom + metrics.mainBranchGap * vp.zoom) & _sideZone;
  }

  final DropOutcome outcome;

  /// The card a move-into or a refusal marks.
  final MindMapNodeLayout? card;

  /// The marked card is the selection, drawn lifted.
  final bool lifted;

  /// The slot bar of a between slot; [barFromRight] when it grows from its
  /// right end (the left side).
  final Rect? bar;
  final bool barFromRight;

  /// The switch-side drop zone.
  final Rect? zone;
  final Offset pointer;

  /// Where the desktop pill sits for these marks: over the marked card's
  /// outline, the slot bar or the drop zone, else over the [ghost] (its
  /// top-left) at the pointer's x.
  _PillAnchor pillAnchor(MindMapViewport vp, {required Offset ghost}) {
    final c = card;
    if (c != null) {
      final r = vp.toView(c.rect).inflate(_outlineGap * vp.zoom);
      return _PillAnchor(r.center.dx, r.top, r.bottom);
    }
    final b = bar;
    if (b != null) return _PillAnchor(b.center.dx, b.top, b.bottom);
    final z = zone;
    if (z != null) return _PillAnchor(pointer.dx, z.top, z.bottom);
    return _PillAnchor(pointer.dx, ghost.dy, ghost.dy + 36);
  }
}

/// Paints [marks] (pack 375): the move-into ring, the refusal ring, the
/// slot bar and the drop zone. The marked card is A3's painter's own
/// rendering (D3), drawn again full strength under its ring.
class _MarksPainter extends CustomPainter {
  _MarksPainter({
    required this.marks,
    required this.phone,
    required this.layout,
    required this.viewport,
    required this.style,
  });

  final _Marks marks;
  final bool phone;
  final MindMapLayout layout;
  final MindMapViewport viewport;
  final MindMapPaintStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    final card = marks.card;
    if (card != null) _card(canvas, card);
    final bar = marks.bar;
    if (bar != null) _bar(canvas, bar);
    final zone = marks.zone;
    if (zone != null) _zone(canvas, zone);
  }

  void _card(Canvas canvas, MindMapNodeLayout card) {
    final refused = marks.outcome is DropRefused;
    final zoom = viewport.zoom;
    canvas.save();
    canvas.translate(viewport.offset.dx, viewport.offset.dy);
    canvas.scale(zoom);
    final rect = marks.lifted
        ? card.rect.translate(0, -mindMapSelectedLift)
        : card.rect;
    final radius = layout.metrics.of(card.role).radius;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    final ink = refused ? OmColors.danger : OmColors.accent;
    if (refused) {
      // The refused card draws full strength over its dimmed self (board
      // P5d), then takes the danger border.
      paintMindMap(
        canvas,
        MindMapLayout(
          nodes: {
            card.key: MindMapNodeLayout(
              node: card.node,
              rect: card.rect,
              role: card.role,
              side: card.side,
              depth: card.depth,
              colorIndex: card.colorIndex,
              hiddenCount: card.hiddenCount,
            ),
          },
          bounds: card.rect,
          style: layout.style,
          metrics: layout.metrics,
        ),
        style,
      );
    } else {
      // The selected look without the lift: the spread-4 accent glow.
      canvas.drawDRRect(
        rrect.inflate(4),
        rrect,
        Paint()..color = OmColors.accentGlow,
      );
    }
    canvas.drawRRect(
      rrect.deflate(1),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = ink,
    );
    final outline = RRect.fromRectAndRadius(
      rect.inflate(_outlineGap + 0.5),
      Radius.circular(radius + _outlineGap + 0.5),
    );
    canvas.drawPath(
      _dashed(Path()..addRRect(outline), 2.5, 2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = ink,
    );
    canvas.restore();
  }

  void _bar(Canvas canvas, Rect bar) {
    final paint = Paint()..color = OmColors.accent;
    canvas.drawRect(bar, paint);
    final start = marks.barFromRight
        ? Offset(bar.right + 2, bar.center.dy)
        : Offset(bar.left - 2, bar.center.dy);
    canvas.drawCircle(start, 4, paint);
  }

  void _zone(Canvas canvas, Rect zone) {
    final radius = phone ? 9.0 : 8.0;
    final rrect = RRect.fromRectAndRadius(zone, Radius.circular(radius));
    canvas.drawRRect(
      rrect,
      Paint()..color = OmColors.accent.withValues(alpha: 0.06),
    );
    canvas.drawPath(
      _dashed(Path()..addRRect(rrect.deflate(0.5)), 2.5, 2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = OmColors.accent,
    );
  }

  static Path _dashed(Path source, double dash, double gap) {
    final dashed = Path();
    for (final metric in source.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += dash + gap) {
        dashed.addPath(metric.extractPath(d, d + dash), Offset.zero);
      }
    }
    return dashed;
  }

  @override
  bool shouldRepaint(_MarksPainter old) => true;
}
