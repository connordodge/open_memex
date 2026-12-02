// WI #307 (Spec #299 Reqs 10, 13; rulings D4, D5, D11, D14, D16, D17;
// ledger L13, L15): taps on links in the live-preview editor field and the
// reveal freeze while a selection drag is active.
//
// [LivePreviewGestures] wraps the editor field only (D16). It adds one
// recognizer to the field's gesture arena for every press on the field:
//
// - A single tap (lifted within the touch slop, before any long press,
//   drag or double tap claims the press) on a followable token that is not
//   revealed wins the arena on the lift, so the field never sees it as a
//   tap: no caret, no focus, no keyboard. Then [LivePreviewGestures.onFollow]
//   runs. Any other press is left to the field.
// - A press another recognizer claims while the finger is down (the field's
//   long press, a selection handle's drag, the field's drag) freezes the
//   controller's reveal before the claimant changes the selection, so the
//   revealed set and every line box stay as they were when the press began.
//   A selection handle's press never reaches the field (the overlay drawn
//   over it takes it): a non-competing global pointer route freezes the
//   reveal from the down of any press elsewhere while the field has focus.
//   The controller's focus is held as it was at the freeze too (a long
//   press focuses an unfocused field). A non-competing [Listener] and that
//   route thaw it once no such pointer is down: the reveal then follows the
//   final selection and the field's focus.
//
// Neither changes the field's value: freeze and thaw only redraw (D17).
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../editor/editor_rows.dart' show SegmentSelection;
import '../../state/mobile/note_actions_state.dart';
import '../../state/note_title_lookup.dart';
import '../markdown/link_actions.dart';
import '../note/note_actions.dart' show mobileCreateNote;
import '../read/unresolved_link_alert.dart' show showUnresolvedLinkAlert;
import 'live_preview_controller.dart';
import 'live_preview_model.dart';

/// The link follows of the live-preview editor hosted by [host] (D14: they
/// hold no save logic; the editor runs Done first, then [follow]).
///
/// Wikilinks resolve against the vault's note titles; an unresolved one
/// asks "No note called <title>. Create it?", and its Create makes the note
/// through `mobileCreateNote`, disabled with its hint while
/// `mobileWritesBlockedProvider` says so (as the read view's). That prompt
/// is shown and answered through the root navigator and the app's provider
/// container, not the editor: in a note's Edit, Done returns the note to
/// its read view, which unmounts the editor before Create is pressed.
class LivePreviewLinks {
  LivePreviewLinks(this.host)
    : _actions = MobileLinkActions(
        host,
        lookup: () => host.ref.read(noteTitleResolverProvider).lookup,
        create: () => _createArgs(
          ProviderScope.containerOf(host.context, listen: false),
          host.context,
        ),
      );

  /// The editor's state, read synchronously at each [follow] while it is
  /// still mounted.
  final ConsumerState<ConsumerStatefulWidget> host;

  final MobileLinkActions _actions;

  /// True while the unresolved-title prompt is up.
  bool _prompting = false;

  /// Follows [token]: a wikilink or a transclusion opens its note (or the
  /// unresolved-title prompt), a tag its tag notes, a link or bare URL its
  /// URL as written. Anything else does nothing.
  void follow(PreviewToken token) {
    final target = token.target;
    if (!token.followable || target == null) return;
    switch (token.kind) {
      case PreviewTokenKind.wikilink || PreviewTokenKind.transclusion:
        _openTitle(target);
      case PreviewTokenKind.tag:
        _actions.openTag(target);
      case PreviewTokenKind.link || PreviewTokenKind.bareUrl:
        _actions.openUrl(target);
      case PreviewTokenKind.bold ||
          PreviewTokenKind.italic ||
          PreviewTokenKind.boldItalic ||
          PreviewTokenKind.strike ||
          PreviewTokenKind.code ||
          PreviewTokenKind.attachment:
        break;
    }
  }

