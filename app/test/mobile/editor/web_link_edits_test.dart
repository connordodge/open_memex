// WI #298 (Spec #296 Req 12, 14; ruling D0): the Web link button's pure
// edits. `webLinkPrefill` fills the dialog's Text from selected words (or
// its URL from a selected bare URL) and picks the first field to focus;
// `webLinkMarkdown` writes `[text](url)` (an `https://` prefix for a URL
// without a scheme, spaces, parentheses and backslashes percent-encoded,
// the text trimmed and escaped, the URL standing in for blank text) so it
// always parses as one link; `insertWebLink` puts it in place of the
// selection with the caret after the closing `)`.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/editor/editor_rows.dart';
import 'package:open_memex_app/src/editor/markdown_inline.dart';
import 'package:open_memex_app/src/mobile/editor/web_link_edits.dart';

/// [marked] without its markers, and its selection: `|` is a caret, `«`
/// the selection base and `»` its extent.
(String, SegmentSelection) _parse(String marked) {
  final caret = marked.indexOf('|');
  if (caret >= 0) {
    return (marked.replaceFirst('|', ''), SegmentSelection.collapsed(caret));
  }
  final base = marked.indexOf('«');
  final extent = marked.indexOf('»');
  expect(base, greaterThanOrEqualTo(0), reason: 'marked "$marked"');
  expect(extent, greaterThanOrEqualTo(0), reason: 'marked "$marked"');
  // Each offset counts the other marker only when that one comes first.
  return (
    marked.replaceFirst('«', '').replaceFirst('»', ''),
    SegmentSelection(
      baseOffset: extent < base ? base - 1 : base,
      extentOffset: base < extent ? extent - 1 : extent,
    ),
  );
}

/// The pre-fill of [marked]'s selection.
WebLinkPrefill _prefill(String marked) {
  final (text, selection) = _parse(marked);
  return webLinkPrefill(text, selection);
}

/// [escaped] link text with its backslash escapes of `\`, `[` and `]`
/// removed.
String _unescape(String escaped) =>
    escaped.replaceAllMapped(RegExp(r'\\([\\\[\]`])'), (m) => m[1]!);

