// The pure list-marker model of the mobile live-preview editor (Spec #299
// Req 11, WI #303, rulings D6, D8, D13).
//
// Pure Dart: no Flutter imports (D13), so the field's controller (#305,
// D8) and its formatter chain (D6) call these functions with plain values.
// Items are exactly the bullet, numbered, task and quote lines of
// `classifyLines`/`splitRows` (lead ruling 2026-12-02: `1) x` is plain).
// Offsets are UTF-16 code units into the field's text.

import '../../editor/editor_rows.dart';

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
List<ListMarker> listMarkers(String text) => const [];

/// The caret clamp of Spec #299 Req 11 (D8): [next] with any edge that
/// falls in a marker moved out of it; [old] is the selection before the
/// update. Unchanged while [composing]. Never changes text.
SegmentSelection clampSelection(
  String text,
  SegmentSelection old,
  SegmentSelection next, {
  required bool composing,
}) => next;

/// The marker Backspace of Spec #299 Req 11 (D6): when [next] is [old] with
/// the one code unit before a collapsed caret at an item's text start
/// removed, `backspaceAtStart` on [old]'s text. Null otherwise, and when
/// either value has a non-collapsed composing range.
SegmentEdit? markerBackspace(MarkerFieldValue old, MarkerFieldValue next) =>
    null;