  /// A resolved title, or any title while the titles are not known, goes
  /// through the shared [MobileLinkActions.openTitle]; an unresolved one
  /// prompts here.
  void _openTitle(String title) {
    final known = host.ref.read(noteTitleResolverProvider).lookup;
    if (known.ids?[title] != null || known.resolves(title)) {
      _actions.openTitle(title);
    } else {
      unawaited(_promptCreate(title));
    }
  }

  Future<void> _promptCreate(String title) async {
    if (_prompting) return;
    final container = ProviderScope.containerOf(host.context, listen: false);
    final root = Navigator.of(host.context, rootNavigator: true).context;
    final args = _createArgs(container, root);
    _prompting = true;
    final bool confirmed;
    try {
      confirmed = await showUnresolvedLinkAlert(
        root,
        title: title,
        createEnabled: args.enabled,
        disabledHint: args.disabledHint,
      );
    } finally {
      _prompting = false;
    }
    if (!confirmed || !root.mounted) return;
    _createArgs(container, root).onCreate?.call(title);
  }

  static MobileLinkCreate _createArgs(
    ProviderContainer container,
    BuildContext context,
  ) {
    final blocked = container.read(mobileWritesBlockedProvider);
    return (
      enabled: blocked == null,
      disabledHint: blocked,
      onCreate: (title) =>
          unawaited(mobileCreateNote(context, title, fromList: false)),
    );
  }
}

/// The live-preview field's gesture wrapper (D11, D16): follows a single
/// tap on a hidden followable token and freezes [controller]'s reveal while
/// a press on the field is claimed by a long press or a drag.
class LivePreviewGestures extends StatefulWidget {
  const LivePreviewGestures({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.onFollow,
    required this.child,
  });

  /// The field's controller: the text and selection a tap is decided on,
  /// and the reveal frozen during a drag.
  final LivePreviewController controller;

  /// The field's focus node: whether the field has focus, and the focus the
  /// controller takes again when a frozen reveal thaws.
  final FocusNode focusNode;

  /// Called with the token a tap follows, instead of the field's tap.
  final ValueChanged<PreviewToken> onFollow;

  /// The field.
  final Widget child;

  @override
  State<LivePreviewGestures> createState() => _LivePreviewGesturesState();
}

class _LivePreviewGesturesState extends State<LivePreviewGestures> {
  /// The model a tap is decided on, refreshed from the field's text.
  final LivePreviewModel _model = LivePreviewModel();

  /// The pointers down on the field.
  final Set<int> _down = {};

  /// The pointers that went down elsewhere while the field had focus: on
  /// the field's selection overlay (a handle is drawn over the field, but
  /// the field doesn't take its presses) or other chrome.
  final Set<int> _elsewhere = {};

