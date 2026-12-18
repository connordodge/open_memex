// The Find in map bar (Spec #349 R40-R42; rulings D12, D16, D18; WI #376;
// design pack design/348-mind-maps/packs/376.md, D3 cell 12), shared by the
// desktop Map view and the phone map: Keys `mind-map-find-bar`, `-field`,
// `-counter`, `-previous`, `-next`, `-close`; the folded-match hint (Key
// `mind-map-find-hint`, D3 cell 13); and the centring both hosts run.
//
// The look follows Find in note's bar (`widgets/find/find_bar.dart`), but
// this is its own widget: that one is bound to `findInNoteProvider`. The
// phone imports this file, so it imports nothing from `widgets/editor/`,
// `widgets/note_editor.dart`, `screens/` or the desktop map host.

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/mind_map_find_state.dart';
import '../../state/mind_map_view_providers.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import 'mind_map_glyph.dart';

/// The sizes of one platform's bar (pack 376).
class _BarMetrics {
  const _BarMetrics({
    required this.width,
    required this.height,
    required this.radius,
    required this.padLeft,
    required this.padRight,
    required this.fieldWidth,
    required this.fieldHeight,
    required this.fieldRadius,
    required this.glyph,
    required this.glyphX,
    required this.textGap,
    required this.textSize,
    required this.counterWidth,
    required this.counterMax,
    required this.counterGap,
    required this.buttonGap,
    required this.button,
    required this.buttonRadius,
    required this.hitWidth,
    required this.hitHeight,
  });

  final double? width;
  final double height;
  final double radius;
  final double padLeft;
  final double padRight;

  /// The field's width in the pack (it gives way to a wide counter); null:
  /// it takes the room the rest leaves.
  final double? fieldWidth;
  final double fieldHeight;
  final double fieldRadius;
  final double glyph;
  final double glyphX;

  /// From the search glyph's right edge to the text.
  final double textGap;
  final double textSize;

  /// The counter's width in the pack; it grows for a longer count (`12 of
  /// 14`) or a larger text scale, the field giving way, up to
  /// [counterMax].
  final double counterWidth;
  final double counterMax;

  /// From the field to the counter.
  final double counterGap;

  /// From the counter to the first button's hit area.
  final double buttonGap;
  final double button;
  final double buttonRadius;
  final double hitWidth;
  final double hitHeight;

  /// The three buttons' hit areas and the gaps between them.
  double get _buttons =>
      3 * hitWidth + (hitWidth == button ? 2 * buttonGap : 0);

  /// The counter's least width: on the desktop it takes the room between
  /// the 170.59 field and the buttons (42 and the 7.41 the pack leaves
  /// before the first button), so a count that fits keeps the field's width.
  double get _counterMin {
    final w = width;
    final f = fieldWidth;
    if (w == null || f == null) return counterWidth;
    return w - padLeft - padRight - f - counterGap - _buttons;
  }

  /// From the counter to the first button's hit area, as laid out: the
  /// desktop's room is inside [_counterMin].
  double get _afterCounter => fieldWidth == null ? buttonGap : 0;

  /// Desktop, D3 cell 12: 330x42, field 170.59x32 at (7,5), counter 42
  /// wide 8 after the field, 24 px buttons 8 apart, the last 7 from the
  /// edge.
  static const desktop = _BarMetrics(
    width: 330,
    height: 42,
    radius: 8,
    padLeft: 7,
    padRight: 7,
    fieldWidth: 170.59,
    fieldHeight: 32,
    fieldRadius: 5,
    glyph: 12,
    glyphX: 10,
    textGap: 7,
    textSize: 12.5,
    counterWidth: 42,
    // The field keeps at least 96 of its 170.59.
    counterMax: 42 + 7.41 + 170.59 - 96,
    counterGap: 8,
    buttonGap: 8,
    button: 24,
    buttonRadius: 6,
    hitWidth: 24,
    hitHeight: 24,
  );

  /// Phone (pack lead default): the host's width less 12 a side, 44 high,
  /// pad 6, a flexible field, counter 44 wide, 32 px buttons 4 apart with
  /// hit areas the bar's full height.
  static const phone = _BarMetrics(
    width: null,
    height: 44,
    radius: 12,
    padLeft: 6,
    // The last hit area reaches 2 past its box: the box ends 6 in.
    padRight: 4,
    fieldWidth: null,
    fieldHeight: 32,
    fieldRadius: 8,
    glyph: 14,
    glyphX: 10,
    textGap: 6,
    textSize: 13,
    counterWidth: 44,
    counterMax: 96,
    counterGap: 8,
    buttonGap: 2,
    button: 32,
    buttonRadius: 8,
    hitWidth: 36,
    hitHeight: 44,
  );
}

