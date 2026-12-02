// WI #304 (Spec #299 Reqs 1-7, 9, 10, 18, 22; rulings D7, D16, D17): the
// mobile editor field's live-preview controller.
//
// A thin layer over the pure model (`live_preview_model.dart`, #302): each
// `buildTextSpan` refreshes the model from the current value (its per-line
// cache parses only the lines an edit changed) and turns the model's lines,
// tokens, hidden ranges and revealed set into one TextSpan in the read view's
// styles (`markdown_styles.dart`, #301). Hidden markup keeps its characters
// at zero width, so the span's text is always the field's text.
//
// WI #306 (Reqs 4, 8, 14-16): fenced code lines draw in the read view's code
// text; fence, rule, image and transclusion lines hide their markup (the
// decoration layer draws the code box, rule, image block and excerpt
// glyph); an image line's first code unit reserves its block's height and a
// transclusion's last `[` the room of its glyph.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../db.dart' show NoteTitle;
import '../../editor/editor_rows.dart' show SegmentSelection;
import '../../state/note_title_lookup.dart';
import '../../theme/colors.dart';
import '../markdown/markdown_styles.dart';
import '../read/read_blocks.dart' show ReadSpanKind;
import 'live_preview_decorations.dart'
    show ListLineStyles, clampMarkerSelection, excerptGlyphRoom;
import 'live_preview_model.dart';

/// Hidden markup: zero width, its characters kept. A run at font size 0 adds
/// no height to its line.
const TextStyle _hiddenStyle = TextStyle(
  fontSize: 0,
  letterSpacing: 0,
  wordSpacing: 0,
);

/// Revealed markup and a table's delimiter line: `fg2`.
const TextStyle _fg2 = TextStyle(color: OmColors.fg2);

/// A table header cell's text: bold.
const TextStyle _bold = TextStyle(fontWeight: FontWeight.w700);

/// The composing range's underline.
const TextDecoration _composingUnderline = TextDecoration.underline;

/// The caret's height per unit of its line's (scaled) font size: the 21 pt
/// caret the 17 pt body has always had (Req 6: the caret's height follows
/// its line's text size).
const double _caretPerFontSize = 21 / 17;

/// The height an image block's line takes before the block has reported
/// its own: the read view's loading fill (pack 260).
const double mobileImageLoadingHeight = 236;

/// The mobile editor field's controller (Spec #299 Req 1): draws the field's
/// markdown rendered in place, with markup hidden (zero width, its
/// characters kept) except around the caret or selection while the field
/// has focus.
///
/// The span [buildTextSpan] returns holds only TextSpans and its
/// `toPlainText()` equals [text] code unit for code unit (Req 2), so the
/// caret and selection map to the right code units.
class LivePreviewController extends TextEditingController {
  LivePreviewController({super.text});

  final LivePreviewModel _model = LivePreviewModel();

  bool _focused = false;

  /// Whether the reveal is frozen ([freezeReveal]) and the selection it
  /// keeps revealing (null: none).
  bool _frozen = false;
  SegmentSelection? _frozenSelection;

  List<NoteTitle>? _titleList;
  NoteTitleLookup _titles = NoteTitleLookup.unloaded;

  /// The laid-out height of each image block, by its Attachment's path, as
  /// the decoration layer last measured it.
  final Map<String, double> _imageHeights = {};

  /// Every write, programmatic ones included, keeps the selection out of
  /// list and quote markers (D8, #305): selection only, skipped while the
  /// IME composes.
  @override
  set value(TextEditingValue newValue) {
    super.value = clampMarkerSelection(value, newValue);
  }

  /// Whether the field has focus (D7: the editor's focus listener sets it).
  /// Without focus nothing is revealed. A change notifies listeners with the
  /// value unchanged.
  bool get focused => _focused;
  set focused(bool value) {
    if (value == _focused) return;
    _focused = value;
    notifyListeners();
  }

  /// The vault's note titles a wikilink resolves against (the read view's
  /// `NoteTitleLookup`); null while they are not loaded, when every
  /// wikilink resolves. Setting it doesn't notify: the editor sets it while
  /// it builds the field, which then draws with it.
  set noteTitles(List<NoteTitle>? titles) {
    if (identical(titles, _titleList)) return;
    _titleList = titles;
    _titles = titles == null
        ? NoteTitleLookup.unloaded
        : NoteTitleLookup.of(titles);
  }

  /// Keeps the revealed set as it is now: later selection changes don't
  /// change it until [thawReveal]. Never changes the value.
  void freezeReveal() {
    if (_frozen) return;
    _frozen = true;
    _frozenSelection = _selection();
  }

