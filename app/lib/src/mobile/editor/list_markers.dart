// The pure list-marker model of the mobile live-preview editor (Spec #299
// Req 11, WI #303, rulings D6, D8, D13).
//
// Pure Dart: no Flutter imports (D13), so the field's controller (#305,
// D8) and its formatter chain (D6) call these functions with plain values.
// Items are exactly the bullet, numbered, task and quote lines of
// `classifyLines`/`splitRows` (lead ruling 2026-12-02: `1) x` is plain).
// Offsets are UTF-16 code units into the field's text.

import '../../editor/editor_rows.dart';
import '../../editor/markdown_lines.dart';
import '../../editor/row_edits.dart';

/// The kind of an item line's marker.
enum ListMarkerKind {
  /// `- `, `* ` or `+ `.
  bullet,

  /// `N. ` ([ListMarker.number] holds `N` as written).
  numbered,

  /// `- [ ] ` with any bullet character.
  taskUnchecked,

  /// `- [x] ` or `- [X] ` with any bullet character.
  taskChecked,

  /// `> ` (or a bare `>` ending the line).
  quote,
}

/// One item line's marker: `[start, end)` is the line's leading
/// indentation, its marker and the separating space; the item's text
/// starts at [textStart].
class ListMarker {
  const ListMarker({
    required this.start,
    required this.end,
    required this.textStart,
    required this.kind,
    required this.indent,
    this.number,
  });

  /// The line's first offset (the marker range's start).
  final int start;

  /// Just past the marker range (indentation, marker and separator).
  final int end;

  /// Where the item's text starts.
  final int textStart;

  final ListMarkerKind kind;

  /// The nesting level: leading indentation in columns, a tab counting 4
  /// (as `ReadBlock.indent`).
  final int indent;

  /// The number as written for [ListMarkerKind.numbered], else null.
  final String? number;
}

/// A text field's value in plain Dart (a `TextEditingValue` without
/// Flutter): its text, selection and composing range. A collapsed
/// [composing] (such as `SegmentSelection.collapsed(-1)`) means nothing is
/// being composed.
typedef MarkerFieldValue = ({
  String text,
  SegmentSelection selection,
  SegmentSelection composing,
});

/// The marker of every item line of [text], in line order.
List<ListMarker> listMarkers(String text) => [
  for (final line in classifyLines(text, atSegmentStart: true))
    if (line.isItem)
      ListMarker(
        start: line.start,
        end: line.textStart,
        textStart: line.textStart,
        kind: _kindOf(line),
        indent: line.indent,
        number: line.number,
      ),
];

ListMarkerKind _kindOf(MdLine line) => switch (line.kind) {
  MdLineKind.numbered => ListMarkerKind.numbered,
  MdLineKind.task =>
    line.done ? ListMarkerKind.taskChecked : ListMarkerKind.taskUnchecked,
  MdLineKind.quote => ListMarkerKind.quote,
  _ => ListMarkerKind.bullet,
};

/// The marker of [markers] (in line order) whose range holds [offset]:
/// `[start, end)` when [atLineStart], else only its inside `(start, end)`.
/// Null when none does.
ListMarker? _markerAt(
  List<ListMarker> markers,
  int offset, {
  required bool atLineStart,
}) {
  for (final m in markers) {
    if (offset < m.start) return null;
    if (offset < m.end && (atLineStart || offset > m.start)) return m;
  }
  return null;
}

/// The end of the content of the line above the one starting at
/// [lineStart] (before its `\n` or `\r\n`). [lineStart] must be above 0.
int _endOfLineAbove(String text, int lineStart) {
  final lf = lineStart - 1;
  return lf > 0 && text.codeUnitAt(lf - 1) == _cr ? lf - 1 : lf;
}

const _cr = 0x0D;

/// The caret clamp of Spec #299 Req 11 (D8): [next] with any edge that
/// falls in a marker moved out of it; [old] is the selection before the
/// update. Unchanged while [composing]. Never changes text.
SegmentSelection clampSelection(
  String text,
  SegmentSelection old,
  SegmentSelection next, {
  required bool composing,
}) {
  if (composing) return next;
  final markers = listMarkers(text);
  if (next.isCollapsed) {
    final m = _markerAt(markers, next.extentOffset, atLineStart: true);
    if (m == null) return next;
    // Moving left from this item's text start: to the end of the line
    // above; on the first line the caret stays at the text start. A left
    // arrow moves exactly one unit (the unit before a text start is always
    // one ASCII unit), so any other offset in the marker is a tap, as is
    // a caret placed by an edit (a marker Backspace puts it at the line
    // start, at least two units back).
    final movingLeft =
        old.isCollapsed &&
        old.extentOffset == m.textStart &&
        next.extentOffset == m.textStart - 1;
    if (movingLeft && m.start > 0) {
      return SegmentSelection.collapsed(_endOfLineAbove(text, m.start));
    }
    return SegmentSelection.collapsed(m.textStart);
  }
  // A range: a start edge inside a marker goes to the line start, an end
  // edge inside a marker to the text start; an edge at either boundary
  // stays. The selection keeps its direction.
  final start =
      _markerAt(markers, next.start, atLineStart: false)?.start ?? next.start;
  final end =
      _markerAt(markers, next.end, atLineStart: false)?.textStart ?? next.end;
  return next.baseOffset < next.extentOffset
      ? SegmentSelection(baseOffset: start, extentOffset: end)
      : SegmentSelection(baseOffset: end, extentOffset: start);
}

/// The marker Backspace of Spec #299 Req 11 (D6): when [next] is [old] with
/// the one code unit before a collapsed caret at an item's text start
/// removed, `backspaceAtStart` on [old]'s text. Null otherwise, and when
/// either value has a non-collapsed composing range.
SegmentEdit? markerBackspace(MarkerFieldValue old, MarkerFieldValue next) {
  if (!old.composing.isCollapsed || !next.composing.isCollapsed) return null;
  if (!old.selection.isCollapsed || !next.selection.isCollapsed) return null;
  final caret = old.selection.extentOffset;
  if (caret < 1 || caret > old.text.length) return null;
  if (next.selection.extentOffset != caret - 1) return null;
  if (next.text.length != old.text.length - 1) return null;
  if (next.text != old.text.replaceRange(caret - 1, caret, '')) return null;
  final rows = splitRows(old.text, atSegmentStart: true);
  final row = rows.indexWhere((r) => r.isItem && r.textStart == caret);
  if (row < 0) return null;
  return backspaceAtStart(old.text, rows, row);
}
