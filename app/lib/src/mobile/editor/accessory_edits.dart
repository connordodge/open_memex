// The keyboard accessory bar's list edits (WI #262, ruling Q9). Pure Dart:
// no Flutter imports. Each returns one edit of the whole field text, with
// the selection after it, or null when nothing changes.

import '../../editor/editor_rows.dart';
import '../../editor/list_indent.dart';

/// A line's leading indentation, then its list marker, if any: a task
/// (`- [ ] `, `- [x] `, or `- [ ]` ending the line, as `markdown_lines.dart`
/// reads it), a bullet (`- `, `* `, `+ `) or a numbered marker (`1. `,
/// `1) `).
final _lineStart = RegExp(
  r'([ \t]*)((?:[-*+] \[[ xX]\](?: |(?=\r?\n|$)))|(?:[-*+] )|'
  r'(?:\d{1,9}[.)] ))?',
);

final _task = RegExp(r'^[-*+] \[[ xX]\] ?$');
final _bullet = RegExp(r'^[-*+] $');

/// Checklist (`- [ ] `) on the caret's line, or on each line [selection]
/// touches: a line with no list marker gets `- [ ] ` after its indentation;
/// a task line (`- [ ] ` or `- [x] `, or the box ending the line) loses its
/// marker; a bullet or numbered line has its marker replaced. The caret
/// keeps its offset relative to the line text.
SegmentEdit? toggleChecklist(String text, SegmentSelection selection) =>
    _toggle(text, selection, marker: '- [ ] ', isSame: _task);

/// Bullet (`- `) on the caret's line, or on each line [selection] touches,
/// by the same rules as [toggleChecklist] with `- ` as the marker.
SegmentEdit? toggleBullet(String text, SegmentSelection selection) =>
    _toggle(text, selection, marker: '- ', isSame: _bullet);

/// Indent ([outdent] false) or outdent the list items [selection] touches,
/// by the desktop's Source-mode list rules: exactly
/// `indentListItems(text, selection, outdent: outdent, source: true)`.
SegmentEdit? indentLines(
  String text,
  SegmentSelection selection, {
  bool outdent = false,
}) => indentListItems(text, selection, outdent: outdent, source: true);

/// One touched line's marker change: in the old text, `[at, at + removed)`
/// becomes [inserted].
typedef _Change = ({int at, int removed, String inserted});

/// Sets [marker] on every line [selection] touches, or removes it from all
/// of them when each already has a marker [isSame] matches. A line's other
/// list marker is replaced; its indentation stays.
SegmentEdit? _toggle(
  String text,
  SegmentSelection selection, {
  required String marker,
  required RegExp isSame,
}) {
  final lines = _touchedLineStarts(text, selection);
  final found = [
    for (final start in lines) (start, _lineStart.matchAsPrefix(text, start)!),
  ];
  final remove = found.every((f) => isSame.hasMatch(f.$2.group(2) ?? ''));
  final changes = <_Change>[];
  for (final (start, m) in found) {
    final at = start + m.group(1)!.length;
    final old = m.group(2) ?? '';
    if (!remove && isSame.hasMatch(old)) continue;
    final inserted = remove ? '' : marker;
    changes.add((at: at, removed: old.length, inserted: inserted));
  }
  if (changes.isEmpty) return null;

  final out = StringBuffer();
  var from = 0;
  for (final c in changes) {
    out
      ..write(text.substring(from, c.at))
      ..write(c.inserted);
    from = c.at + c.removed;
  }
  out.write(text.substring(from));
  final edit = SegmentEdit.diff(text, out.toString());
  return SegmentEdit(
    start: edit.start,
    end: edit.end,
    replacement: edit.replacement,
    selection: SegmentSelection(
      baseOffset: _map(changes, selection.baseOffset),
      extentOffset: _map(changes, selection.extentOffset),
    ),
  );
}

/// The start offset of each line [selection] touches, top first. A range
/// ending at the very start of a line does not touch that line.
List<int> _touchedLineStarts(String text, SegmentSelection selection) {
  var end = selection.end;
  if (!selection.isCollapsed && end > 0 && text[end - 1] == '\n') end--;
  final first = selection.start == 0
      ? 0
      : text.lastIndexOf('\n', selection.start - 1) + 1;
  final starts = [first];
  for (var i = text.indexOf('\n', first); i >= 0 && i < end;) {
    starts.add(i + 1);
    i = text.indexOf('\n', i + 1);
  }
  return starts;
}

/// [offset] of the old text in the new one: past a changed marker it moves
/// by the marker's change in length; inside a marker (or at its start) it
/// lands after the new marker.
int _map(List<_Change> changes, int offset) {
  var shift = 0;
  for (final c in changes) {
    if (offset < c.at) break;
    if (offset <= c.at + c.removed) {
      return c.at + shift + c.inserted.length;
    }
    shift += c.inserted.length - c.removed;
  }
  return offset + shift;
}