  @override
  void initState() {
    super.initState();
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onAnyPointer);
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onAnyPointer);
    if (_heldFocus != null) widget.controller.removeListener(_holdFocus);
    super.dispose();
  }

  /// The controller's focus when this wrapper froze the reveal, held until
  /// the thaw; null while not frozen. The controller's freeze keeps the
  /// selection only, so a press that focuses the field (a long press on it
  /// while it had none) would reveal the tokens at the old caret, and
  /// reflow the text under the finger, without it (Req 10).
  bool? _heldFocus;

  /// Freezes the reveal, and the controller's focus, as they are now.
  void _freeze() {
    final controller = widget.controller;
    if (_heldFocus == null) {
      _heldFocus = controller.focused;
      controller.addListener(_holdFocus);
    }
    controller.freezeReveal();
  }

  /// The editor's focus listener set the controller's focus while frozen:
  /// it takes the held one again (the field's focus node keeps the real
  /// one for the thaw).
  void _holdFocus() {
    final held = _heldFocus;
    if (held != null && widget.controller.focused != held) {
      widget.controller.focused = held;
    }
  }

  /// Ends [_freeze]: the controller takes the field's focus again and the
  /// reveal follows the final selection.
  void _thaw() {
    final controller = widget.controller;
    if (_heldFocus != null) {
      _heldFocus = null;
      controller.removeListener(_holdFocus);
      controller.focused = widget.focusNode.hasFocus;
    }
    controller.thawReveal();
  }

  /// A press on the field was claimed while its pointer was down: freeze
  /// before the claimant changes the selection.
  void _onClaimed(int pointer) {
    if (_down.contains(pointer)) _freeze();
  }

  void _onDown(PointerDownEvent event) => _down.add(event.pointer);

  void _onLift(PointerEvent event) {
    _down.remove(event.pointer);
    _thawOnceUp();
  }

  /// Every pointer event of the app, after its recognizers had it (a
  /// non-competing route). A press that is not on the field while the field
  /// has focus may be a selection handle's drag, which changes the
  /// selection as soon as it moves past the slop, before this route sees
  /// the move: the reveal is frozen from its down (no selection changes
  /// before then) until it lifts, after its last selection change.
  void _onAnyPointer(PointerEvent event) {
    if (event is PointerDownEvent) {
      // The field's Listener sees its own presses before this route.
      if (_down.contains(event.pointer) || !widget.focusNode.hasFocus) return;
      _elsewhere.add(event.pointer);
      _freeze();
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      if (_elsewhere.remove(event.pointer)) _thawOnceUp();
    }
  }

  /// Thaws the reveal once no press is down: it follows the final
  /// selection.
  void _thawOnceUp() {
    if (_down.isEmpty && _elsewhere.isEmpty) _thaw();
  }

  /// The followable token not revealed under global point [position], or
  /// null.
  PreviewToken? _followableAt(Offset position) {
    final editable = _editable();
    if (editable == null || !editable.attached) return null;
    final controller = widget.controller;
    final text = controller.text;
    final offset = _codeUnitAt(editable, text, position);
    if (offset == null) return null;
    _model.update(text);
    final token = _model.tokenAt(offset);
    if (token == null || !token.followable) return null;
    if (_revealed(token)) return null;
    return token;
  }

  /// Whether [token] is drawn revealed now: the caret or selection touches
  /// it while focused, or, on a transclusion or image line only, its line.
  bool _revealed(PreviewToken token) {
    final controller = widget.controller;
    final s = controller.selection;
    final selection = s.isValid
        ? SegmentSelection(
            baseOffset: s.baseOffset,
            extentOffset: s.extentOffset,
          )
        : null;
    final focused = controller.focused;
    for (final t in _model.revealedTokens(
      selection: selection,
      focused: focused,
    )) {
      if (t.span.start == token.span.start && t.span.end == token.span.end) {
        return true;
      }
    }
    // Only a transclusion or image line draws its tokens' markup with the
    // line's (its token is the line). A heading's line reveal shows only
    // its `#`s: its tokens still reveal one by one (Req 7, 8).
    final lines = _model.lines;
    final at = token.span.start;
    final line = lines.indexWhere((l) => l.start <= at && at < l.end);
    if (line < 0) return false;
    final kind = lines[line].kind;
    if (kind != PreviewLineKind.transclusionLine &&
        kind != PreviewLineKind.imageLine) {
      return false;
    }
    return _model
        .revealedLines(selection: selection, focused: focused)
        .contains(line);
  }

  /// The field's RenderEditable under this wrapper, or null.
  RenderEditable? _editable() {
    RenderEditable? found;
    void visit(RenderObject node) {
      if (found != null) return;
      if (node is RenderEditable) {
        found = node;
        return;
      }
      node.visitChildren(visit);
    }

    final root = context.findRenderObject();
    if (root != null) visit(root);
    return found;
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _onDown,
    onPointerUp: _onLift,
    onPointerCancel: _onLift,
    child: RawGestureDetector(
      excludeFromSemantics: true,
      gestures: {
        _PressRecognizer:
            GestureRecognizerFactoryWithHandlers<_PressRecognizer>(
              () => _PressRecognizer(debugOwner: this),
              (r) => r
                ..followableAt = _followableAt
                ..onFollow = widget.onFollow
                ..onClaimed = _onClaimed,
            ),
      },
      child: widget.child,
    ),
  );
}