/// The counter's text: `<i> of <n>`, `None` with no match, nothing for an
/// empty query.
String? mindMapFindCounterText(MindMapFindState s) {
  if (s.query.isEmpty) return null;
  final i = s.index;
  if (s.matches.isEmpty || i == null) return 'None';
  return '${i + 1} of ${s.matches.length}';
}

/// The Find in map bar of map note [noteId] while its Find is open (nothing
/// while closed), at [alignment] inside [padding]. [phone]: the phone's
/// sizes and return key (Next). [onClosed] runs after Esc or the close
/// button closed it (the host takes the focus back).
class MindMapFindBar extends ConsumerStatefulWidget {
  const MindMapFindBar({
    super.key,
    required this.noteId,
    required this.onClosed,
    this.phone = false,
    this.focusNode,
    this.padding = EdgeInsets.zero,
    this.alignment = Alignment.centerRight,
  });

  final String noteId;
  final VoidCallback onClosed;
  final bool phone;

  /// The field's focus node (the phone host follows its focus); the bar's
  /// own when null.
  final FocusNode? focusNode;
  final EdgeInsets padding;
  final AlignmentGeometry alignment;

  @override
  ConsumerState<MindMapFindBar> createState() => _MindMapFindBarState();
}

class _MindMapFindBarState extends ConsumerState<MindMapFindBar> {
  late final TextEditingController _controller;
  FocusNode? _ownFocus;
  bool _focused = false;

  FocusNode get _focus =>
      widget.focusNode ?? (_ownFocus ??= FocusNode(debugLabel: 'map-find'));

  _BarMetrics get _m => widget.phone ? _BarMetrics.phone : _BarMetrics.desktop;

  MindMapFindNotifier get _notifier =>
      ref.read(mindMapFindStateProvider(widget.noteId).notifier);

  @override
  void initState() {
    super.initState();
    final provider = mindMapFindStateProvider(widget.noteId);
    final s = ref.read(provider);
    _controller = TextEditingController(text: s.query);
    _focus.addListener(_onFocusChange);
    // The field follows the query, whoever sets it; typing sets the same
    // text, so the caret stays where the person typed.
    ref.listenManual<String>(provider.select((s) => s.query), (_, query) {
      if (_controller.text == query) return;
      _controller.value = TextEditingValue(
        text: query,
        selection: TextSelection.collapsed(offset: query.length),
      );
    });
    // Each request focuses the field and selects its text. The field may
    // mount in the frame this builds (a closed bar opening), so after it.
    ref.listenManual<int>(provider.select((s) => s.focusRequest), (
      previous,
      next,
    ) {
      if (previous != next) _focusSoon();
    });
    if (s.open) _focusSoon();
  }

