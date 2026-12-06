// The keyboard accessory bar's "LINK TO NOTE" panel (WI #262, pack 262,
// ruling Q8): the titles the desktop's own `[[` model lists, titles only (no
// kind label, body match or "+ Create" row), their matched letters bold.
// Also the panel shell and row the "TAG" panel shares.

import 'package:material_ui/material_ui.dart';

import '../../db.dart' show NoteTitle;
import '../../editor/fuzzy_score.dart';
import '../../editor/wikilink_suggestions.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../lists/list_parts.dart' show mobileNoteIcon;

/// The panel's key, and the key of its row [index].
const mobileLinkSuggestionsKey = Key('mobile-link-suggestions');
Key mobileLinkSuggestionKey(int index) => Key('mobile-link-suggestion-$index');

/// What the link panel shows for the field's [value] over [titles]: the
/// unclosed `[[` at a collapsed caret and the titles the desktop model
/// lists for it, or null (no panel) when there is no such `[[` or no title
/// matches.
({WikilinkQuery query, List<NoteTitle> matches})? linkSuggestionsFor(
  TextEditingValue value,
  List<NoteTitle> titles,
) {
  final selection = value.selection;
  if (!selection.isValid || !selection.isCollapsed) return null;
  final query = wikilinkQueryAt(value.text, selection.baseOffset);
  if (query == null) return null;
  final matches = wikilinkMatches(titles, query.query);
  return matches.isEmpty ? null : (query: query, matches: matches);
}

/// [value] with the `[[` [query] up to the caret replaced by
/// `[[<title>]]`, the caret after the `]]`.
TextEditingValue chooseLink(
  TextEditingValue value,
  WikilinkQuery query,
  NoteTitle note,
) {
  final link = '[[${note.title}]]';
  final end = query.start + link.length;
  return TextEditingValue(
    text: value.text.replaceRange(
      query.start,
      value.selection.baseOffset,
      link,
    ),
    selection: TextSelection.collapsed(offset: end),
  );
}

/// The "LINK TO NOTE" panel listing [matches] for the `[[` [query], top
/// first. Choosing a row calls [onChoose].
class LinkSuggestions extends StatelessWidget {
  const LinkSuggestions({
    super.key,
    required this.matches,
    required this.query,
    required this.onChoose,
  });

  /// The titles to list, from [linkSuggestionsFor].
  final List<NoteTitle> matches;
  final String query;
  final ValueChanged<NoteTitle> onChoose;

  @override
  Widget build(BuildContext context) => SuggestionPanel(
    panelKey: mobileLinkSuggestionsKey,
    header: 'LINK TO NOTE',
    rows: [
      for (final (i, note) in matches.indexed)
        SuggestionRow(
          key: mobileLinkSuggestionKey(i),
          icon: mobileNoteIcon(note.role),
          label: matchedText(note.title, query),
          first: i == 0,
          onTap: () => onChoose(note),
        ),
    ],
  );
}

/// [text] in Inter Tight 16/1.2 `fg0`, the characters `fuzzyMatchPositions`
/// matches [query] at (both lowercased, the query trimmed) in 600, the rest
/// in 400.
TextSpan matchedText(String text, String query) {
  final bold = fuzzyMatchPositions(
    text.toLowerCase(),
    query.trim().toLowerCase(),
  ).toSet();
  final regular = OmType.sans(size: 16, height: 1.2);
  final strong = OmType.sans(size: 16, height: 1.2, weight: FontWeight.w600);
  final runs = <TextSpan>[];
  var from = 0;
  for (var i = 1; i <= text.length; i++) {
    if (i == text.length || bold.contains(i) != bold.contains(from)) {
      runs.add(
        TextSpan(
          text: text.substring(from, i),
          style: bold.contains(from) ? strong : regular,
        ),
      );
      from = i;
    }
  }
  return TextSpan(style: regular, children: runs);
}

/// A floating suggestion panel (pack 262): `surface4`, r12, a `line3`
/// ring and the dialog shadow, a mono [header] over its [rows], scrolling
/// when taller than the room it is given.
class SuggestionPanel extends StatelessWidget {
  const SuggestionPanel({
    super.key,
    required this.panelKey,
    required this.header,
    required this.rows,
  });

  final Key panelKey;
  final String header;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => Container(
    key: panelKey,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: OmColors.surface4,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: OmColors.line3),
      boxShadow: const [
        BoxShadow(
          color: OmColors.dialogShadow,
          offset: Offset(0, 12),
          blurRadius: 32,
        ),
      ],
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
          child: Text(
            header,
            maxLines: 1,
            style: OmType.mono(
              size: 11,
              weight: FontWeight.w500,
              height: 1.45,
              letterSpacing: 1,
              color: OmColors.fg2,
            ),
          ),
        ),
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: rows,
            ),
          ),
        ),
      ],
    ),
  );
}

/// One 44 high panel row (pack 262): a `line1` hairline above, then an
/// [icon] (16 `fg2`) and [label], padded h14 with a 10 gap. The [first] row
/// and the one being touched are filled `surface5`.
class SuggestionRow extends StatefulWidget {
  const SuggestionRow({
    super.key,
    required this.icon,
    required this.label,
    required this.first,
    required this.onTap,
  });

  final IconData icon;
  final TextSpan label;
  final bool first;
  final VoidCallback onTap;

  @override
  State<SuggestionRow> createState() => _SuggestionRowState();
}

class _SuggestionRowState extends State<SuggestionRow> {
  var _pressed = false;

  void _press(bool pressed) {
    if (_pressed != pressed) setState(() => _pressed = pressed);
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _press(true),
      onTapUp: (_) => _press(false),
      onTapCancel: () => _press(false),
      onTap: widget.onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ColoredBox(color: OmColors.line1, child: const SizedBox(height: 1)),
          Container(
            constraints: const BoxConstraints(minHeight: 43),
            color: widget.first || _pressed
                ? OmColors.surface5
                : Colors.transparent,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.centerLeft,
            child: Row(
              children: [
                Icon(widget.icon, size: 16, color: OmColors.fg2),
                const SizedBox(width: 10),
                Expanded(
                  child: Text.rich(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
