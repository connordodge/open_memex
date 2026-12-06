// What the Map view tells Text view to show (Spec #349 R10, R52; WI #359):
// a reveal request at a place in the editor's body, the node a conflict
// hunk touches, and the Text badge's counts.

import 'dart:math' as math;

import '../../editor/conflict_merge.dart';
import '../../editor/segments.dart';
import '../../mind_map/mind_map_document.dart';
import '../../mind_map/mind_map_layout.dart';
import '../../state/note_reveal.dart';

/// A reveal of UTF-16 [offset] of the editor's live body [content] in note
/// [noteId] (the start of a line), a third of the way down Text view.
NoteRevealRequest mindMapRevealAt(String noteId, String content, int offset) {
  final segments = split(content, isDaily: false);
  var start = 0;
  for (var i = 0; i < segments.length; i++) {
    final length = switch (segments[i]) {
      TextSegment(:final text) => text.length,
      TransclusionSegment(:final raw) => raw.length,
      FooterSegment(:final raw) => raw?.length ?? 0,
    };
    if (segments[i] is TextSegment && offset <= start + length) {
      return NoteRevealRequest(
        noteId,
        RevealAtText(segment: i, start: offset - start, content: content),
        const RevealThird(),
        flash: true,
        leaveSource: true,
      );
    }
    start += length;
  }
  return NoteRevealRequest(
    noteId,
    RevealAtText(segment: 0, start: 0, content: content),
    const RevealThird(),
    leaveSource: true,
  );
}

/// The UTF-16 offset in [doc]'s body where line [line] starts (the body's
/// end past the last line).
int mindMapLineOffset(MindMapDocument doc, int line) {
  var offset = 0;
  for (var i = 0; i < line && i < doc.lines.length; i++) {
    offset += doc.lines[i].length;
  }
  return offset;
}

/// The node whose line [hunk] touches in [doc] (its item line or one of its
/// note lines), or null when the hunk is in no node (R52).
MindMapNode? mindMapConflictNode(MindMapDocument doc, ConflictHunk hunk) {
  final from = hunk.localStart;
  final to = math.max(hunk.localEnd, from + 1);
  bool touches(int line) => line >= from && line < to;
  for (final node in doc.nodes) {
    if (touches(node.firstLine) || node.continuationLines.any(touches)) {
      return node;
    }
  }
  return null;
}

/// The name the conflict banner gives the place of [hunk]: its node's text
/// as shown, else the map's title.
String mindMapConflictName(MindMapDocument doc, ConflictHunk hunk) {
  final node = mindMapConflictNode(doc, hunk);
  return node == null ? doc.title : mindMapText(node);
}

/// The Text badge's counts, e.g. `1 paragraph and 1 heading` (R10); empty
/// when nothing is off the map.
String mindMapOffMapCounts(MindMapOffMap off) {
  String count(int n, String one, String many) => '$n ${n == 1 ? one : many}';
  final parts = [
    if (off.paragraphs > 0) count(off.paragraphs, 'paragraph', 'paragraphs'),
    if (off.headings > 0) count(off.headings, 'heading', 'headings'),
    if (off.tables > 0) count(off.tables, 'table', 'tables'),
    if (off.codeBlocks > 0) count(off.codeBlocks, 'code block', 'code blocks'),
    if (off.yamlBlocks > 0) count(off.yamlBlocks, 'YAML block', 'YAML blocks'),
  ];
  if (parts.length < 2) return parts.join();
  return '${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}';
}

/// The Text badge tooltip's second line (R10).
String mindMapOffMapSentence(MindMapOffMap off) {
  final total =
      off.paragraphs +
      off.headings +
      off.tables +
      off.codeBlocks +
      off.yamlBlocks;
  final verb = total == 1 ? 'isn’t' : 'aren’t';
  return '${mindMapOffMapCounts(off)} $verb on the map. '
      'Map edits never change them.';
}