/// The code unit whose drawn glyph holds global point [position] in
/// [editable] laid out with [text], or null (a hidden code unit is drawn at
/// zero width, so it is never the one).
int? _codeUnitAt(RenderEditable editable, String text, Offset position) {
  final local = editable.globalToLocal(position);
  final at = editable.getPositionForPoint(position).offset;
  for (final o in [at, at - 1]) {
    if (o < 0 || o >= text.length || text.codeUnitAt(o) == 0x0A) continue;
    for (final b in editable.getBoxesForSelection(
      TextSelection(baseOffset: o, extentOffset: o + 1),
    )) {
      final half = (b.bottom - b.top) / 2;
      if (local.dx >= b.left &&
          local.dx < b.right &&
          local.dy >= b.top - half &&
          local.dy < b.bottom + half) {
        return o;
      }
    }
  }
  return null;
}

/// Joins the arena of every primary press on the field. It wins only a
/// single tap on a followable token not revealed (decided when the press
/// goes down) and lets every other press go to the field: on the lift, past
/// the touch slop, or when another recognizer claims the press first (which
/// it reports through [onClaimed] while the pointer is down).
class _PressRecognizer extends OneSequenceGestureRecognizer {
  _PressRecognizer({super.debugOwner});

  PreviewToken? Function(Offset position)? followableAt;
  ValueChanged<PreviewToken>? onFollow;
  ValueChanged<int>? onClaimed;

  int? _pointer;
  Offset _downAt = Offset.zero;

  /// The token a tap on the press would follow; null once it can't.
  PreviewToken? _token;

  bool _won = false;

  /// True once the press has lifted or been cancelled.
  bool _ended = false;

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      _pointer == null &&
      event.buttons == kPrimaryButton &&
      super.isPointerAllowed(event);

  /// A second finger is not this press's business: the first one's arena
  /// entry stands.
  @override
  void handleNonAllowedPointer(PointerDownEvent event) {}

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    _pointer = event.pointer;
    _downAt = event.position;
    _won = false;
    _ended = false;
    _token = followableAt?.call(event.position);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _pointer) return;
    if (event is PointerMoveEvent) {
      final slop = computeHitSlop(event.kind, gestureSettings);
      if ((event.position - _downAt).distance <= slop) return;
      // A drag, not a tap.
      _token = null;
      if (_won) {
        stopTrackingPointer(event.pointer);
      } else {
        resolve(GestureDisposition.rejected);
      }
    } else if (event is PointerUpEvent) {
      _ended = true;
      final token = _token;
      if (token == null) {
        resolve(GestureDisposition.rejected);
      } else if (_won) {
        _follow();
      } else {
        // Wins before the arena's sweep hands the tap to the field.
        resolve(GestureDisposition.accepted);
      }
      stopTrackingPointer(event.pointer);
    } else if (event is PointerCancelEvent) {
      _ended = true;
      _token = null;
      resolve(GestureDisposition.rejected);
      stopTrackingPointer(event.pointer);
    }
  }

  @override
  void acceptGesture(int pointer) {
    if (pointer != _pointer) return;
    _won = true;
    if (_ended) _follow();
  }

  @override
  void rejectGesture(int pointer) {
    if (pointer != _pointer) return;
    _token = null;
    final ended = _ended;
    stopTrackingPointer(pointer);
    if (!ended) {
      invokeCallback<void>('onClaimed', () => onClaimed?.call(pointer));
    }
  }

  void _follow() {
    final token = _token;
    _token = null;
    if (token == null) return;
    invokeCallback<void>('onFollow', () => onFollow?.call(token));
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _pointer = null;
  }

  @override
  String get debugDescription => 'live preview press';
}
