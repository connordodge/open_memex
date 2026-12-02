// WI #298 (Spec #296 Req 12, 14; ruling D0): the Web link button's pure
// edits. No Flutter import: #293's live-preview editor calls them unchanged.
import '../../editor/editor_rows.dart';

/// The "Add web link" dialog field that takes the focus first.
enum WebLinkField { text, url }

/// What the dialog's Text and URL fields start with, and the field that
/// takes the focus first.
typedef WebLinkPrefill = ({String text, String url, WebLinkField focus});

/// The Text and URL pre-fill for [selection] of [text] (Req 12).
WebLinkPrefill webLinkPrefill(String text, SegmentSelection selection) =>
    (text: '', url: '', focus: WebLinkField.text);

/// The `[text](url)` markdown the dialog's Text [text] and URL [url] give
/// (Req 14).
String webLinkMarkdown(String text, String url) => '';

/// The edit that replaces [selection] of [text] with the web link
/// `webLinkMarkdown(linkText, url)` (inserts it at a collapsed caret), the
/// caret right after its closing `)` (Req 14).
SegmentEdit insertWebLink(
  String text,
  SegmentSelection selection, {
  required String linkText,
  required String url,
}) => const SegmentEdit(start: 0, end: 0, replacement: '');