  /// Ends [freezeReveal]: the reveal follows the current selection again,
  /// and listeners are notified with the value unchanged.
  void thawReveal() {
    if (!_frozen) return;
    _frozen = false;
    _frozenSelection = null;
    notifyListeners();
  }

  /// The model's lines of the current text, in order (the decoration
  /// layer's block lines, #306).
  List<PreviewLine> get previewLines {
    _model.update(text);
    return _model.lines;
  }

  /// The indices of the lines whose line markup the field shows now (Req
  /// 8): the lines [buildTextSpan] reveals, a frozen reveal included.
  Set<int> get revealedLines {
    final text = this.text;
    _model.update(text);
    return _model.revealedLines(
      selection: _revealSelection(text.length),
      focused: _focused,
    );
  }

  /// The height the line of an image block of the Attachment at [path]
  /// takes while the block shows: the block's last reported height, else
  /// [mobileImageLoadingHeight].
  double imageBlockHeight(String path) =>
      _imageHeights[path] ?? mobileImageLoadingHeight;

  /// Records the laid-out [height] of the image block of the Attachment at
  /// [path] (its picture loaded, failed or changed width). When it differs
  /// from the height its line takes, listeners are notified with the value
  /// unchanged so the line takes the new height; the text, selection and
  /// composing range never change.
  void reportImageBlockHeight(String path, double height) {
    if ((imageBlockHeight(path) - height).abs() < 0.01) return;
    _imageHeights[path] = height;
    notifyListeners();
  }

  /// The selection the reveal follows: the frozen one while frozen.
  SegmentSelection? _revealSelection(int length) =>
      _frozen ? _clamped(_frozenSelection, length) : _selection();

  /// The current selection as the model takes it; null when invalid.
  SegmentSelection? _selection() {
    final s = selection;
    if (!s.isValid) return null;
    return SegmentSelection(
      baseOffset: s.baseOffset,
      extentOffset: s.extentOffset,
    );
  }

  /// [s] with both ends at most [length]: a reveal frozen before the text
  /// changed (an edit during a freeze) stays inside the new text.
  static SegmentSelection? _clamped(SegmentSelection? s, int length) =>
      s == null
      ? null
      : SegmentSelection(
          baseOffset: math.min(s.baseOffset, length),
          extentOffset: math.min(s.extentOffset, length),
        );

  /// The caret's height for [context]'s text scale: the scaled font size of
  /// the line the selection's extent is on (a heading's, else [style]'s)
  /// times the body's caret ratio (Req 6). Taller on a heading line larger
  /// than the body.
  double caretHeight(BuildContext context, TextStyle style) {
    _model.update(text);
    var size = style.fontSize ?? 14;
    final s = selection;
    if (s.isValid) {
      final line = _lineAt(s.extentOffset);
      if (line != null && line.kind == PreviewLineKind.heading) {
        size =
            MobileMarkdownStyles.of(context).heading(line.md.level).fontSize ??
            size;
      }
    }
    return MediaQuery.textScalerOf(context).scale(size) * _caretPerFontSize;
  }

  /// The line holding [offset] (the last line starting at or before it).
  PreviewLine? _lineAt(int offset) {
    final lines = _model.lines;
    if (lines.isEmpty) return null;
    var lo = 0;
    var hi = lines.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (lines[mid].start <= offset) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo == 0 ? lines.first : lines[lo - 1];
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final text = this.text;
    _model.update(text);
    final styles = MobileMarkdownStyles.of(context);
    final selection = _revealSelection(text.length);
    final layers = <_Layer>[];
    final markers = ListLineStyles(context, style, text);

    // Line constructs, then each styled line's tokens.
    for (final line in _model.lines) {
      _addLine(layers, line, styles, markers);
    }

    // Revealed markup: fg2 at normal width.
    for (final token in _model.revealedTokens(
      selection: selection,
      focused: _focused,
    )) {
      final line = _lineAt(token.span.start);
      if (line == null || !_styled(line.kind)) continue;
      for (final h in token.hidden) {
        layers.add(_Layer(h.start, h.end, _fg2));
      }
    }
    final lines = _model.lines;
    final revealed = _model.revealedLines(
      selection: selection,
      focused: _focused,
    );
    for (final i in revealed) {
      final line = lines[i];
      if (!_revealsInFg2(line.kind)) continue;
      for (final h in line.hidden) {
        layers.add(_Layer(h.start, h.end, _fg2));
      }
    }

    // Hidden markup, on the lines that hide theirs.
    final hidden = _model.hiddenRanges(selection: selection, focused: _focused);
    var at = 0;
    for (final h in hidden) {
      while (at < lines.length - 1 && lines[at].end <= h.start) {
        at++;
      }
      if (_hides(lines[at].kind)) {
        layers.add(_Layer(h.start, h.end, _hiddenStyle));
      }
    }

    // The room of the drawn blocks, over their hidden markup (#306): an
    // image block's height, an excerpt glyph's width.
    final scaler = MediaQuery.textScalerOf(context);
    for (final (i, line) in lines.indexed) {
      if (line.kind != PreviewLineKind.imageLine &&
          line.kind != PreviewLineKind.transclusionLine) {
        continue;
      }
      if (revealed.contains(i)) continue;
      final run = _blockRun(line, scaler);
      if (run != null) layers.add(run);
    }

    // The composing range, underlined (Req 18).
    if (withComposing && value.isComposingRangeValid) {
      layers.add(
        _Layer(value.composing.start, value.composing.end, null, compose: true),
      );
    }

    return TextSpan(style: style, children: _runs(text, layers));
  }

