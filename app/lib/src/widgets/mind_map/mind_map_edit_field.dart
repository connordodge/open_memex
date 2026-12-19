// The mind map edit field (Spec #349 R7, R14, R26, R27; boards D2, D3-02,
// FA3, FA4; pack 360 "Editing look"; WI #360), Key `mind-map-edit-field`:
// a single-line field laid over the edited node's card at the map's zoom.
// The painter draws the card's editing look (paper fill, 1 px fg2 border,
// no ring); the field covers the card's text with the paper and the typed
// text, caret 1.5 wide in accent. On the central node (renaming the note)
// it draws the whole card, with a 2 px danger border while a refusal shows
// under it (Key `mind-map-rename-error`).
//
// A double-click selects the word under the pointer, a triple-click the
// whole text (a node's text is one line), as in any text field.
//
// Return, Esc and Tab are taken at the key-event level, before the text
// input, and a held key's repeats are swallowed: a held Return that added a
// node must not end that node's edit (D13).
//
// On a node (not the central one, R14) typing `[[` opens the editor's own
// `[[` list (`WikilinkAutocomplete`, #362, R44) under the field: while it
// shows, the keys go to it first, and a click in it keeps the field
// focused.

import 'package:flutter/gestures.dart' show TapDragDownDetails;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../mind_map/mind_map_layout.dart';
import '../../mind_map/mind_map_paint.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../wikilink_autocomplete.dart';
import 'mind_map_glyph.dart';

/// How an edit ended.
enum MindMapEditEnd {
  /// Return: keep the text.
  returned,

  /// Esc: keep the text (on the central node with a refusal showing, put
  /// the title back).
  escaped,

  /// Tab: keep the text and add a child.
  tabbed,

  /// The field lost focus (a click elsewhere).
  blurred,
}

/// The editing "paper" fill (pack _common.md: fg0 at 20% over surface2, a
/// derived colour with no token).
Color get mindMapPaper => MindMapPaintStyle.standard.paper;

final _lineBreak = RegExp(r'\r\n|\r|\n');

/// Each line break of pasted text becomes one space (R7); the caret stays
/// after the same character.
final mindMapSingleLine = TextInputFormatter.withFunction((old, next) {
  if (!_lineBreak.hasMatch(next.text)) return next;
  final caret = next.selection.isValid
      ? next.selection.extentOffset.clamp(0, next.text.length)
      : next.text.length;
  final before = next.text.substring(0, caret).replaceAll(_lineBreak, ' ');
  final after = next.text.substring(caret).replaceAll(_lineBreak, ' ');
  return TextEditingValue(
    text: before + after,
    selection: TextSelection.collapsed(offset: before.length),
  );
});

/// The field over one card, drawn at 100% ([size]) and scaled to the box
/// its parent gives it (the card's rect in the map area). The State lives
/// for one edit session: give each session its own key.
class MindMapEditField extends StatefulWidget {
  const MindMapEditField({
    super.key,
    required this.text,
    required this.role,
    required this.textInset,
    required this.size,
    required this.onChanged,
    required this.onEnd,
    this.radius = 8,
    this.central = false,
    this.error = false,
    this.placeholder,
    this.controller,
    this.metrics = MindMapMetrics.desktop,
    this.wikilinks = true,
  });

  /// The text the session starts with (the caret goes after it).
  final String text;
  final MindMapRole role;

  /// Where the text starts in the card, at 100% (pad, task box).
  final double textInset;

  /// The card's size at 100%: the field draws at 100% and scales to the
  /// box it is given.
  final Size size;
  final double radius;
  final ValueChanged<String> onChanged;
  final ValueChanged<MindMapEditEnd> onEnd;

  /// The central node: the field draws the whole card.
  final bool central;

  /// A rename refusal shows: a 2 px danger border (D3-02).
  final bool error;

  /// Shown, faint, while the field is empty: a new map's `Central idea`
  /// (D3-01, #361).
  final String? placeholder;

  /// The field's text, when its host edits it too (the phone's accessory
  /// keys and LINK TO NOTE panel, #373): the host owns it, sets its
  /// selection and disposes it; [text] is then not read. Null: the field's
  /// own, holding [text] with the caret after it.
  final TextEditingController? controller;

  /// The card metrics the field draws with (the phone map's, #373).
  final MindMapMetrics metrics;

  /// On a node, typing `[[` opens the editor's own `[[` list (R44). False:
  /// none (the phone shows its own panel, #373).
  final bool wikilinks;

  @override
  State<MindMapEditField> createState() => _MindMapEditFieldState();
}

