// Pure-Dart finder for a note's `## Auto-added links` section and its Note
// footer split (Spec #349 D1, WI #355). No Flutter imports.
//
// SKELETON (test(#355)): signatures only; the implementer moves the finder
// out of `state/echo_link_actions.dart` into these functions.

/// The heading of the section `add-link` (kind `references`) writes links
/// under (crates/memex-mcp/src/md_links.rs).
const autoAddedLinksHeading = '';

/// [text] split into its body and its Note footer (from the footer's marker
/// line to the end, byte for byte, or empty without one), as
/// `split(text, isDaily: false)`'s last `FooterSegment.raw` locates it.
/// `body + footer == text` always.
({String body, String footer}) splitNoteFooter(String text) =>
    (body: '', footer: '');

/// The index of the `## Auto-added links` heading in [lines] (compared
/// trimmed), or -1 without one.
int autoAddedLinksStart(List<String> lines) => -1;

/// Where the section headed at [start] ends (exclusive): the next line
/// starting `# `, `## ` or `###`, as md_links.rs walks it, or
/// `lines.length`.
int autoAddedLinksEnd(List<String> lines, int start) => 0;

/// The non-blank lines of [body]'s `## Auto-added links` section, if any.
List<String> autoAddedLinksLines(String body) => const [];
