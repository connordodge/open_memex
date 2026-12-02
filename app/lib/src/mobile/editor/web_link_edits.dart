// WI #298 (Spec #296 Req 12, 14; ruling D0): the Web link button's pure
// edits. No Flutter import: #293's live-preview editor calls them unchanged.
import '../../editor/editor_rows.dart';
import '../../editor/markdown_inline.dart' show bareUrlRanges;

/// The "Add web link" dialog field that takes the focus first.
enum WebLinkField { text, url }

/// What the dialog's Text and URL fields start with, and the field that
/// takes the focus first.
typedef WebLinkPrefill = ({String text, String url, WebLinkField focus});

/// A line break: `\r\n` counts as one.
final RegExp _lineBreak = RegExp(r'\r\n|\r|\n');

/// The Text and URL pre-fill for [selection] of [text] (Req 12).
///
/// A caret (or a selection of only whitespace) pre-fills nothing and
/// focuses Text. A selection whose trimmed text is exactly one bare URL
/// (`bareUrlRanges`: `http://`, `https://`, `mailto:`) pre-fills URL with
/// it, leaves Text empty and focuses URL. Any other selection pre-fills
/// Text with its trimmed text, each line break replaced by one space, and
/// focuses URL.
WebLinkPrefill webLinkPrefill(String text, SegmentSelection selection) {
  const none = (text: '', url: '', focus: WebLinkField.text);
  if (selection.isCollapsed) return none;
  final trimmed = text.substring(selection.start, selection.end).trim();
  if (trimmed.isEmpty) return none;
  final urls = bareUrlRanges(trimmed);
  if (urls.length == 1 &&
      urls.single.start == 0 &&
      urls.single.end == trimmed.length) {
    return (text: '', url: trimmed, focus: WebLinkField.url);
  }
  return (
    text: trimmed.replaceAll(_lineBreak, ' '),
    url: '',
    focus: WebLinkField.url,
  );
}

/// Whether [unit] is whitespace to the inline grammar (a regex `\s`).
bool _isSpace(int unit) =>
    (unit >= 0x09 && unit <= 0x0d) ||
    unit == 0x20 ||
    unit == 0x85 ||
    unit == 0xa0 ||
    unit == 0x1680 ||
    (unit >= 0x2000 && unit <= 0x200a) ||
    unit == 0x2028 ||
    unit == 0x2029 ||
    unit == 0x202f ||
    unit == 0x205f ||
    unit == 0x3000 ||
    unit == 0xfeff;

/// The URL [url] gives in a link (Req 14.1): trimmed, `https://` in front
/// when it holds no `://` and does not start with `mailto:` or `tel:`, and
/// each space, `(`, `)` and `\` percent-encoded (`%20`, `%28`, `%29`,
/// `%5C`), as is any other whitespace the grammar would stop at.
///
/// So that the result is always one link (AC4), each backtick is written
/// `%60` (a code span would swallow the URL), and a `[` right after a `[` is
/// written `%5B` (a `[[` would open a wikilink or transclusion inside it).
/// Every other character, a lone `[` or any `]` included, is kept as
/// written.
String _linkUrl(String url) {
  final trimmed = url.trim();
  final lower = trimmed.toLowerCase();
  final full =
      trimmed.contains('://') ||
          lower.startsWith('mailto:') ||
          lower.startsWith('tel:')
      ? trimmed
      : 'https://$trimmed';
  final out = StringBuffer();
  var previous = -1;
  for (final rune in full.runes) {
    final written = switch (rune) {
      0x20 => '%20',
      0x28 => '%28',
      0x29 => '%29',
      0x5c => '%5C',
      0x60 => '%60',
      0x5b when previous == 0x5b => '%5B',
      _ when _isSpace(rune) => Uri.encodeComponent(String.fromCharCode(rune)),
      _ => String.fromCharCode(rune),
    };
    out.write(written);
    previous = rune;
  }
  return out.toString();
}

/// The `[text](url)` markdown the dialog's Text [text] and URL [url] give
/// (Req 14).
///
/// The URL as [_linkUrl] writes it. The text is [text] with each line break
/// made one space, trimmed, or the written URL when that is blank; each
/// `\`, `[` and `]` in it is backslash-escaped, and so is each backtick, so
/// that no code span opens in the text. The result always parses as one
/// link.
String webLinkMarkdown(String text, String url) {
  final written = _linkUrl(url);
  final shown = text.replaceAll(_lineBreak, ' ').trim();
  final escaped = (shown.isEmpty ? written : shown).replaceAllMapped(
    RegExp(r'[\\\[\]`]'),
    (m) => '\\${m[0]}',
  );
  return '[$escaped]($written)';
}

/// The edit that replaces [selection] of [text] with the web link
/// `webLinkMarkdown(linkText, url)` (inserts it at a collapsed caret), the
/// caret right after its closing `)` (Req 14).
SegmentEdit insertWebLink(
  String text,
  SegmentSelection selection, {
  required String linkText,
  required String url,
}) {
  final link = webLinkMarkdown(linkText, url);
  return SegmentEdit(
    start: selection.start,
    end: selection.end,
    replacement: link,
    selection: SegmentSelection.collapsed(selection.start + link.length),
  );
}