class _MindMapEditFieldState extends State<MindMapEditField>
    implements TextSelectionGestureDetectorBuilderDelegate {
  late final TextEditingController _controller =
      widget.controller ??
      (TextEditingController(text: widget.text)
        ..selection = TextSelection.collapsed(offset: widget.text.length));
  late final FocusNode _focus = FocusNode(
    debugLabel: 'mind-map-edit-field',
    onKeyEvent: _onKey,
  );
  bool _hadFocus = false;
  final _editable = GlobalKey<EditableTextState>();
  late final _gestures = _MindMapFieldGestures(delegate: this);
  final _autocomplete = GlobalKey<WikilinkAutocompleteState>();

  /// The text last reported through `onChanged` (set in [initState], before
  /// any edit: a lazy start would read the edited text).
  late String _reported;

  @override
  GlobalKey<EditableTextState> get editableTextKey => _editable;

  @override
  bool get forcePressEnabled => false;

  @override
  bool get selectionEnabled => true;

  bool get _listOpen => _autocomplete.currentState?.isOpen ?? false;

  /// Whether the field is empty (the placeholder shows).
  late bool _empty = _controller.text.isEmpty;
  final _fieldKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _reported = _controller.text;
    _focus.addListener(_onFocus);
    // The `[[` list writes the controller itself: `_onText` reports that
    // too.
    _controller.addListener(_onText);
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocus);
    _controller.removeListener(_onText);
    _focus.dispose();
    if (widget.controller == null) _controller.dispose();
    super.dispose();
  }

  void _onText() {
    _changed(_controller.text);
    final empty = _controller.text.isEmpty;
    if (empty == _empty) return;
    _empty = empty;
    if (widget.placeholder != null) setState(() {});
  }

  void _onFocus() {
    if (_focus.hasFocus) {
      _hadFocus = true;
      return;
    }
    // The app going to the background takes the focus for a while; it
    // comes back on resume.
    final life = SchedulerBinding.instance.lifecycleState;
    if (!_hadFocus || (life != null && life != AppLifecycleState.resumed)) {
      return;
    }
    widget.onEnd(MindMapEditEnd.blurred);
  }

  void _changed(String text) {
    if (text == _reported) return;
    _reported = text;
    widget.onChanged(text);
  }

  /// Where the `[[` list goes: under the field, at the caret.
  Offset _caretGlobal() {
    final box = context.findRenderObject()! as RenderBox;
    final bottom = box.localToGlobal(Offset(0, box.size.height));
    final editable = _editable.currentState?.renderEditable;
    final offset = _controller.selection.baseOffset;
    if (editable == null || offset < 0) return bottom;
    final caret = editable.localToGlobal(
      editable.getLocalRectForCaret(TextPosition(offset: offset)).bottomLeft,
    );
    return Offset(caret.dx, bottom.dy);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final list = _autocomplete.currentState;
    if (list != null && list.isOpen) {
      final result = list.handleKeyEvent(event);
      if (result != KeyEventResult.ignored) return result;
    }
    final end = switch (event.logicalKey) {
      LogicalKeyboardKey.enter ||
      LogicalKeyboardKey.numpadEnter => MindMapEditEnd.returned,
      LogicalKeyboardKey.escape => MindMapEditEnd.escaped,
      LogicalKeyboardKey.tab => MindMapEditEnd.tabbed,
      _ => null,
    };
    if (end == null || event is KeyUpEvent) return KeyEventResult.ignored;
    // A held key acts once (D13); Shift-Tab and ⌥Tab do nothing here.
    if (event is KeyRepeatEvent) return KeyEventResult.handled;
    final keys = HardwareKeyboard.instance;
    final plain =
        !keys.isMetaPressed &&
        !keys.isControlPressed &&
        !keys.isAltPressed &&
        !keys.isShiftPressed;
    if (end == MindMapEditEnd.tabbed && !plain) return KeyEventResult.handled;
    widget.onEnd(end);
    return KeyEventResult.handled;
  }

  /// The text input itself; [_gestures] handles its pointer.
  Widget _editableText(TextStyle style, double lineHeight) => EditableText(
    key: _editable,
    controller: _controller,
    focusNode: _focus,
    style: style,
    cursorColor: OmColors.accent,
    backgroundCursorColor: OmColors.fg3,
    cursorWidth: 1.5,
    cursorHeight: lineHeight,
    selectionColor: OmColors.selection,
    // Not `maxLines: 1`: EditableText then drops a pasted line break
    // before [mindMapSingleLine] can make it a space (R7). The formatter
    // keeps the text one line, and the overflow box below never wraps it.
    // `minLines: 1` keeps the field one line tall (it defaults to
    // [maxLines]), so the line is centred in the card.
    minLines: 1,
    maxLines: 2,
    autocorrect: false,
    enableSuggestions: false,
    keyboardType: TextInputType.text,
    textInputAction: TextInputAction.done,
    inputFormatters: [mindMapSingleLine],
    onChanged: _changed,
    onSubmitted: (_) => widget.onEnd(MindMapEditEnd.returned),
    // [_gestures] takes the pointer: double- and triple-click select.
    rendererIgnoresPointer: true,
  );

  @override
  Widget build(BuildContext context) {
    final metrics = widget.metrics;
    final roleMetrics = metrics.of(widget.role);
    final style = mindMapTextStyle(metrics, widget.role, OmColors.fg0);
    final lineHeight = (style.fontSize ?? 14) * (style.height ?? 1.2);
    final field = _gestures.buildGestureDetector(
      behavior: HitTestBehavior.translucent,
      child: _editableText(style, lineHeight),
    );
    final placeholder = widget.placeholder;
    // The field keeps its place in the tree as the placeholder comes and
    // goes (its key keeps its state).
    final Widget text = placeholder == null
        ? field
        : Stack(
            alignment: AlignmentDirectional.centerStart,
            children: [
              if (_empty)
                Text(
                  placeholder,
                  maxLines: 1,
                  softWrap: false,
                  style: style.copyWith(
                    color: MindMapPaintStyle.standard.editingPlaceholder,
                  ),
                ),
              KeyedSubtree(key: _fieldKey, child: field),
            ],
          );
    final Widget body;
    if (widget.central) {
      body = DecoratedBox(
        decoration: BoxDecoration(
          color: mindMapPaper,
          borderRadius: BorderRadius.circular(widget.radius),
          border: Border.all(
            color: widget.error ? OmColors.danger : OmColors.fg2,
            width: widget.error ? 2 : 1,
          ),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: roleMetrics.padX),
          child: _unwrapped(text),
        ),
      );
    } else {
      // The painter draws the paper card, its border and any task box: the
      // field covers the text from where it starts to the border.
      final border = metrics.borderWidth;
      body = Padding(
        padding: EdgeInsets.fromLTRB(widget.textInset, border, border, border),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: mindMapPaper,
            borderRadius: BorderRadius.horizontal(
              right: Radius.circular(widget.radius - border),
            ),
          ),
          child: _unwrapped(text),
        ),
      );
    }
    final fitted = FittedBox(
      fit: BoxFit.fill,
      alignment: Alignment.topLeft,
      child: SizedBox.fromSize(
        size: widget.size,
        child: Actions(
          actions: {
            EditableTextTapOutsideIntent: _KeepFocusWhileListOpen(
              () => _listOpen,
            ),
          },
          child: body,
        ),
      ),
    );
    if (widget.central || !widget.wikilinks) return fitted;
    return Stack(
      fit: StackFit.expand,
      children: [
        fitted,
        // Zero-size; the list lives in the root Overlay.
        WikilinkAutocomplete(
          key: _autocomplete,
          controller: _controller,
          caretLocator: _caretGlobal,
          onNoteCreatedSelect: (_) {},
        ),
      ],
    );
  }
}

