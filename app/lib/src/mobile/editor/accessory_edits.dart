// The keyboard accessory bar's list edits (WI #262, ruling Q9). Pure Dart:
// no Flutter imports. Each returns one edit of the whole field text, with
// the selection after it, or null when nothing changes.

import '../../editor/editor_rows.dart';

/// Checklist (`- [ ] `) on the caret's line, or on each line [selection]
/// touches: a line with no list marker gets `- [ ] ` after its indentation;
/// a task line (`- [ ] ` or `- [x] `) loses its marker; a bullet or numbered
/// line has its marker replaced. The caret keeps its offset relative to the
/// line text.
SegmentEdit? toggleChecklist(String text, SegmentSelection selection) => null;

/// Bullet (`- `) on the caret's line, or on each line [selection] touches,
/// by the same rules as [toggleChecklist] with `- ` as the marker.
SegmentEdit? toggleBullet(String text, SegmentSelection selection) => null;

/// Indent ([outdent] false) or outdent the list items [selection] touches,
/// by the desktop's Source-mode list rules: exactly
/// `indentListItems(text, selection, outdent: outdent, source: true)`.
SegmentEdit? indentLines(
  String text,
  SegmentSelection selection, {
  bool outdent = false,
}) => null;
