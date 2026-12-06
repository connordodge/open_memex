// Pure-Dart finder for a note's `## Auto-added links` section and its Note
// footer split (Spec #349 D1, WI #355). Moved out of
// `state/echo_link_actions.dart`, which calls it. No Flutter imports.

import 'segments.dart' show FooterSegment, split;

/// The heading of the section `add-link` (kind `references`) writes links
/// under (crates/memex-mcp/src/md_links.rs).
const autoAddedLinksHeading = '## Auto-added links';

/// [text] split into its body and its Note footer (from the footer's marker
/// line to the end, byte for byte, or empty without one), as
/// `split(text, isDaily: false)`'s last `FooterSegment.raw` locates it.
/// `body + footer == text` always.
({String body, String footer}) splitNoteFooter(String text) {
  final last = split(text, isDaily: false).last;
  final raw = last is FooterSegment ? last.raw : null;
  if (raw == null) return (body: text, footer: '');
  return (body: text.substring(0, text.length - raw.length), footer: raw);
}

/// The index of the `## Auto-added links` heading in [lines] (compared
/// trimmed), or -1 without one.
int autoAddedLinksStart(List<String> lines) =>
    lines.indexWhere((line) => line.trim() == autoAddedLinksHeading);

/// Where the section headed at [start] ends (exclusive): the next line
/// starting `# `, `## ` or `###`, as md_links.rs walks it, or
/// `lines.length`.
int autoAddedLinksEnd(List<String> lines, int start) {
  for (var i = start + 1; i < lines.length; i++) {
    final line = lines[i];
    if (line.startsWith('# ') ||
        line.startsWith('## ') ||
        line.startsWith('###')) {
      return i;
    }
  }
  return lines.length;
}

/// The non-blank lines of [body]'s `## Auto-added links` section, if any.
List<String> autoAddedLinksLines(String body) {
  final lines = body.split('\n');
  final start = autoAddedLinksStart(lines);
  if (start < 0) return const [];
  return [
    for (final line in lines.sublist(
      start + 1,
      autoAddedLinksEnd(lines, start),
    ))
      if (line.trim().isNotEmpty) line,
  ];
}