/// The field's pointer gestures: a text field's, with a triple-click that
/// selects the whole text (one line, whatever wraps it).
class _MindMapFieldGestures extends TextSelectionGestureDetectorBuilder {
  _MindMapFieldGestures({required super.delegate});

  @override
  void onTripleTapDown(TapDragDownDetails details) {
    if (!delegate.selectionEnabled) return;
    editableText.selectAll(SelectionChangedCause.tap);
  }
}

/// A press outside the field while the `[[` list shows is the list's (it
/// closes it, or chooses a row): the field keeps the focus. Otherwise the
/// field's default (it loses the focus).
class _KeepFocusWhileListOpen
    extends ContextAction<EditableTextTapOutsideIntent> {
  _KeepFocusWhileListOpen(this._listOpen);

  final bool Function() _listOpen;

  @override
  Object? invoke(EditableTextTapOutsideIntent intent, [BuildContext? context]) {
    if (_listOpen()) return null;
    return callingAction?.invoke(intent);
  }
}

/// [field] laid out wider than its box, so the text never wraps (the card
/// grows with the text, R26), clipped to the box.
Widget _unwrapped(Widget field) => ClipRect(
  child: LayoutBuilder(
    builder: (context, constraints) => OverflowBox(
      alignment: Alignment.centerLeft,
      minWidth: 0,
      maxWidth: constraints.maxWidth + _slack,
      child: Align(alignment: Alignment.centerLeft, child: field),
    ),
  ),
);

/// How much wider than its box the field lays out its text.
const _slack = 4000.0;

/// The refusal under the central node (D3-02): an alert chip with the
/// refusal (Key `mind-map-rename-error`) and, 14 below, `esc puts back
/// “<title>”` (none for a new map, which has no title to put back, #361).
class MindMapRenameError extends StatelessWidget {
  const MindMapRenameError({
    super.key,
    required this.message,
    required this.previousTitle,
  });

  final String message;

  /// The title Esc puts back; null for none.
  final String? previousTitle;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        key: const Key('mind-map-rename-error'),
        constraints: const BoxConstraints(minHeight: 31, maxWidth: 520),
        padding: const EdgeInsets.only(left: 12, right: 12),
        decoration: BoxDecoration(
          color: OmColors.dangerBg,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: OmColors.dangerLine),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const MindMapGlyph(
              LucideIcons.triangleAlert,
              size: 13,
              color: OmColors.danger,
            ),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                message,
                style: OmType.sans(
                  size: 12.5,
                  height: 1.2,
                  color: OmColors.danger,
                ),
              ),
            ),
          ],
        ),
      ),
      if (previousTitle case final title?) ...[
        const SizedBox(height: 14),
        Text(
          'esc puts back “$title”',
          style: OmType.mono(size: 11, height: 1.2, color: OmColors.fg2),
        ),
      ],
    ],
  );
}
