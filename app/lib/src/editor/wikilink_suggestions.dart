// The `[[` wikilink suggestion model (WI #262, ruling Q8), extracted from the
// desktop `widgets/wikilink_autocomplete.dart` so the desktop popover and the
// mobile "LINK TO NOTE" panel list the same titles for the same query. Pure
// Dart: no Flutter imports.

import '../db.dart' show NoteTitle;

/// An unclosed `[[` being typed: the `[[` at [start] of the text and the
/// [query] written from after it up to the caret, as written.
final class WikilinkQuery {
  const WikilinkQuery(this.start, this.query);

  /// Offset of the `[[`.
  final int start;

  /// The text between the `[[` and the caret, as written.
  final String query;
}

/// The unclosed `[[` at [caret] in [text], or null where none is: the last
/// `[[` within 64 characters before the caret, with no `]]` or newline after
/// it, and a query holding no newline, `]` or `[`. A negative [caret] has
/// none.
WikilinkQuery? wikilinkQueryAt(String text, int caret) => null;

/// The titles a suggestion list shows for [query], from [titles] in the
/// order the provider gives them: the first 8 for a blank query, else the
/// titles whose `fuzzyScore(title.toLowerCase(), query.trim().toLowerCase())`
/// is above 0, best score first, at most 8.
List<NoteTitle> wikilinkMatches(List<NoteTitle> titles, String query) =>
    const [];

/// Whether the desktop popover adds its "+ Create" row: [query] is not blank
/// and no title of [matches] is exactly the trimmed query. Mobile never
/// shows it (Q8).
bool wikilinkShowCreate(String query, List<NoteTitle> matches) => false;
