// The `[[` wikilink suggestion model (WI #262, ruling Q8), extracted from the
// desktop `widgets/wikilink_autocomplete.dart` so the desktop popover and the
// mobile "LINK TO NOTE" panel list the same titles for the same query. Pure
// Dart: no Flutter imports.

import '../db.dart' show NoteTitle;
import 'fuzzy_score.dart';

/// An unclosed `[[` being typed: the `[[` at [start] of the text and the
/// [query] written from after it up to the caret, as written.
final class WikilinkQuery {
  const WikilinkQuery(this.start, this.query);

  /// Offset of the `[[`.
  final int start;

  /// The text between the `[[` and the caret, as written.
  final String query;
}

/// How far before the caret a `[[` still opens suggestions.
const _triggerWindow = 64;

/// The most titles a suggestion list shows.
const _maxMatches = 8;

/// The unclosed `[[` at [caret] in [text], or null where none is: the last
/// `[[` within 64 characters before the caret, with no `]]` or newline after
/// it, and a query holding no newline, `]` or `[`. A negative [caret] has
/// none.
WikilinkQuery? wikilinkQueryAt(String text, int caret) {
  if (caret < 0) return null;
  final scanFrom = (caret - _triggerWindow).clamp(0, text.length);
  final window = text.substring(scanFrom, caret);
  final lastOpen = window.lastIndexOf('[[');
  if (lastOpen < 0) return null;
  final query = window.substring(lastOpen + 2);
  if (query.contains('\n') || query.contains(']') || query.contains('[')) {
    return null;
  }
  return WikilinkQuery(scanFrom + lastOpen, query);
}

/// The titles a suggestion list shows for [query], from [titles] in the
/// order the provider gives them: the first 8 for a blank query, else the
/// titles whose `fuzzyScore(title.toLowerCase(), query.trim().toLowerCase())`
/// is above 0, best score first, at most 8.
List<NoteTitle> wikilinkMatches(List<NoteTitle> titles, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return titles.take(_maxMatches).toList();
  final scored = <(NoteTitle, int)>[];
  for (final n in titles) {
    final score = fuzzyScore(n.title.toLowerCase(), q);
    if (score > 0) scored.add((n, score));
  }
  scored.sort((a, b) => b.$2.compareTo(a.$2));
  return [for (final s in scored.take(_maxMatches)) s.$1];
}

/// Whether the desktop popover adds its "+ Create" row: [query] is not blank
/// and no title of [matches] is exactly the trimmed query. Mobile never
/// shows it (Q8).
bool wikilinkShowCreate(String query, List<NoteTitle> matches) {
  final title = query.trim();
  return title.isNotEmpty && !matches.any((m) => m.title == title);
}