void main() {
  group('AC1 webLinkPrefill', () {
    test('a caret pre-fills nothing and focuses Text where selected words fill Text', () {
      for (final marked in [
        'Buy flour| today',
        '|Buy flour today',
        'Buy flour today|',
        'See https://exam|ple.com today',
        '',
      ]) {
        final (text, selection) = _parse(marked.isEmpty ? '|' : marked);
        expect(webLinkPrefill(text, selection), (
          text: '',
          url: '',
          focus: WebLinkField.text,
        ), reason: marked);
      }
      // The same words selected fill Text: the caret case is not a stub.
      expect(_prefill('Buy «flour» today').text, 'flour');
    });

    for (final (name, marked, text) in [
      (
        'selected words pre-fill Text and focus URL',
        'Buy «flour» today',
        'flour',
      ),
      (
        'selected words pre-fill Text trimmed of surrounding spaces',
        'Buy«  flour  »today',
        'flour',
      ),
      (
        'a selection made backwards pre-fills Text the same',
        'Buy »flour« today',
        'flour',
      ),
      (
        'a selection over a line break pre-fills Text with one space for it',
        '- Buy «flour\n- Feed» starter',
        'flour - Feed',
      ),
      (
        'a selection over a CRLF line break pre-fills Text with one space for it',
        '- Buy «flour\r\n- Feed» starter',
        'flour - Feed',
      ),
      (
        'a selection ending in a line break pre-fills Text without it',
        '«Buy flour\n»Feed starter',
        'Buy flour',
      ),
      (
        'a selected host without a scheme is words and pre-fills Text',
        'See «example.com/docs» today',
        'example.com/docs',
      ),
      (
        'a selected URL with words around it pre-fills Text',
        '«See https://example.com today»',
        'See https://example.com today',
      ),
      (
        'two selected URLs pre-fill Text',
        '«https://example.com https://example.org»',
        'https://example.com https://example.org',
      ),
      (
        'a selected URL with a trailing full stop pre-fills Text',
        'See «https://example.com.»',
        'https://example.com.',
      ),
    ]) {
      test(name, () {
        expect(_prefill(marked), (
          text: text,
          url: '',
          focus: WebLinkField.url,
        ), reason: marked);
      });
    }

    for (final (name, marked, url) in [
      (
        'a selected https URL pre-fills URL leaves Text empty and focuses URL',
        'See «https://example.com/docs» today',
        'https://example.com/docs',
      ),
      (
        'a selected URL with spaces around it pre-fills URL trimmed',
        'See« https://example.com/docs  »today',
        'https://example.com/docs',
      ),
      (
        'a selected http URL pre-fills URL',
        '«http://example.com»',
        'http://example.com',
      ),
      (
        'a selected mailto URL pre-fills URL',
        'Write to «mailto:someone@example.com»',
        'mailto:someone@example.com',
      ),
      (
        'a selected URL ending in a line break pre-fills URL',
        '«https://example.com/a\n»Next line',
        'https://example.com/a',
      ),
      (
        'a selected URL in capitals pre-fills URL as the bare URL rule reads it',
        '«HTTPS://EXAMPLE.COM/A»',
        'HTTPS://EXAMPLE.COM/A',
      ),
    ]) {
      test(name, () {
        expect(_prefill(marked), (
          text: '',
          url: url,
          focus: WebLinkField.url,
        ), reason: marked);
      });
    }
  });

  group('AC2 webLinkMarkdown URL rule', () {
    for (final (name, url, written) in [
      (
        'a URL without a scheme separator gets https',
        'example.com/a',
        'https://example.com/a',
      ),
      (
        'a URL is trimmed before it gets https',
        '  example.com  ',
        'https://example.com',
      ),
      (
        'a host and port without a scheme separator gets https',
        'localhost:8080/notes',
        'https://localhost:8080/notes',
      ),
      ('an http URL is kept', 'http://example.com/a', 'http://example.com/a'),
      ('an https URL is kept', 'https://example.com', 'https://example.com'),
      (
        'a mailto URL is kept',
        'mailto:someone@example.com',
        'mailto:someone@example.com',
      ),
      ('a tel URL is kept', 'tel:+15550100', 'tel:+15550100'),
      (
        'any URL with a scheme separator is kept',
        'ftp://example.com/file.txt',
        'ftp://example.com/file.txt',
      ),
      (
        'each space in the URL becomes percent 20',
        'https://example.com/a b  c',
        'https://example.com/a%20b%20%20c',
      ),
      (
        'parentheses in the URL become percent 28 and percent 29',
        'https://example.com/docs_(v2)',
        'https://example.com/docs_%28v2%29',
      ),
      (
        'a backslash in the URL becomes percent 5C',
        'https://example.com/a\\b\\',
        'https://example.com/a%5Cb%5C',
      ),
      (
        'a backtick in the URL becomes percent 60',
        'https://example.com/a`b`c',
        'https://example.com/a%60b%60c',
      ),
      (
        'a double open bracket in the URL has its second bracket written percent 5B',
        'https://example.com/[[x]]',
        'https://example.com/[%5Bx]]',
      ),
      (
        'a lone bracket and a closing bracket in the URL are kept',
        'http://[::1]/a[1]',
        'http://[::1]/a[1]',
      ),
      (
        'a third open bracket in a row in the URL has every bracket after the first written percent 5B',
        'https://example.com/[[[x',
        'https://example.com/[%5B%5Bx',
      ),
      (
        'an image embed opener in the URL is written without a double open bracket',
        'https://example.com/![[2024-01-01#^a]]',
        'https://example.com/![%5B2024-01-01#^a]]',
      ),
      (
        'a URL without a scheme with a space and parentheses gets both rules',
        'example.com/docs (v2)',
        'https://example.com/docs%20%28v2%29',
      ),
      (
        'other URL characters are kept as written',
        'https://example.com/café?q=a&b=%20c#top',
        'https://example.com/café?q=a&b=%20c#top',
      ),
    ]) {
      test(name, () {
        expect(webLinkMarkdown('Docs', url), '[Docs]($written)', reason: url);
      });
    }
  });

  group('AC3 webLinkMarkdown text rule', () {
    for (final (name, text, written) in [
      ('the link text is trimmed', '  Open Memex docs  ', 'Open Memex docs'),
      ('brackets in the link text are escaped', 'a [b] c', r'a \[b\] c'),
      (
        'a wikilink in the link text is escaped',
        '[[Garden plan]]',
        r'\[\[Garden plan\]\]',
      ),
      ('backslashes in the link text are escaped', r'C:\temp\', r'C:\\temp\\'),
      (
        'a line break in the link text becomes a space',
        'line one\nline two',
        'line one line two',
      ),
      (
        'a CRLF line break in the link text becomes one space',
        'line one\r\nline two',
        'line one line two',
      ),
      (
        'a backtick in the link text is escaped',
        'run `ls` now',
        r'run \`ls\` now',
      ),
      (
        'parentheses and markup in the link text are kept',
        'Docs (v2) *new*',
        'Docs (v2) *new*',
      ),
    ]) {
      test(name, () {
        expect(
          webLinkMarkdown(text, 'https://example.com'),
          '[$written](https://example.com)',
          reason: text,
        );
      });
    }

    for (final (name, text, url, written) in [
      (
        'empty text uses the final URL as the link text',
        '',
        'example.com',
        '[https://example.com](https://example.com)',
      ),
      (
        'blank text uses the final encoded URL as the link text',
        '  \n ',
        'example.com/docs (v2)',
        '[https://example.com/docs%20%28v2%29]'
            '(https://example.com/docs%20%28v2%29)',
      ),
      (
        'a URL standing in for blank text has its brackets escaped',
        '',
        'https://example.com/a[1]',
        r'[https://example.com/a\[1\]](https://example.com/a[1])',
      ),
    ]) {
      test(name, () {
        expect(webLinkMarkdown(text, url), written);
      });
    }

    test('the board example gives the escaped and encoded link', () {
      expect(
        webLinkMarkdown('Open Memex docs', 'example.com/docs (v2)'),
        '[Open Memex docs](https://example.com/docs%20%28v2%29)',
      );
    });
  });

  group('AC4 every result parses as one link', () {
    test('every webLinkMarkdown result parses as exactly one link with the text and URL given', () {
      for (final (text, url, shownText, writtenUrl) in [
        (
          'Open Memex docs',
          'example.com/docs (v2)',
          'Open Memex docs',
          'https://example.com/docs%20%28v2%29',
        ),
        ('', 'example.com', 'https://example.com', 'https://example.com'),
        (
          '  a [b] c  ',
          'https://example.com/a b',
          'a [b] c',
          'https://example.com/a%20b',
        ),
        (
          '[[Garden plan]]',
          'http://example.com',
          '[[Garden plan]]',
          'http://example.com',
        ),
        (
          r'trailing backslash \',
          r'https://example.com/a\',
          r'trailing backslash \',
          'https://example.com/a%5C',
        ),
        (']', 'https://example.com/)(', ']', 'https://example.com/%29%28'),
        ('one\ntwo', 'tel:+15550100', 'one two', 'tel:+15550100'),
        (
          'Docs (v2) *new* #tag',
          'mailto:someone@example.com',
          'Docs (v2) *new* #tag',
          'mailto:someone@example.com',
        ),
        (
          '',
          'https://example.com/a[1]',
          'https://example.com/a[1]',
          'https://example.com/a[1]',
        ),
        ('!', 'https://example.com/#top', '!', 'https://example.com/#top'),
        (
          'code',
          'https://example.com/a`b`c',
          'code',
          'https://example.com/a%60b%60c',
        ),
        ('a`b', 'https://example.com/y`', 'a`b', 'https://example.com/y%60'),
        (
          '`code` and `more`',
          'example.com/`x`',
          '`code` and `more`',
          'https://example.com/%60x%60',
        ),
        (
          '',
          'https://example.com/y`',
          'https://example.com/y%60',
          'https://example.com/y%60',
        ),
        (
          'Docs',
          'https://example.com/[[x]]',
          'Docs',
          'https://example.com/[%5Bx]]',
        ),
        (
          'Docs',
          'https://example.com/![[2024-01-01#^a]]',
          'Docs',
          'https://example.com/![%5B2024-01-01#^a]]',
        ),
        (
          '',
          'https://example.com/[[x]]',
          'https://example.com/[%5Bx]]',
          'https://example.com/[%5Bx]]',
        ),
      ]) {
        final written = webLinkMarkdown(text, url);
        final links = tokenizeInline(written).whereType<LinkToken>().toList();
        expect(links, hasLength(1), reason: 'one link in "$written"');
        final link = links.single;
        expect(link.image, isFalse, reason: written);
        expect(link.span.start, 0, reason: 'the link starts "$written"');
        expect(
          link.span.end,
          written.length,
          reason: 'the link ends "$written"',
        );
        expect(link.url, writtenUrl, reason: written);
        expect(
          _unescape(link.textRange.of(written)),
          shownText,
          reason: written,
        );
      }
    });
  });

  group('AC4 generated inputs', () {
    test('webLinkMarkdown parses as exactly one link for every pair of short pieces the grammar treats specially', () {
      const pieces = [
        '`',
        '[',
        ']',
        '[[',
        ']]',
        '![[',
        '(',
        ')',
        '\\',
        '!',
        'a',
        ' ',
        '#^',
        '*',
      ];
      final strings = <String>[
        '',
        ...pieces,
        for (final a in pieces)
          for (final b in pieces) '$a$b',
      ];
      var checked = 0;
      for (final text in strings) {
        for (final url in strings) {
          if (url.trim().isEmpty) continue;
          final written = webLinkMarkdown(text, url);
          final links = tokenizeInline(written).whereType<LinkToken>().toList();
          final reason = 'text "$text" url "$url" gives "$written"';
          expect(links, hasLength(1), reason: reason);
          expect(links.single.image, isFalse, reason: reason);
          expect(links.single.span.start, 0, reason: reason);
          expect(links.single.span.end, written.length, reason: reason);
          checked++;
        }
      }
      expect(checked, greaterThan(30000));
    });
  });

  group('AC5 insertWebLink', () {
    for (final (name, marked, after) in [
      (
        'insertWebLink replaces a selection with the link and puts the caret after it',
        'Buy «flour» today',
        'Buy [flour](https://example.com/flour)| today',
      ),
      (
        'insertWebLink replaces a backwards selection the same',
        'Buy »flour« today',
        'Buy [flour](https://example.com/flour)| today',
      ),
      (
        'insertWebLink replaces a selection over lines with the link',
        '- Buy «flour\n- Feed» starter',
        '- Buy [flour](https://example.com/flour)| starter',
      ),
      (
        'insertWebLink inserts at a collapsed caret and puts the caret after it',
        'Buy | today',
        'Buy [flour](https://example.com/flour)| today',
      ),
      (
        'insertWebLink inserts at the start of the text',
        '|Buy today',
        '[flour](https://example.com/flour)|Buy today',
      ),
      (
        'insertWebLink inserts at the end of the text',
        'Buy |',
        'Buy [flour](https://example.com/flour)|',
      ),
    ]) {
      test(name, () {
        final (text, selection) = _parse(marked);
        final edit = insertWebLink(
          text,
          selection,
          linkText: 'flour',
          url: 'example.com/flour',
        );
        final (want, caret) = _parse(after);
        expect(edit.replacement, '[flour](https://example.com/flour)');
        expect(edit.start, selection.start, reason: 'replaced from');
        expect(edit.end, selection.end, reason: 'replaced to');
        expect(edit.apply(text), want);
        expect(edit.selection, caret, reason: 'the caret after the link');
      });
    }

    test('insertWebLink writes the link webLinkMarkdown gives', () {
      final edit = insertWebLink(
        'Read this',
        const SegmentSelection(baseOffset: 5, extentOffset: 9),
        linkText: ' the [docs] ',
        url: ' example.com/docs (v2) ',
      );
      expect(
        edit.replacement,
        webLinkMarkdown(' the [docs] ', ' example.com/docs (v2) '),
      );
      expect(
        edit.apply('Read this'),
        r'Read [the \[docs\]](https://example.com/docs%20%28v2%29)',
      );
      expect(
        edit.selection,
        SegmentSelection.collapsed(edit.apply('Read this').length),
      );
    });
  });

  group('AC1 a selection of only whitespace', () {
    test(
      'a selection of only whitespace pre-fills nothing and focuses Text',
      () {
        for (final marked in [
          'Buy«   »today',
          'Buy«\n»today',
          'Buy«\r\n»today',
          'Buy«\t  »today',
          'Buy »   « today',
        ]) {
          expect(_prefill(marked), (
            text: '',
            url: '',
            focus: WebLinkField.text,
          ), reason: marked);
        }
      },
    );
  });

  group('AC2 whitespace other than a space in the URL', () {
    for (final (name, url, written) in [
      (
        'a tab in the URL is percent-encoded',
        'https://example.com/a\tb',
        'https://example.com/a%09b',
      ),
      (
        'a line break in the URL is percent-encoded',
        'https://example.com/a\nb',
        'https://example.com/a%0Ab',
      ),
      (
        'a no-break space in the URL is percent-encoded',
        'https://example.com/a b',
        'https://example.com/a%C2%A0b',
      ),
      (
        'a line separator in the URL is percent-encoded',
        'https://example.com/a b',
        'https://example.com/a%E2%80%A8b',
      ),
      (
        'an ideographic space in the URL is percent-encoded',
        'https://example.com/a　b',
        'https://example.com/a%E3%80%80b',
      ),
    ]) {
      test(name, () {
        final markdown = webLinkMarkdown('Docs', url);
        expect(markdown, '[Docs]($written)', reason: url);
        // The grammar reads it as one link ending at the closing bracket.
        final links = tokenizeInline(markdown).whereType<LinkToken>().toList();
        expect(links, hasLength(1), reason: markdown);
        expect(links.single.url, written, reason: markdown);
        expect(links.single.span.end, markdown.length, reason: markdown);
      });
    }
  });

  group('AC2 the general punctuation space range in the URL', () {
    // U+2000 to U+200A are whitespace to the grammar: both ends of the range
    // are encoded, and the code units just outside it are kept as written.
    for (final (name, url, written) in [
      (
        'an en quad U+2000 at the start of the range is percent-encoded',
        'https://example.com/a b',
        'https://example.com/a%E2%80%80b',
      ),
      (
        'a hair space U+200A at the end of the range is percent-encoded',
        'https://example.com/a b',
        'https://example.com/a%E2%80%8Ab',
      ),
      (
        'a thin space U+2009 inside the range is percent-encoded',
        'https://example.com/a b',
        'https://example.com/a%E2%80%89b',
      ),
    ]) {
      test(name, () {
        final markdown = webLinkMarkdown('Docs', url);
        expect(markdown, '[Docs]($written)', reason: url);
        final links = tokenizeInline(markdown).whereType<LinkToken>().toList();
        expect(links, hasLength(1), reason: markdown);
        expect(links.single.url, written, reason: markdown);
        expect(links.single.span.end, markdown.length, reason: markdown);
      });
    }

    for (final (name, url) in [
      (
        'a code unit just below the range U+1FFF is kept as written',
        'https://example.com/a῿b',
      ),
      (
        'a code unit just above the range U+200B is kept as written',
        'https://example.com/a​b',
      ),
    ]) {
      test(name, () {
        expect(webLinkMarkdown('Docs', url), '[Docs]($url)', reason: url);
      });
    }
  });

  test('the web link edits import no Flutter library', () {
    final source = File('lib/src/mobile/editor/web_link_edits.dart')
        .readAsStringSync();
    expect(source, isNot(contains('package:flutter')));
    expect(source, isNot(contains('package:material_ui')));
  });
}