  /// Adds line [line]'s layers: its construct's style, then its tokens'.
  void _addLine(
    List<_Layer> layers,
    PreviewLine line,
    MobileMarkdownStyles styles,
    ListLineStyles markers,
  ) {
    switch (line.kind) {
      case PreviewLineKind.heading:
        // The terminator too: the line takes the heading's height.
        layers.add(_Layer(line.start, line.end, styles.heading(line.md.level)));
      case PreviewLineKind.listItem || PreviewLineKind.quote:
        // The marker hidden under its drawn glyph (#305).
        for (final r in markers.runsOf(line.md)) {
          layers.add(_Layer(r.start, r.end, r.style));
        }
      case PreviewLineKind.tableDelimiter:
        // A table's delimiter line: the raw text in fg2.
        if (line.contentEnd > line.start) {
          layers.add(_Layer(line.start, line.contentEnd, _fg2));
        }
      case PreviewLineKind.fenceInside:
        // The read view's code text; the terminator too, so the line takes
        // the code text's height.
        layers.add(_Layer(line.start, line.end, styles.codeBlockText));
      case PreviewLineKind.tableHeader:
        for (final c in line.cells) {
          if (!c.isEmpty) layers.add(_Layer(c.start, c.end, _bold));
        }
        _addPipes(layers, line);
      case PreviewLineKind.tableBody:
        _addPipes(layers, line);
      case PreviewLineKind.plain ||
          PreviewLineKind.blank ||
          PreviewLineKind.fenceOpen ||
          PreviewLineKind.fenceClose ||
          PreviewLineKind.rule ||
          PreviewLineKind.imageLine ||
          PreviewLineKind.transclusionLine ||
          PreviewLineKind.frontmatter:
        // Block lines' markup hides (the decoration layer draws the block);
        // the others draw as typed.
        break;
    }
    if (!_styled(line.kind)) return;
    for (final token in line.tokens) {
      final shown = token.shown;
      if (shown.isEmpty) continue;
      layers.add(_Layer(shown.start, shown.end, _tokenStyle(token)));
    }
  }

  /// The run over hidden block line [line] that takes its drawn block's
  /// room (null when there is none): an image line's first code unit is
  /// transparent and as tall as its block, so the line takes the block's
  /// height; a transclusion's last `[` is as wide as the excerpt glyph and
  /// its gap, so the title starts after the glyph.
  _Layer? _blockRun(PreviewLine line, TextScaler scaler) {
    if (line.kind == PreviewLineKind.imageLine) {
      final image = line.image;
      if (image == null || line.contentEnd <= line.start) return null;
      final height = imageBlockHeight(image.target.path);
      return _Layer(
        line.start,
        line.start + 1,
        TextStyle(
          fontSize: 1,
          height: height / scaler.scale(1),
          letterSpacing: 0,
          wordSpacing: 0,
          color: Colors.transparent,
        ),
      );
    }
    for (final token in line.tokens) {
      if (token.kind != PreviewTokenKind.transclusion) continue;
      final title = token.shown;
      if (title.isEmpty || title.start <= token.span.start) return null;
      return _Layer(
        title.start - 1,
        title.start,
        _hiddenStyle.copyWith(letterSpacing: excerptGlyphRoom(scaler)),
      );
    }
    return null;
  }

  void _addPipes(List<_Layer> layers, PreviewLine line) {
    for (final p in line.pipes) {
      layers.add(_Layer(p, p + 1, _fg2));
    }
  }