  void _focusSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!ref.read(mindMapFindStateProvider(widget.noteId)).open) return;
      _focus.requestFocus();
      _controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _controller.text.length,
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void didUpdateWidget(MindMapFindBar old) {
    super.didUpdateWidget(old);
    if (old.focusNode != widget.focusNode) {
      (old.focusNode ?? _ownFocus)?.removeListener(_onFocusChange);
      _focus.addListener(_onFocusChange);
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChange);
    _ownFocus?.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onFocusChange() {
    if (_focus.hasFocus == _focused || !mounted) return;
    setState(() => _focused = _focus.hasFocus);
  }

  void _next() => _notifier.next();

  void _previous() => _notifier.previous();

  void _close() {
    _notifier.close();
    widget.onClosed();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(mindMapFindStateProvider(widget.noteId));
    if (!s.open) return const SizedBox.shrink();
    final m = _m;
    final stepping = s.matches.isNotEmpty;
    final counter = mindMapFindCounterText(s);
    final field = _field(m);
    return Padding(
      padding: widget.padding,
      child: Align(
        alignment: widget.alignment,
        heightFactor: 1,
        // A press on the bar counts as inside the field, so a button click
        // never takes the focus from it.
        child: TextFieldTapRegion(
          // The bar takes every press inside it; nothing under it sees one.
          child: Listener(
            key: const Key('mind-map-find-bar'),
            behavior: HitTestBehavior.opaque,
            child: SizedBox(
              width: m.width,
              height: m.height,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: OmColors.surface2,
                  border: Border.all(color: OmColors.line2),
                  borderRadius: BorderRadius.circular(m.radius),
                  boxShadow: const [
                    BoxShadow(
                      color: OmColors.findBarShadow,
                      offset: Offset(0, 8),
                      blurRadius: 24,
                    ),
                  ],
                ),
                // The pack's offsets are from the bar's outer edge, and the
                // phone's hit areas take the bar's full height.
                child: Padding(
                  padding: EdgeInsets.only(left: m.padLeft, right: m.padRight),
                  child: Row(
                    children: [
                      // The pack's width (desktop) whenever the count fits.
                      Expanded(child: field),
                      SizedBox(width: m.counterGap),
                      // A longer count or a larger text scale widens the
                      // counter (the field gives way) and past its cap it
                      // scales down: never a clipped, wrong number.
                      ConstrainedBox(
                        key: const Key('mind-map-find-counter'),
                        constraints: BoxConstraints(
                          minWidth: m._counterMin,
                          maxWidth: m.counterMax,
                        ),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          widthFactor: 1,
                          heightFactor: 1,
                          child: counter == null
                              ? null
                              : FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    counter,
                                    maxLines: 1,
                                    softWrap: false,
                                    style: OmType.mono(
                                      size: 11.5,
                                      height: 14 / 11.5,
                                      color: stepping
                                          ? OmColors.fg1
                                          : OmColors.fg2,
                                    ),
                                  ),
                                ),
                        ),
                      ),
                      SizedBox(width: m._afterCounter),
                      _FindButton(
                        boxKey: const Key('mind-map-find-previous'),
                        icon: LucideIcons.chevronUp,
                        label: 'Previous match',
                        metrics: m,
                        onPressed: stepping ? _previous : null,
                      ),
                      if (m.hitWidth == m.button) SizedBox(width: m.buttonGap),
                      _FindButton(
                        boxKey: const Key('mind-map-find-next'),
                        icon: LucideIcons.chevronDown,
                        label: 'Next match',
                        metrics: m,
                        onPressed: stepping ? _next : null,
                      ),
                      if (m.hitWidth == m.button) SizedBox(width: m.buttonGap),
                      _FindButton(
                        boxKey: const Key('mind-map-find-close'),
                        icon: LucideIcons.x,
                        label: 'Close find',
                        metrics: m,
                        onPressed: _close,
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

  /// The query field: border, search glyph and the single-line query.
  Widget _field(_BarMetrics m) {
    final textStyle = OmType.mono(
      size: m.textSize,
      height: 15 / 12,
      color: OmColors.fg0,
    );
    final field = TextField(
      controller: _controller,
      focusNode: _focus,
      maxLines: 1,
      style: textStyle,
      cursorColor: OmColors.accent,
      cursorWidth: 1.5,
      cursorHeight: 14,
      // The phone's return key steps to the next match and keeps the
      // keyboard up (pack 376): no default focus move on Next.
      textInputAction: widget.phone ? TextInputAction.next : null,
      onEditingComplete: () {},
      onSubmitted: (_) => _next(),
      decoration: const InputDecoration.collapsed(hintText: null),
      onChanged: _notifier.setQuery,
    );
    // Keys scoped to the field: Return and ⇧Return step, Esc closes, Tab
    // stays in the field (the map's key map never sees it). ⌘F and ⌘G are
    // the native menu's on the desktop and the map's Shortcuts on an iPad.
    final keyed = CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter): _next,
        const SingleActivator(LogicalKeyboardKey.numpadEnter): _next,
        const SingleActivator(LogicalKeyboardKey.enter, shift: true): _previous,
        const SingleActivator(LogicalKeyboardKey.numpadEnter, shift: true):
            _previous,
        const SingleActivator(LogicalKeyboardKey.escape): _close,
        const SingleActivator(LogicalKeyboardKey.tab): () {},
      },
      child: TextSelectionTheme(
        data: TextSelectionThemeData(
          cursorColor: OmColors.accent,
          selectionColor: OmColors.selection,
        ),
        child: field,
      ),
    );
    return MergeSemantics(
      child: Semantics(
        label: 'Find in map',
        child: SizedBox(
          key: const Key('mind-map-find-field'),
          height: m.fieldHeight,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: OmColors.surface1,
              border: Border.all(
                color: _focused ? OmColors.accentSoft : OmColors.line3,
              ),
              borderRadius: BorderRadius.circular(m.fieldRadius),
            ),
            child: Padding(
              padding: EdgeInsets.only(left: m.glyphX, right: 8),
              child: Row(
                children: [
                  MindMapGlyph(
                    LucideIcons.search,
                    size: m.glyph,
                    color: OmColors.fg2,
                  ),
                  SizedBox(width: m.textGap),
                  Expanded(child: keyed),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A Find bar button: a [metrics]-sized box (Key [boxKey]) with a 14 px
/// glyph, in a hit area of the metrics' size. One VoiceOver button labelled
/// [label] with no child nodes; no action while disabled (null
/// [onPressed]).
class _FindButton extends StatefulWidget {
  const _FindButton({
    required this.boxKey,
    required this.icon,
    required this.label,
    required this.metrics,
    required this.onPressed,
  });

  final Key boxKey;
  final IconData icon;
  final String label;
  final _BarMetrics metrics;
  final VoidCallback? onPressed;

  @override
  State<_FindButton> createState() => _FindButtonState();
}

class _FindButtonState extends State<_FindButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final m = widget.metrics;
    final enabled = widget.onPressed != null;
    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      label: widget.label,
      onTap: widget.onPressed,
      excludeSemantics: true,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: widget.onPressed,
          child: SizedBox(
            width: m.hitWidth,
            height: m.hitHeight,
            child: Center(
              child: Container(
                key: widget.boxKey,
                width: m.button,
                height: m.button,
                decoration: BoxDecoration(
                  color: enabled && _hover ? OmColors.surface4 : null,
                  border: Border.all(color: OmColors.line2),
                  borderRadius: BorderRadius.circular(m.buttonRadius),
                ),
                alignment: Alignment.center,
                child: MindMapGlyph(
                  widget.icon,
                  size: 14,
                  color: enabled ? OmColors.fg1 : OmColors.fg3,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The hint while Find opened a fold to show the current match (D3 cell
/// 13): the fold glyph and `<name> open for find · folds again on close`,
/// [name] as typed (pack 376). Key `mind-map-find-hint`; takes no press.
class MindMapFindHint extends StatelessWidget {
  const MindMapFindHint({super.key, required this.name});

  final String name;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Row(
      key: const Key('mind-map-find-hint'),
      mainAxisSize: MainAxisSize.min,
      children: [
        const MindMapGlyph(
          LucideIcons.chevronsDownUp,
          size: 11,
          color: OmColors.fg2,
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            '$name open for find · folds again on close',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: OmType.mono(
              size: 10.5,
              height: 14 / 10.5,
              color: OmColors.fg2,
            ),
          ),
        ),
      ],
    ),
  );
}

/// The viewport that shows map rect [card] at the centre of [visible] (map
/// area coordinates), keeping [now]'s zoom.
MindMapViewport mindMapFindCentred(
  MindMapViewport now,
  Rect card,
  Rect visible,
) => MindMapViewport(
  offset: visible.center - card.center * now.zoom,
  zoom: now.zoom,
);

/// Moves a map's viewport to centre Find's current match (R40): animated
/// over the given duration, at once for a zero one (Reduce Motion or Remove
/// animations, D18). Owned by a map host, which disposes it.
class MindMapFindCentring {
  MindMapFindCentring(TickerProvider vsync)
    : _controller = AnimationController(vsync: vsync) {
    _controller.addListener(_tick);
  }

  final AnimationController _controller;
  MindMapViewport? _from;
  MindMapViewport? _to;
  MindMapViewport? _last;
  void Function(MindMapViewport viewport)? _set;

  /// Whether the map still shows the last centring: it is running, or it
  /// ended on [now] (the person has not panned or zoomed since). False
  /// before the first centring.
  bool holds(MindMapViewport now) =>
      _last != null && (_controller.isAnimating || now == _last);

  /// Moves from [from] to [to] through [set] over [duration].
  void centre({
    required MindMapViewport from,
    required MindMapViewport to,
    required Duration duration,
    required void Function(MindMapViewport viewport) set,
  }) {
    _controller.stop();
    _last = to;
    if (duration <= Duration.zero || from == to) {
      _from = _to = null;
      set(to);
      return;
    }
    _from = from;
    _to = to;
    _set = set;
    _controller.duration = duration;
    _controller.forward(from: 0);
  }

  void _tick() {
    final from = _from;
    final to = _to;
    final set = _set;
    if (from == null || to == null || set == null) return;
    final t = Curves.easeInOut.transform(_controller.value);
    set(
      MindMapViewport(
        offset: Offset.lerp(from.offset, to.offset, t)!,
        zoom: to.zoom,
      ),
    );
  }

  void dispose() => _controller.dispose();
}
