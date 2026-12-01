// The keyboard accessory bar's "TAG" panel (WI #262, pack 262): the vault's
// tags narrowed by the `#query` `tagQueryAt` finds at the caret, never inside
// fenced code. Choosing one leaves `#<name>` with the caret after it.

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../db/tags_reads.dart' show TagRow;
import '../../editor/fuzzy_score.dart';
import '../../editor/tag_grammar.dart';
import 'link_suggestions.dart';

/// The panel's key.
const mobileTagSuggestionsKey = Key('mobile-tag-suggestions');

/// The most tags the panel lists.
const _maxTags = 8;

/// What the tag panel shows for the field's [value] over [tags]: the
/// `tagQueryAt` query at a collapsed caret and the tags matching it, or null
/// (no panel) when there is no query or no tag matches.
({TagQuery query, List<TagRow> matches})? tagSuggestionsFor(
  TextEditingValue value,
  List<TagRow> tags,
) {
  final selection = value.selection;
  if (!selection.isValid || !selection.isCollapsed) return null;
  final query = tagQueryAt(value.text, selection.baseOffset);
  if (query == null) return null;
  final matches = tagMatches(tags, query.query);
  return matches.isEmpty ? null : (query: query, matches: matches);
}

/// The tags listed for [query], as the desktop `#` popover lists them:
/// system tags left out; for an empty query the most used first (then by
/// name), else those `fuzzyScore` matches, best first (equal scores in the
/// provider's order); at most 8.
List<TagRow> tagMatches(List<TagRow> tags, String query) {
  final visible = tags.where((t) => !isSystemTag(t.tag)).toList();
  if (query.isEmpty) {
    visible.sort((a, b) {
      final byCount = b.noteCount.compareTo(a.noteCount);
      return byCount != 0 ? byCount : a.tag.compareTo(b.tag);
    });
    return visible.take(_maxTags).toList();
  }
  final needle = query.toLowerCase();
  final scored = [
    for (final (i, tag) in visible.indexed)
      (tag: tag, index: i, score: fuzzyScore(tag.tag, needle)),
  ].where((s) => s.score > 0).toList();
  scored.sort((a, b) {
    final byScore = b.score.compareTo(a.score);
    return byScore != 0 ? byScore : a.index.compareTo(b.index);
  });
  return [for (final s in scored.take(_maxTags)) s.tag];
}

/// [value] with the `#query` up to the caret replaced by `#<tag>`, the caret
/// after it.
TextEditingValue chooseTag(TextEditingValue value, TagQuery query, TagRow tag) {
  final written = '#${tag.tag}';
  return TextEditingValue(
    text: value.text.replaceRange(
      query.start,
      value.selection.baseOffset,
      written,
    ),
    selection: TextSelection.collapsed(offset: query.start + written.length),
  );
}

/// The "TAG" panel listing [matches] for the `#` [query], top first, each
/// name shown without its `#`. Choosing a row calls [onChoose].
class TagSuggestions extends StatelessWidget {
  const TagSuggestions({
    super.key,
    required this.matches,
    required this.query,
    required this.onChoose,
  });

  /// The tags to list, from [tagSuggestionsFor].
  final List<TagRow> matches;
  final String query;
  final ValueChanged<TagRow> onChoose;

  @override
  Widget build(BuildContext context) => SuggestionPanel(
    panelKey: mobileTagSuggestionsKey,
    header: 'TAG',
    rows: [
      for (final (i, tag) in matches.indexed)
        SuggestionRow(
          icon: LucideIcons.hash,
          label: matchedText(tag.tag, query),
          first: i == 0,
          onTap: () => onChoose(tag),
        ),
    ],
  );
}