  /// The read view's style of [token]'s shown text.
  TextStyle? _tokenStyle(PreviewToken token) => switch (token.kind) {
    PreviewTokenKind.bold => MobileMarkdownStyles.span(ReadSpanKind.bold),
    PreviewTokenKind.italic => MobileMarkdownStyles.span(ReadSpanKind.italic),
    PreviewTokenKind.boldItalic => MobileMarkdownStyles.span(
      ReadSpanKind.boldItalic,
    ),
    PreviewTokenKind.strike => MobileMarkdownStyles.span(ReadSpanKind.strike),
    PreviewTokenKind.code => MobileMarkdownStyles.span(ReadSpanKind.code),
    PreviewTokenKind.link ||
    PreviewTokenKind.attachment ||
    PreviewTokenKind.bareUrl => MobileMarkdownStyles.span(ReadSpanKind.link),
    PreviewTokenKind.wikilink ||
    PreviewTokenKind.transclusion => MobileMarkdownStyles.span(
      ReadSpanKind.wikilink,
      resolved: _titles.resolves(token.target ?? ''),
    ),
    PreviewTokenKind.tag => MobileMarkdownStyles.span(ReadSpanKind.tag),
  };
}

/// Whether a line of [kind] renders its tokens and hides their markup (the
/// rest draw raw: tables per Req 5, fenced code and frontmatter; an image
/// line's markdown shows in the body style once revealed, Req 15).
bool _styled(PreviewLineKind kind) => switch (kind) {
  PreviewLineKind.plain ||
  PreviewLineKind.heading ||
  PreviewLineKind.listItem ||
  PreviewLineKind.quote ||
  PreviewLineKind.transclusionLine => true,
  _ => false,
};

/// Whether a line of [kind] draws its hidden markup at zero width: the
/// styled lines, and the block lines the decoration layer draws.
bool _hides(PreviewLineKind kind) => switch (kind) {
  PreviewLineKind.fenceOpen ||
  PreviewLineKind.fenceClose ||
  PreviewLineKind.rule ||
  PreviewLineKind.imageLine => true,
  _ => _styled(kind),
};

/// Whether a revealed line of [kind] draws its line markup in `fg2` (an
/// image line's markdown keeps the body style, Req 15).
bool _revealsInFg2(PreviewLineKind kind) => switch (kind) {
  PreviewLineKind.heading ||
  PreviewLineKind.rule ||
  PreviewLineKind.fenceOpen ||
  PreviewLineKind.fenceClose ||
  PreviewLineKind.transclusionLine => true,
  _ => false,
};

/// One style over `[start, end)` of the text. Later layers merge over
/// earlier ones; [compose] underlines (keeping any other decoration).
class _Layer {
  const _Layer(this.start, this.end, this.style, {this.compose = false});

  final int start;
  final int end;
  final TextStyle? style;
  final bool compose;
}

/// [text] as runs styled by [layers]: one TextSpan per stretch over which
/// the same layers apply, together spelling [text] exactly.
List<TextSpan> _runs(String text, List<_Layer> layers) {
  // Boundary events: (offset, layer index, opens).
  final events = <(int, int, bool)>[];
  for (final (i, l) in layers.indexed) {
    if (l.end <= l.start) continue;
    events
      ..add((l.start, i, true))
      ..add((l.end, i, false));
  }
  events.sort((a, b) => a.$1.compareTo(b.$1));

  final spans = <TextSpan>[];
  final active = <int>[];
  var from = 0;
  void emit(int to) {
    if (to <= from) return;
    spans.add(
      TextSpan(text: text.substring(from, to), style: _merge(active, layers)),
    );
    from = to;
  }

  var e = 0;
  while (e < events.length) {
    final offset = events[e].$1;
    emit(offset);
    while (e < events.length && events[e].$1 == offset) {
      final (_, i, opens) = events[e];
      if (opens) {
        active.add(i);
      } else {
        active.remove(i);
      }
      e++;
    }
  }
  emit(text.length);
  return spans;
}

/// The style of the [active] layers, merged in layer order.
TextStyle? _merge(List<int> active, List<_Layer> layers) {
  if (active.isEmpty) return null;
  final order = [...active]..sort();
  TextStyle? style;
  var compose = false;
  for (final i in order) {
    final layer = layers[i];
    if (layer.compose) {
      compose = true;
      continue;
    }
    final s = layer.style;
    if (s == null) continue;
    style = style == null ? s : style.merge(s);
  }
  if (compose) {
    final decoration = style?.decoration;
    style = (style ?? const TextStyle()).copyWith(
      decoration: decoration == null
          ? _composingUnderline
          : TextDecoration.combine([decoration, _composingUnderline]),
    );
  }
  return style;
}
