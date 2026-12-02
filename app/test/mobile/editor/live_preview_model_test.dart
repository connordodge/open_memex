// WI #302 (Spec #299 Reqs 4, 5, 7-9, 13; rulings D8, D13; ledger L3, L15):
// the mobile editor's pure live-preview model. Lines, tokens, hidden and
// shown ranges, reveal for a selection and focus, followability and the
// hit lookup. The per-line cache is in live_preview_model_cache_test.dart.
//
// Invented note text only.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/editor/editor_rows.dart';
import 'package:open_memex_app/src/editor/markdown_inline.dart';
import 'package:open_memex_app/src/mobile/editor/live_preview_model.dart';

/// A valid Attachment hash (64 lowercase hex characters starting `ab`).
final String _hash = 'ab${'c' * 62}';

/// The Attachment path of [name].
String _obj(String name) => 'objects/ab/$_hash/$name';

LivePreviewModel _model(String text) => LivePreviewModel()..update(text);

SegmentSelection _caret(int offset) => SegmentSelection.collapsed(offset);

SegmentSelection _range(int base, int extent) =>
    SegmentSelection(baseOffset: base, extentOffset: extent);

/// [text] without the code units in [hidden].
String _visible(String text, List<InlineRange> hidden) {
  final gone = List<bool>.filled(text.length, false);
  for (final h in hidden) {
    for (var i = h.start; i < h.end; i++) {
      gone[i] = true;
    }
  }
  final out = StringBuffer();
  for (var i = 0; i < text.length; i++) {
    if (!gone[i]) out.writeCharCode(text.codeUnitAt(i));
  }
  return out.toString();
}

/// What [text] shows for [selection] and [focused].
String _shows(
  LivePreviewModel model,
  String text, {
  SegmentSelection? selection,
  bool focused = true,
}) =>
    _visible(text, model.hiddenRanges(selection: selection, focused: focused));

/// The one token of [kind] in [model].
PreviewToken _one(LivePreviewModel model, PreviewTokenKind kind) {
  final found = [
    for (final t in model.tokens)
      if (t.kind == kind) t,
  ];
  expect(found, hasLength(1), reason: 'one $kind token');
  return found.single;
}

Set<PreviewTokenKind> _kinds(List<PreviewToken> tokens) => {
  for (final t in tokens) t.kind,
};

/// Every hidden range is non-empty, inside [length], sorted and disjoint.
void _expectWellFormed(List<InlineRange> hidden, int length, String reason) {
  for (var i = 0; i < hidden.length; i++) {
    final h = hidden[i];
    expect(h.start, lessThan(h.end), reason: '$reason: $h is empty');
    expect(h.start, greaterThanOrEqualTo(0), reason: '$reason: $h');
    expect(h.end, lessThanOrEqualTo(length), reason: '$reason: $h');
    if (i > 0) {
      expect(
        hidden[i - 1].end,
        lessThanOrEqualTo(h.start),
        reason: '$reason: ${hidden[i - 1]} then $h',
      );
    }
  }
}

/// Every construct of Req 4, Req 5 and Req 16 except list items and quotes
/// (whose markers are #303's).
final String _sample = [
  '## Heading with **bold**',
  'Plain words, **bold**, __strong__, _it_, *it*, ***both***, ~~gone~~ '
      'and `code`.',
  'A [link](https://example.com/a), [report.pdf](${_obj('report.pdf')}), '
      '[[Garden Plan]], [[Garden Plan|the plan]] and [[Ada Park~person|Ada]].',
  'See ![[2026-11-30#^abc12]] inline, #work and https://example.org/x today.',
  '---',
  '![photo.png](${_obj('photo.png')})',
  '![[2026-11-29#^q1w2e3]]',
  '```',
  '**not bold** [[Not Link]]',
  '```',
  '| Name | Qty |',
  '| --- | --- |',
  '| Pear | 3 |',
  '**[[Nested]]** end',
].join('\n');

/// [_sample] as it shows with nothing revealed.
const String _sampleShown =
    'Heading with bold\n'
    'Plain words, bold, strong, it, it, both, gone and code.\n'
    'A link, report.pdf, Garden Plan, the plan and Ada.\n'
    'See 2026-11-30 inline, #work and https://example.org/x today.\n'
    '\n'
    '\n'
    '2026-11-29\n'
    '\n'
    '**not bold** [[Not Link]]\n'
    '\n'
    '| Name | Qty |\n'
    '| --- | --- |\n'
    '| Pear | 3 |\n'
    'Nested end';

/// [_sample] with list, task and quote lines, each holding a token.
final String _sampleWithItems = [
  '- item with **bold**',
  '  - nested [[Garden Plan]]',
  '1. first `code`',
  '- [ ] task for [[Task Note]]',
  '- [x] done _it_',
  '> quote with ~~gone~~',
  _sample,
].join('\n');

void main() {
  group('purity (D13)', () {
    test(
      'the live preview model imports no package flutter and no dart ui',
      () {
        // `flutter test` runs with the package root (`app/`) as cwd.
        const path = 'lib/src/mobile/editor/live_preview_model.dart';
        final source = File(path).readAsStringSync();
        expect(source, contains('class LivePreviewModel'), reason: path);
        final imports = [
          for (final line in const LineSplitter().convert(source))
            if (RegExp(r'^\s*(import|export|part)\s').hasMatch(line)) line,
        ];
        for (final line in imports) {
          expect(line, isNot(contains('package:flutter')), reason: line);
          expect(line, isNot(contains('dart:ui')), reason: line);
          expect(line, isNot(contains('widgets/editor/')), reason: line);
        }
        expect(source, isNot(contains('wikilink_autocomplete.dart')));
        expect(source, isNot(contains('tag_autocomplete.dart')));
      },
    );
  });

  group('inline tokens (Req 4, AC 2)', () {
    // (name, text, kind, span, shown, shown offset in span, target,
    // followable)
    final cases =
        <
          (String, String, PreviewTokenKind, String, String, int, String?, bool)
        >[
          (
            'bold with double stars gives its kind range hidden and shown ranges',
            'a **bold** b',
            PreviewTokenKind.bold,
            '**bold**',
            'bold',
            2,
            null,
            false,
          ),
          (
            'bold with double underscores gives its kind range hidden and shown ranges',
            'a __bold__ b',
            PreviewTokenKind.bold,
            '__bold__',
            'bold',
            2,
            null,
            false,
          ),
          (
            'italic with underscores gives its kind range hidden and shown ranges',
            'a _it_ b',
            PreviewTokenKind.italic,
            '_it_',
            'it',
            1,
            null,
            false,
          ),
          (
            'italic with single stars gives its kind range hidden and shown ranges',
            'a *it* b',
            PreviewTokenKind.italic,
            '*it*',
            'it',
            1,
            null,
            false,
          ),
          (
            'bold italic with triple stars gives its kind range hidden and shown ranges',
            'a ***both*** b',
            PreviewTokenKind.boldItalic,
            '***both***',
            'both',
            3,
            null,
            false,
          ),
          (
            'strike gives its kind range hidden and shown ranges',
            'a ~~gone~~ b',
            PreviewTokenKind.strike,
            '~~gone~~',
            'gone',
            2,
            null,
            false,
          ),
          (
            'a code span gives its kind range hidden and shown ranges',
            'run `x + y` now',
            PreviewTokenKind.code,
            '`x + y`',
            'x + y',
            1,
            null,
            false,
          ),
          (
            'a markdown link gives its kind range hidden and shown ranges',
            'see [docs](https://example.com/docs) now',
            PreviewTokenKind.link,
            '[docs](https://example.com/docs)',
            'docs',
            1,
            'https://example.com/docs',
            true,
          ),
          (
            'an inline attachment reference gives its kind range hidden and shown ranges',
            'see [report.pdf](${_obj('report.pdf')}) now',
            PreviewTokenKind.attachment,
            '[report.pdf](${_obj('report.pdf')})',
            'report.pdf',
            1,
            _obj('report.pdf'),
            false,
          ),
          (
            'an inline image reference beside text is an attachment token',
            'see ![photo.png](${_obj('photo.png')}) now',
            PreviewTokenKind.attachment,
            '![photo.png](${_obj('photo.png')})',
            'photo.png',
            2,
            _obj('photo.png'),
            false,
          ),
          (
            'a wikilink with a title shows the title and hides the brackets',
            'see [[Garden Plan]] now',
            PreviewTokenKind.wikilink,
            '[[Garden Plan]]',
            'Garden Plan',
            2,
            'Garden Plan',
            true,
          ),
          (
            'a wikilink with an alias shows the alias and hides the rest',
            'see [[Garden Plan|the plan]] now',
            PreviewTokenKind.wikilink,
            '[[Garden Plan|the plan]]',
            'the plan',
            14,
            'Garden Plan',
            true,
          ),
          (
            'a wikilink with a kind and an alias shows the alias and hides the rest',
            'see [[Ada Park~person|Ada]] now',
            PreviewTokenKind.wikilink,
            '[[Ada Park~person|Ada]]',
            'Ada',
            18,
            'Ada Park',
            true,
          ),
          (
            'a wikilink with a kind and no alias shows the title and hides the kind',
            'see [[Ada Park~person]] now',
            PreviewTokenKind.wikilink,
            '[[Ada Park~person]]',
            'Ada Park',
            2,
            'Ada Park',
            true,
          ),
          (
            'an inline transclusion shows its date and hides its opener id and closer',
            'see ![[2026-11-30#^abc12]] here',
            PreviewTokenKind.transclusion,
            '![[2026-11-30#^abc12]]',
            '2026-11-30',
            3,
            '2026-11-30',
            true,
          ),
          (
            'a tag hides nothing and targets its name',
            'plan #work today',
            PreviewTokenKind.tag,
            '#work',
            '#work',
            0,
            'work',
            true,
          ),
          (
            'a bare URL hides nothing and targets itself',
            'visit https://example.org/path today',
            PreviewTokenKind.bareUrl,
            'https://example.org/path',
            'https://example.org/path',
            0,
            'https://example.org/path',
            true,
          ),
        ];
    for (final (name, text, kind, span, shown, shownAt, target, followable)
        in cases) {
      test(name, () {
        final model = _model(text);
        expect(model.text, text);
        expect(model.tokens, hasLength(1), reason: 'only the one token');
        final t = _one(model, kind);
        final at = text.indexOf(span);
        expect(t.span, InlineRange(at, at + span.length), reason: 'span');
        expect(
          t.shown,
          InlineRange(at + shownAt, at + shownAt + shown.length),
          reason: 'shown',
        );
        _expectWellFormed(t.hidden, text.length, 'token hidden');
        for (final h in t.hidden) {
          expect(t.span.encloses(h), isTrue, reason: '$h inside the span');
        }
        // Every code unit of the span is hidden or shown, never both.
        expect(
          _visible(text, t.hidden),
          text.replaceRange(at, at + span.length, shown),
        );
        expect(t.target, target, reason: 'target');
        expect(t.followable, followable, reason: 'followable');
      });
    }

    test('tokens in list item task quote and heading text hide like paragraph tokens', () {
      const text =
          '- a **b**\n'
          '  - [ ] c [[Dee]]\n'
          '> e _f_\n'
          '# g `h`\n'
          '12. i ~~j~~';
      final model = _model(text);
      final hidden = {
        for (final t in model.tokens)
          t.kind: [for (final h in t.hidden) h.of(text)].join(),
      };
      expect(hidden, {
        PreviewTokenKind.bold: '****',
        PreviewTokenKind.wikilink: '[[]]',
        PreviewTokenKind.italic: '__',
        PreviewTokenKind.code: '``',
        PreviewTokenKind.strike: '~~~~',
      });
      expect(model.tokens.map((t) => t.span.start), [
        text.indexOf('**b**'),
        text.indexOf('[[Dee]]'),
        text.indexOf('_f_'),
        text.indexOf('`h`'),
        text.indexOf('~~j~~'),
      ]);
    });
  });

  group('line constructs (Reqs 4, 5, 14, 16; AC 3)', () {
    test(
      'a heading hides its hashes and the space after them for levels 1 to 6',
      () {
        for (var level = 1; level <= 6; level++) {
          final text = 'intro\n${'#' * level} Title $level\nafter';
          final model = _model(text);
          expect(model.lines, hasLength(3), reason: 'level $level');
          expect(model.lines[1].kind, PreviewLineKind.heading);
          expect(model.lines[1].md.level, level);
          expect(
            _shows(model, text, focused: false),
            'intro\nTitle $level\nafter',
            reason: 'level $level',
          );
        }
      },
    );

    test('fence open and close lines hide and the code between shows raw', () {
      const text = 'p\n```dart\n**x** [[Why]]\n```\nq';
      final model = _model(text);
      expect(
        [for (final l in model.lines) l.kind],
        [
          PreviewLineKind.plain,
          PreviewLineKind.fenceOpen,
          PreviewLineKind.fenceInside,
          PreviewLineKind.fenceClose,
          PreviewLineKind.plain,
        ],
      );
      expect(model.lines[2].tokens, isEmpty, reason: 'no tokens in code');
      expect(model.tokens, isEmpty);
      expect(_shows(model, text, focused: false), 'p\n\n**x** [[Why]]\n\nq');
    });

    test('a rule line hides its characters', () {
      for (final rule in ['---', '***', '___', '-----']) {
        final text = 'above\n$rule\nbelow';
        final model = _model(text);
        expect(model.lines[1].kind, PreviewLineKind.rule, reason: rule);
        expect(
          _shows(model, text, focused: false),
          'above\n\nbelow',
          reason: rule,
        );
      }
    });

    test('an image line hides its markdown for png jpg jpeg gif and webp', () {
      for (final ext in ['png', 'jpg', 'jpeg', 'gif', 'webp']) {
        final name = 'photo.$ext';
        final text = 'above\n![$name](${_obj(name)})\nbelow';
        final model = _model(text);
        final line = model.lines[1];
        expect(line.kind, PreviewLineKind.imageLine, reason: ext);
        expect(line.image?.target.name, name, reason: ext);
        expect(line.image?.target.path, _obj(name), reason: ext);
        expect(
          _shows(model, text, focused: false),
          'above\n\nbelow',
          reason: ext,
        );
      }
    });

    test(
      'a non image attachment line is a link style token and not an image line',
      () {
        for (final (name, image) in [
          ('report.pdf', false),
          ('scan.heic', true),
        ]) {
          final ref = '${image ? '!' : ''}[$name](${_obj(name)})';
          final text = 'above\n$ref\nbelow';
          final model = _model(text);
          expect(model.lines[1].kind, PreviewLineKind.plain, reason: name);
          expect(model.lines[1].image, isNull, reason: name);
          final t = _one(model, PreviewTokenKind.attachment);
          expect(t.shown.of(text), name);
          expect(t.followable, isFalse);
          expect(
            _shows(model, text, focused: false),
            'above\n$name\nbelow',
            reason: name,
          );
        }
      },
    );

    test('a transclusion line hides its opener id and closer', () {
      for (final (line, date) in [
        ('![[2026-11-30#^abc12]]', '2026-11-30'),
        ('![[2026-11-29#^a1..^b2]]', '2026-11-29'),
      ]) {
        final text = 'above\n$line\nbelow';
        final model = _model(text);
        expect(
          model.lines[1].kind,
          PreviewLineKind.transclusionLine,
          reason: line,
        );
        expect(
          _shows(model, text, focused: false),
          'above\n$date\nbelow',
          reason: line,
        );
        final t = _one(model, PreviewTokenKind.transclusion);
        expect(t.target, date);
        expect(t.followable, isTrue);
      }
    });

    test('table lines hide nothing and expose header cells splitting pipes and the delimiter line', () {
      const text =
          'intro\n'
          '| Name | **Qty** |\n'
          '| --- | ---: |\n'
          '| [[Pear]] | _3_ |\n'
          'outro';
      final model = _model(text);
      expect(
        [for (final l in model.lines) l.kind],
        [
          PreviewLineKind.plain,
          PreviewLineKind.tableHeader,
          PreviewLineKind.tableDelimiter,
          PreviewLineKind.tableBody,
          PreviewLineKind.plain,
        ],
      );
      final header = model.lines[1];
      expect([for (final c in header.cells) c.of(text)], ['Name', '**Qty**']);
      for (final i in [1, 2, 3]) {
        final line = model.lines[i];
        final pipes = [
          for (var o = line.start; o < line.contentEnd; o++)
            if (text[o] == '|') o,
        ];
        expect(line.pipes, pipes, reason: 'line $i pipes');
      }
      final delimiter = model.lines[2];
      expect(
        text.substring(delimiter.start, delimiter.contentEnd),
        '| --- | ---: |',
      );
      // Nothing in a table hides, whatever the caret or focus.
      final tableStart = header.start;
      final tableEnd = model.lines[3].contentEnd;
      for (final focused in [true, false]) {
        for (final selection in <SegmentSelection?>[
          null,
          _caret(0),
          _caret(tableStart + 4),
          _caret(text.length),
        ]) {
          for (final h in model.hiddenRanges(
            selection: selection,
            focused: focused,
          )) {
            expect(
              h.end <= tableStart || h.start >= tableEnd,
              isTrue,
              reason: '$h hides table text ($selection, focused $focused)',
            );
          }
        }
      }
      // The control: the plain lines around the table still classify.
      expect(model.lines.first.contentEnd, 5);
    });
  });

  group('token reveal (Req 7, AC 4 and 5)', () {
    // Each text has its one token starting at offset 3.
    final cases = <(String, PreviewTokenKind, String)>[
      ('ab **cd** ef', PreviewTokenKind.bold, '**cd**'),
      ('ab ~~cd~~ ef', PreviewTokenKind.strike, '~~cd~~'),
      ('ab `c` ef', PreviewTokenKind.code, '`c`'),
      ('ab [[Note]] ef', PreviewTokenKind.wikilink, '[[Note]]'),
      ('ab [x](https://e.com) ef', PreviewTokenKind.link, '[x](https://e.com)'),
      (
        'ab ![[2026-11-30#^abc12]] ef',
        PreviewTokenKind.transclusion,
        '![[2026-11-30#^abc12]]',
      ),
      ('ab #work ef', PreviewTokenKind.tag, '#work'),
      ('ab https://e.com ef', PreviewTokenKind.bareUrl, 'https://e.com'),
    ];

    test('a token reveals with a focused caret inside it and at its start and end offsets', () {
      for (final (text, kind, span) in cases) {
        final model = _model(text);
        const start = 3;
        final end = start + span.length;
        for (final c in [start, start + 1, end - 1, end]) {
          expect(
            _kinds(model.revealedTokens(selection: _caret(c), focused: true)),
            {kind},
            reason: '$text caret $c',
          );
          expect(
            _shows(model, text, selection: _caret(c)),
            text,
            reason: '$text caret $c shows its markup',
          );
        }
      }
    });

    test('a token stays hidden with the caret one code unit before its start or after its end', () {
      for (final (text, kind, span) in cases) {
        final model = _model(text);
        const start = 3;
        final end = start + span.length;
        expect(model.tokens, hasLength(1), reason: text);
        expect(model.tokens.single.kind, kind, reason: text);
        for (final c in [start - 1, end + 1]) {
          expect(
            model.revealedTokens(selection: _caret(c), focused: true),
            isEmpty,
            reason: '$text caret $c',
          );
          expect(
            _shows(model, text, selection: _caret(c)),
            _shows(model, text, focused: false),
            reason: '$text caret $c',
          );
        }
      }
    });

    const text = 'ab **cd** ef'; // bold at [3, 9)

    test('a range selection that overlaps a token reveals it', () {
      final model = _model(text);
      for (final (base, extent) in [
        (1, 5),
        (5, 11),
        (4, 6),
        (0, 12),
        (11, 5),
      ]) {
        expect(
          _kinds(
            model.revealedTokens(
              selection: _range(base, extent),
              focused: true,
            ),
          ),
          {PreviewTokenKind.bold},
          reason: '($base, $extent)',
        );
        expect(
          _shows(model, text, selection: _range(base, extent)),
          text,
          reason: '($base, $extent)',
        );
      }
    });

    test('a range selection that only touches a token edge reveals it', () {
      final model = _model(text);
      for (final (base, extent) in [(0, 3), (3, 0), (9, 12), (12, 9)]) {
        expect(
          _kinds(
            model.revealedTokens(
              selection: _range(base, extent),
              focused: true,
            ),
          ),
          {PreviewTokenKind.bold},
          reason: '($base, $extent)',
        );
      }
    });

    test(
      'a range selection one code unit away from a token leaves it hidden',
      () {
        final model = _model(text);
        expect(model.tokens, hasLength(1));
        for (final (base, extent) in [(0, 2), (2, 0), (10, 12), (12, 10)]) {
          expect(
            model.revealedTokens(
              selection: _range(base, extent),
              focused: true,
            ),
            isEmpty,
            reason: '($base, $extent)',
          );
          expect(
            _shows(model, text, selection: _range(base, extent)),
            'ab cd ef',
            reason: '($base, $extent)',
          );
        }
      },
    );

    test('nested tokens both reveal with the caret in the inner link', () {
      const nested = '**[[Title]]** x';
      final model = _model(nested);
      final inLink = nested.indexOf('Title') + 2;
      expect(
        _kinds(model.revealedTokens(selection: _caret(inLink), focused: true)),
        {PreviewTokenKind.bold, PreviewTokenKind.wikilink},
      );
      expect(_shows(model, nested, selection: _caret(inLink)), nested);
      // At the bold run's start only the bold run is touched.
      expect(
        _kinds(model.revealedTokens(selection: _caret(0), focused: true)),
        {PreviewTokenKind.bold},
      );
      expect(_shows(model, nested, selection: _caret(0)), '**Title** x');
    });
  });

  group('line reveal (Req 8, AC 6)', () {
    test(
      'a heading reveals its hashes while a caret or selection is on its line',
      () {
        const text = 'para\n## Head **b**\nnext';
        final model = _model(text);
        final line = model.lines[1];
        expect(line.kind, PreviewLineKind.heading);
        expect(line.start, 5);
        expect(line.contentEnd, 18);
        for (final c in [5, 6, 8, 10, 18]) {
          expect(model.revealedLines(selection: _caret(c), focused: true), {
            1,
          }, reason: 'caret $c');
        }
        expect(
          _shows(model, text, selection: _caret(10)),
          'para\n## Head b\nnext',
        );
        expect(model.revealedLines(selection: _range(2, 7), focused: true), {
          1,
        });
        expect(model.revealedLines(selection: _range(7, 2), focused: true), {
          1,
        });
        for (final c in [4, 19]) {
          expect(
            model.revealedLines(selection: _caret(c), focused: true),
            isEmpty,
            reason: 'caret $c is on another line',
          );
          expect(
            _shows(model, text, selection: _caret(c)),
            'para\nHead b\nnext',
            reason: 'caret $c',
          );
        }
      },
    );

    test('a rule image and transclusion line reveal while a caret or selection touches it', () {
      final image = '![p.png](${_obj('p.png')})';
      final text = 'top\n---\n$image\n![[2026-11-30#^abc12]]\nend';
      final model = _model(text);
      expect(
        [for (final l in model.lines) l.kind],
        [
          PreviewLineKind.plain,
          PreviewLineKind.rule,
          PreviewLineKind.imageLine,
          PreviewLineKind.transclusionLine,
          PreviewLineKind.plain,
        ],
      );
      for (final i in [1, 2, 3]) {
        final line = model.lines[i];
        for (final sel in [
          _caret(line.start),
          _caret(line.start + 1),
          _caret(line.contentEnd),
          _range(0, line.start),
          _range(line.contentEnd, text.length),
        ]) {
          expect(
            model.revealedLines(selection: sel, focused: true),
            contains(i),
            reason: 'line $i $sel',
          );
          final shown = _shows(model, text, selection: sel);
          expect(
            shown,
            contains(text.substring(line.start, line.contentEnd)),
            reason: 'line $i $sel shows its raw line',
          );
        }
        for (final sel in [
          _caret(line.start - 1),
          _caret(line.end),
          _range(0, line.start - 1),
        ]) {
          expect(
            model.revealedLines(selection: sel, focused: true),
            isNot(contains(i)),
            reason: 'line $i $sel',
          );
        }
      }
      expect(
        _shows(model, text, selection: _caret(0)),
        'top\n\n\n2026-11-30\nend',
      );
    });

    test('both fence lines reveal while a caret or selection touches any line of the block', () {
      const text = 'p\n```\none\ntwo\n```\nq';
      final model = _model(text);
      final open = model.lines[1];
      final close = model.lines[4];
      expect(open.kind, PreviewLineKind.fenceOpen);
      expect(close.kind, PreviewLineKind.fenceClose);
      for (var c = open.start; c <= close.contentEnd; c++) {
        expect(model.revealedLines(selection: _caret(c), focused: true), {
          1,
          4,
        }, reason: 'caret $c');
        expect(_shows(model, text, selection: _caret(c)), text);
      }
      expect(model.revealedLines(selection: _range(0, 2), focused: true), {
        1,
        4,
      });
      for (final sel in [_caret(1), _caret(close.end), _range(0, 1)]) {
        expect(
          model.revealedLines(selection: sel, focused: true),
          isEmpty,
          reason: '$sel',
        );
        expect(
          _shows(model, text, selection: sel),
          'p\n\none\ntwo\n\nq',
          reason: '$sel',
        );
      }
    });

    test('a revealed heading still hides the tokens the caret is not in', () {
      const text = '## A **b**';
      final model = _model(text);
      expect(model.revealedLines(selection: _caret(1), focused: true), {0});
      expect(_shows(model, text, selection: _caret(1)), '## A b');
    });
  });

  group('focus (Req 9, AC 7)', () {
    test('without focus nothing reveals whatever the selection', () {
      final model = _model(_sample);
      final none = model.hiddenRanges(focused: false);
      expect(_visible(_sample, none), _sampleShown);
      final selections = <SegmentSelection?>[
        null,
        _range(0, _sample.length),
        for (var c = 0; c <= _sample.length; c += 3) _caret(c),
      ];
      for (final sel in selections) {
        expect(
          model.revealedTokens(selection: sel, focused: false),
          isEmpty,
          reason: '$sel',
        );
        expect(
          model.revealedLines(selection: sel, focused: false),
          isEmpty,
          reason: '$sel',
        );
        expect(
          model.hiddenRanges(selection: sel, focused: false),
          none,
          reason: '$sel',
        );
      }
      // A focused field with no selection reveals nothing either.
      expect(model.hiddenRanges(focused: true), none);
    });
  });

  group('caret never inside hidden markup (Req 9, D8, AC 8)', () {
    test('a focused collapsed caret is never strictly inside a hidden range at any offset of a sample note', () {
      final text = _sampleWithItems;
      final model = _model(text);
      expect(
        model.hiddenRanges(focused: false).length,
        greaterThan(20),
        reason: 'the sample hides markup',
      );
      final markers = [
        for (final l in model.lines)
          if (l.kind == PreviewLineKind.listItem ||
              l.kind == PreviewLineKind.quote)
            InlineRange(l.start, l.md.textStart),
      ];
      for (var c = 0; c <= text.length; c++) {
        for (final h in model.hiddenRanges(
          selection: _caret(c),
          focused: true,
        )) {
          if (markers.any((m) => m.encloses(h))) continue;
          expect(
            h.start < c && c < h.end,
            isFalse,
            reason: 'caret $c inside hidden $h "${h.of(text)}"',
          );
        }
      }
    });
  });

  group('hidden ranges (AC 9)', () {
    test('hidden ranges are sorted disjoint non empty and inside the text for every selection', () {
      final text = _sampleWithItems;
      final model = _model(text);
      expect(model.hiddenRanges(focused: false), isNotEmpty);
      final selections = <SegmentSelection?>[
        null,
        _range(0, text.length),
        _range(5, 40),
        _range(text.length - 10, text.length),
        _range(60, 20),
        for (var c = 0; c <= text.length; c += 7) _caret(c),
      ];
      for (final focused in [true, false]) {
        for (final sel in selections) {
          _expectWellFormed(
            model.hiddenRanges(selection: sel, focused: focused),
            text.length,
            '$sel focused $focused',
          );
        }
      }
    });

    test('a caret in plain words of a paragraph gives the same hidden ranges as no caret', () {
      const text =
          '# Title\n'
          'Plain words here and **bold** there [[Link]].\n'
          '---';
      final model = _model(text);
      final none = model.hiddenRanges(focused: true);
      expect(
        _visible(text, none),
        'Title\nPlain words here and bold there Link.\n',
      );
      for (final word in ['Plain', 'words', 'here', 'there']) {
        final c = text.indexOf(word) + 2;
        expect(
          model.hiddenRanges(selection: _caret(c), focused: true),
          none,
          reason: 'caret in $word',
        );
        expect(
          model.revealedTokens(selection: _caret(c), focused: true),
          isEmpty,
        );
        expect(
          model.revealedLines(selection: _caret(c), focused: true),
          isEmpty,
        );
      }
    });
  });

  group('followable (Req 13, L15, AC 10)', () {
    test('wikilink transclusion tag http https mailto links and bare URLs are followable', () {
      for (final (text, kind, target) in [
        ('a [[Garden Plan]] b', PreviewTokenKind.wikilink, 'Garden Plan'),
        ('a [[ Spaced ]] b', PreviewTokenKind.wikilink, 'Spaced'),
        (
          'a ![[2026-11-30#^abc12]] b',
          PreviewTokenKind.transclusion,
          '2026-11-30',
        ),
        ('a #work b', PreviewTokenKind.tag, 'work'),
        ('a [x](http://e.com/p) b', PreviewTokenKind.link, 'http://e.com/p'),
        ('a [x](https://e.com/p) b', PreviewTokenKind.link, 'https://e.com/p'),
        ('a [x](HTTPS://E.com/p) b', PreviewTokenKind.link, 'HTTPS://E.com/p'),
        (
          'a [x](mailto:ada@example.com) b',
          PreviewTokenKind.link,
          'mailto:ada@example.com',
        ),
        ('a https://e.com/p b', PreviewTokenKind.bareUrl, 'https://e.com/p'),
        ('a http://e.com/p b', PreviewTokenKind.bareUrl, 'http://e.com/p'),
        (
          'a mailto:ada@example.com b',
          PreviewTokenKind.bareUrl,
          'mailto:ada@example.com',
        ),
      ]) {
        final t = _one(_model(text), kind);
        expect(t.followable, isTrue, reason: text);
        expect(t.target, target, reason: text);
      }
    });

    test('objects links inline attachment references and ftp links are not followable', () {
      for (final (text, kind) in [
        ('a [file](objects/readme.txt) b', PreviewTokenKind.link),
        ('a [x](${_obj('report.pdf')}) b', PreviewTokenKind.attachment),
        ('a ![x](${_obj('p.png')}) b', PreviewTokenKind.attachment),
        ('a [x](ftp://e.com/f) b', PreviewTokenKind.link),
        ('a [x](tel:5550100) b', PreviewTokenKind.link),
        ('a [x](openmemex://note/1) b', PreviewTokenKind.link),
        ('a **bold** b', PreviewTokenKind.bold),
        ('a `code` b', PreviewTokenKind.code),
      ]) {
        final t = _one(_model(text), kind);
        expect(t.followable, isFalse, reason: text);
      }
      final link = _one(
        _model('a [x](ftp://e.com/f) b'),
        PreviewTokenKind.link,
      );
      expect(link.target, 'ftp://e.com/f');
    });
  });

  group('hit lookup (AC 11)', () {
    test('the hit lookup returns the innermost token at an offset', () {
      const text = 'go **[[Garden]] now** #work';
      final model = _model(text);
      final bold = text.indexOf('**[[');
      final link = text.indexOf('[[');
      final linkEnd = text.indexOf(']]') + 2;
      final boldEnd = text.indexOf('now**') + 5;
      expect(model.tokenAt(bold)?.kind, PreviewTokenKind.bold);
      expect(model.tokenAt(link)?.kind, PreviewTokenKind.wikilink);
      expect(model.tokenAt(link + 3)?.kind, PreviewTokenKind.wikilink);
      expect(model.tokenAt(linkEnd - 1)?.kind, PreviewTokenKind.wikilink);
      expect(model.tokenAt(linkEnd)?.kind, PreviewTokenKind.bold);
      expect(model.tokenAt(boldEnd - 1)?.kind, PreviewTokenKind.bold);
      expect(model.tokenAt(link)?.span, InlineRange(link, linkEnd));
      expect(model.tokenAt(text.indexOf('#work'))?.kind, PreviewTokenKind.tag);
    });

    test(
      'the hit lookup returns none in plain text and one past a token end',
      () {
        const text = 'go **bold** then [[Pear]] end';
        final model = _model(text);
        final boldEnd = text.indexOf(' then');
        expect(model.tokenAt(boldEnd - 1)?.kind, PreviewTokenKind.bold);
        expect(model.tokenAt(0), isNull);
        expect(model.tokenAt(1), isNull);
        expect(model.tokenAt(boldEnd), isNull);
        expect(model.tokenAt(text.indexOf('**') - 1), isNull);
        expect(model.tokenAt(text.indexOf('end')), isNull);
        expect(model.tokenAt(text.length), isNull);
      },
    );
  });

  group('CRLF (AC 14)', () {
    final crlf = [
      'intro',
      '## Head',
      '**bold** [[Note]] #tag',
      '```',
      'code',
      '```',
      '---',
      '![p.png](${_obj('p.png')})',
      '![[2026-11-30#^abc12]]',
      'end',
    ].join('\r\n');

    test('ranges are right with CRLF line ends', () {
      final model = _model(crlf);
      expect(model.lines, hasLength(10));
      for (final l in model.lines.take(9)) {
        expect(l.end - l.contentEnd, 2, reason: '$l ends in CRLF');
        expect(crlf.substring(l.contentEnd, l.end), '\r\n');
      }
      expect(
        _shows(model, crlf, focused: false),
        'intro\r\nHead\r\nbold Note #tag\r\n\r\ncode\r\n\r\n\r\n\r\n'
        '2026-11-30\r\nend',
      );
      final bold = _one(model, PreviewTokenKind.bold);
      final at = crlf.indexOf('**bold**');
      expect(bold.span, InlineRange(at, at + 8));
      expect(bold.shown, InlineRange(at + 2, at + 6));
      expect(
        model.tokenAt(crlf.indexOf('Note'))?.kind,
        PreviewTokenKind.wikilink,
      );
      final tag = _one(model, PreviewTokenKind.tag);
      expect(tag.span.of(crlf), '#tag');
      // A caret at the heading's content end (before its CR) is on it; one
      // at the next line's start is not.
      final heading = model.lines[1];
      expect(
        model.revealedLines(
          selection: _caret(heading.contentEnd),
          focused: true,
        ),
        {1},
      );
      expect(
        model.revealedLines(selection: _caret(heading.end), focused: true),
        isEmpty,
      );
      // The fence's close line content end touches the block.
      expect(
        model.revealedLines(
          selection: _caret(model.lines[5].contentEnd),
          focused: true,
        ),
        {3, 5},
      );
    });

    test('a CRLF note gives the same tokens as its LF twin', () {
      final lf = crlf.replaceAll('\r\n', '\n');
      final a = _model(crlf);
      final b = _model(lf);
      expect(a.tokens, isNotEmpty);
      String describe(PreviewToken t, String text) =>
          '${t.kind} ${t.span.of(text)} ${t.shown.of(text)} '
          '${[for (final h in t.hidden) h.of(text)]} ${t.target} '
          '${t.followable}';
      expect(
        [for (final t in a.tokens) describe(t, crlf)],
        [for (final t in b.tokens) describe(t, lf)],
      );
      expect(
        [for (final l in a.lines) l.kind],
        [for (final l in b.lines) l.kind],
      );
    });
  });

  group('documented contracts (verify)', () {
    test('revealed lines come back in ascending order', () {
      final text = [
        '# H',
        '```',
        'x',
        '```',
        '---',
        '![p.png](${_obj('p.png')})',
        '## G',
      ].join('\n');
      final model = _model(text);
      final all = model
          .revealedLines(selection: _range(0, text.length), focused: true)
          .toList();
      expect(all, [0, 1, 3, 4, 5, 6]);
    });

    test('a lines list read before an update keeps its old content', () {
      final model = _model('# One\ntwo');
      final before = model.lines;
      model.update('plain\nmore\nlines\nhere');
      expect(before, hasLength(2));
      expect(before[0].kind, PreviewLineKind.heading);
      expect(before[1].kind, PreviewLineKind.plain);
      expect(before[0].hidden, [InlineRange(0, 2)]);
      expect(model.lines, hasLength(4));
      expect(model.lines[0].kind, PreviewLineKind.plain);
    });

    test('the lines list cannot be changed', () {
      final model = _model('a\nb');
      expect(() => model.lines[0] = model.lines[1], throwsUnsupportedError);
      expect(() => model.lines.length = 0, throwsUnsupportedError);
      expect(() => model.lines.add(model.lines[0]), throwsUnsupportedError);
      expect(() => model.lines[2], throwsRangeError);
    });

    test('a selection outside the text counts as no selection', () {
      const text = '## H **b**';
      final model = _model(text);
      final none = model.hiddenRanges(focused: false);
      expect(none, isNotEmpty);
      for (final sel in [
        _range(0, text.length + 1),
        _caret(text.length + 1),
        _range(-1, 3),
        _caret(-1),
      ]) {
        expect(
          model.hiddenRanges(selection: sel, focused: true),
          none,
          reason: '$sel',
        );
        expect(
          model.revealedLines(selection: sel, focused: true),
          isEmpty,
          reason: '$sel',
        );
        expect(
          model.revealedTokens(selection: sel, focused: true),
          isEmpty,
          reason: '$sel',
        );
      }
      // The text's own ends are inside it.
      expect(model.revealedLines(selection: _caret(0), focused: true), {0});
      expect(
        model.revealedLines(selection: _caret(text.length), focused: true),
        {0},
      );
      expect(
        model
            .revealedTokens(selection: _caret(text.length), focused: true)
            .map((t) => t.kind),
        [PreviewTokenKind.bold],
      );
    });

    test('adjacent hidden ranges may touch and still show the content', () {
      const text = '**[[x]]**';
      final model = _model(text);
      final hidden = model.hiddenRanges(focused: false);
      expect(_visible(text, hidden), 'x');
      _expectWellFormed(hidden, text.length, 'touching');
      var touching = 0;
      for (var i = 1; i < hidden.length; i++) {
        if (hidden[i - 1].end == hidden[i].start) touching++;
      }
      expect(touching, greaterThan(0));
    });

    test('hidden ranges of nested tokens come back sorted', () {
      const text = 'a [**b**](u) c';
      final model = _model(text);
      final hidden = model.hiddenRanges(focused: false);
      _expectWellFormed(hidden, text.length, 'nested');
      expect(_visible(text, hidden), 'a b c');
      expect(hidden.length, greaterThan(2));
    });

    test('a tag target is the name as written', () {
      final model = _model('see #Project here');
      final tag = _one(model, PreviewTokenKind.tag);
      expect(tag.target, 'Project');
      expect(tag.span.of('see #Project here'), '#Project');
    });

    test('a bare URL is dropped where it starts inside other markup', () {
      for (final (text, kind) in [
        ('a `https://e.com/x` b', PreviewTokenKind.code),
        ('a [[https://e.com/x]] b', PreviewTokenKind.wikilink),
        ('a [t](https://e.com/x) b', PreviewTokenKind.link),
      ]) {
        final model = _model(text);
        expect(_kinds(model.tokens), {kind}, reason: text);
      }
    });

    test('a bare URL inside emphasis content is kept', () {
      const text = 'a **https://e.com/x** b';
      final model = _model(text);
      expect(_kinds(model.tokens), {
        PreviewTokenKind.bold,
        PreviewTokenKind.bareUrl,
      });
      final url = _one(model, PreviewTokenKind.bareUrl);
      expect(url.span.of(text), 'https://e.com/x');
      expect(url.followable, isTrue);
    });

    test('a bare URL is cut short where a wikilink starts', () {
      const text = 'a https://e.com/path[[Note]] b';
      final model = _model(text);
      final url = _one(model, PreviewTokenKind.bareUrl);
      expect(url.span.of(text), 'https://e.com/path');
      expect(url.target, 'https://e.com/path');
      expect(url.shown, url.span);
      expect(_one(model, PreviewTokenKind.wikilink).span.of(text), '[[Note]]');
    });

    test('a bare URL cut short loses its trailing sentence punctuation', () {
      for (final p in ['.', ',', ';', ':', '!', '?', '.,']) {
        final text = 'a https://e.com/a$p[[N]] b';
        final url = _one(_model(text), PreviewTokenKind.bareUrl);
        expect(url.span.of(text), 'https://e.com/a', reason: 'after $p');
      }
      const kept = 'a https://e.com/a-[[N]] b';
      expect(
        _one(_model(kept), PreviewTokenKind.bareUrl).span.of(kept),
        'https://e.com/a-',
      );
    });

    test('a bare URL cut down to its scheme is dropped', () {
      for (final text in ['a https://[[N]] b', 'a https://.[[N]] b']) {
        expect(_kinds(_model(text).tokens), {
          PreviewTokenKind.wikilink,
        }, reason: text);
      }
    });

    test('a bare URL scheme is matched without regard to case', () {
      const text = 'a HTTPS://e.com/x[[N]] b';
      final model = _model(text);
      final url = _one(model, PreviewTokenKind.bareUrl);
      expect(url.span.of(text), 'HTTPS://e.com/x');
      expect(url.followable, isTrue);
    });

    test('a mailto bare URL loses trailing punctuation and is followable', () {
      const text = 'a mailto:x@e.com, b';
      final url = _one(_model(text), PreviewTokenKind.bareUrl);
      expect(url.target, 'mailto:x@e.com');
      expect(url.followable, isTrue);
    });

    test('leading frontmatter lines have no tokens and hide nothing', () {
      const text = '---\ntitle: **x** https://e.com\n---\n\nbody **b**\n';
      final model = _model(text);
      final kinds = [for (final l in model.lines) l.kind];
      expect(kinds.take(3), everyElement(PreviewLineKind.frontmatter));
      for (final l in model.lines.take(3)) {
        expect(l.tokens, isEmpty);
        expect(l.hidden, isEmpty);
      }
      expect(model.tokens.map((t) => t.kind), [PreviewTokenKind.bold]);
      final bodyStart = text.indexOf('body');
      expect(
        model.hiddenRanges(focused: false).every((h) => h.start >= bodyStart),
        isTrue,
      );
      expect(
        model.revealedLines(selection: _range(0, text.length), focused: true),
        isEmpty,
      );
    });

    test(
      'blank and whitespace only lines are blank lines with nothing in them',
      () {
        final model = _model('a\n\n  \nb');
        expect(
          [for (final l in model.lines) l.kind],
          [
            PreviewLineKind.plain,
            PreviewLineKind.blank,
            PreviewLineKind.blank,
            PreviewLineKind.plain,
          ],
        );
        expect(model.tokens, isEmpty);
        expect(model.hiddenRanges(focused: false), isEmpty);
      },
    );

    test('a fresh model with empty text is a single empty line', () {
      final model = _model('');
      expect(model.text, '');
      expect(model.lines, hasLength(1));
      expect(model.lines.single.kind, PreviewLineKind.blank);
      expect(model.tokens, isEmpty);
      expect(model.tokenAt(0), isNull);
      expect(model.hiddenRanges(focused: false), isEmpty);
    });

    test('a backslash escape is not a token and hides nothing', () {
      const text = r'a \*x\* b';
      final model = _model(text);
      expect(model.tokens, isEmpty);
      expect(model.hiddenRanges(focused: false), isEmpty);
    });

    test(
      'an image or transclusion line with spaces around it is still that line',
      () {
        final image = '  ![p.png](${_obj('p.png')})  ';
        expect(_model(image).lines.single.kind, PreviewLineKind.imageLine);
        const trans = '![[2026-11-30#^abc12]]   ';
        final model = _model(trans);
        expect(model.lines.single.kind, PreviewLineKind.transclusionLine);
        expect(_shows(model, trans, focused: false), '2026-11-30   ');
        expect(
          _model('![[2026-11-30#^abc12]] more').lines.single.kind,
          PreviewLineKind.plain,
        );
      },
    );

    test('a caret between the CR and LF of a CRLF reveals no line', () {
      for (final text in ['```\r\ncode\r\n```', '## H\r\nb', '---\r\nb']) {
        final model = _model(text);
        final between = model.lines.first.contentEnd + 1;
        expect(text.codeUnitAt(between - 1), 13);
        expect(text.codeUnitAt(between), 10);
        expect(
          model.revealedLines(selection: _caret(between), focused: true),
          isEmpty,
          reason: text,
        );
        expect(
          model.hiddenRanges(selection: _caret(between), focused: true),
          model.hiddenRanges(focused: false),
          reason: text,
        );
      }
    });

    test(
      'an unclosed fence reveals its opening line while the caret is below it',
      () {
        const text = 'p\n```\ncode\nmore';
        final model = _model(text);
        expect(model.lines[1].kind, PreviewLineKind.fenceOpen);
        expect(
          model.revealedLines(selection: _caret(text.length), focused: true),
          {1},
        );
        expect(
          model.revealedLines(selection: _caret(0), focused: true),
          isEmpty,
        );
      },
    );

    test('the hit lookup stops at the end of the text', () {
      const text = 'a **b**';
      final model = _model(text);
      expect(model.tokenAt(text.length - 1)?.kind, PreviewTokenKind.bold);
      expect(model.tokenAt(text.length), isNull);
      expect(model.tokenAt(-1), isNull);
    });

    test('a token describes itself with its kind', () {
      final model = _model('**b**');
      expect(model.tokens.single.toString(), contains('bold'));
    });
  });

  group('bare URL precedence (fix round 1)', () {
    test('a URL used as link text stays part of the link and follows the link target', () {
      const text = '[https://a.example](https://b.example)';
      final model = _model(text);
      expect(_kinds(model.tokens), {PreviewTokenKind.link});
      for (final o in [0, 1, 3, 10, 17, 18, 30]) {
        final hit = model.tokenAt(o);
        expect(hit?.kind, PreviewTokenKind.link, reason: 'offset $o');
        expect(hit?.target, 'https://b.example', reason: 'offset $o');
        expect(hit?.followable, isTrue, reason: 'offset $o');
      }
    });

    test('a URL used as the text of a link that is not followable never makes it followable', () {
      for (final (text, kind, offset) in [
        ('[https://a.example](ftp://h/x)', PreviewTokenKind.link, 3),
        ('[mailto:x@y.example](ftp://h/x)', PreviewTokenKind.link, 3),
        (
          '[https://a.example](${_obj('x.pdf')})',
          PreviewTokenKind.attachment,
          3,
        ),
        (
          '![https://a.example](${_obj('p.png')}) z',
          PreviewTokenKind.attachment,
          5,
        ),
        (
          'x ![https://a.example](${_obj('p.png')}) z',
          PreviewTokenKind.attachment,
          7,
        ),
      ]) {
        final model = _model(text);
        expect(_kinds(model.tokens), {kind}, reason: text);
        final at = model.tokenAt(offset);
        expect(at?.kind, kind, reason: text);
        expect(at?.followable, isFalse, reason: text);
      }
    });

    test('a URL beside a link is still its own followable token', () {
      const text = '[t](https://b.example) https://a.example';
      final model = _model(text);
      expect(_kinds(model.tokens), {
        PreviewTokenKind.link,
        PreviewTokenKind.bareUrl,
      });
      final url = _one(model, PreviewTokenKind.bareUrl);
      expect(url.span.of(text), 'https://a.example');
      expect(model.tokenAt(text.length - 2)?.kind, PreviewTokenKind.bareUrl);
    });

    test('emphasis or strike markers inside a bare URL leave the whole URL as one token', () {
      for (final (text, url) in [
        (
          'see https://e.com/pkg/__init__.py now',
          'https://e.com/pkg/__init__.py',
        ),
        ('https://e.com/wiki/_Foo_', 'https://e.com/wiki/_Foo_'),
        ('https://e.com/~~x~~', 'https://e.com/~~x~~'),
        ('https://e.com/a**b**', 'https://e.com/a**b**'),
        ('go https://e.com/*a*/b', 'https://e.com/*a*/b'),
      ]) {
        final model = _model(text);
        expect(_kinds(model.tokens), {PreviewTokenKind.bareUrl}, reason: text);
        final token = _one(model, PreviewTokenKind.bareUrl);
        expect(token.span.of(text), url, reason: text);
        expect(token.target, url, reason: text);
        expect(token.followable, isTrue, reason: text);
        expect(model.hiddenRanges(focused: false), isEmpty, reason: text);
        expect(_shows(model, text, focused: false), text, reason: text);
      }
    });

    test(
      'emphasis that opens before a URL still cuts the URL at its closer',
      () {
        for (final (text, kind, url) in [
          ('**https://x.com**', PreviewTokenKind.bold, 'https://x.com'),
          ('*see https://y.com*', PreviewTokenKind.italic, 'https://y.com'),
          (
            '**https://x.com/a_b_c**',
            PreviewTokenKind.bold,
            'https://x.com/a_b_c',
          ),
        ]) {
          final model = _model(text);
          expect(_kinds(model.tokens), {kind, PreviewTokenKind.bareUrl});
          final token = _one(model, PreviewTokenKind.bareUrl);
          expect(token.span.of(text), url, reason: text);
          expect(token.followable, isTrue, reason: text);
          expect(_one(model, kind).span, InlineRange(0, text.length));
        }
      },
    );

    test('a URL used as link text in a heading list item or quote keeps the link target', () {
      for (final line in [
        '## [https://a.example](https://b.example)',
        '- [https://a.example](https://b.example)',
        '> [https://a.example](https://b.example)',
      ]) {
        final model = _model(line);
        final hit = model.tokenAt(line.indexOf('https://a') + 2);
        expect(hit?.kind, PreviewTokenKind.link, reason: line);
        expect(hit?.target, 'https://b.example', reason: line);
      }
    });
  });

  group('table cells and line rules (fix round 1)', () {
    const table =
        'intro\n'
        '| Name | **Qty** |\n'
        '| --- | --- |\n'
        '| [[Pear]] | _3_ https://e.com/a |\n'
        'outro';

    test('tokens in table cells are line offset tokens that keep their hidden ranges but never hide', () {
      final model = _model(table);
      final bold = _one(model, PreviewTokenKind.bold);
      expect(bold.span.of(table), '**Qty**');
      expect(bold.hidden, [
        InlineRange(bold.span.start, bold.span.start + 2),
        InlineRange(bold.span.end - 2, bold.span.end),
      ]);
      expect(bold.shown.of(table), 'Qty');
      final link = _one(model, PreviewTokenKind.wikilink);
      expect(link.span.of(table), '[[Pear]]');
      expect(link.target, 'Pear');
      expect(link.followable, isTrue);
      expect(_one(model, PreviewTokenKind.italic).span.of(table), '_3_');
      final url = _one(model, PreviewTokenKind.bareUrl);
      expect(url.span.of(table), 'https://e.com/a');
      expect(url.followable, isTrue);
      // The delimiter line has no tokens; the cells' tokens are on their lines.
      expect(model.lines[2].tokens, isEmpty);
      expect(model.lines[1].tokens.map((t) => t.kind), [PreviewTokenKind.bold]);
      expect(model.lines[3].tokens, hasLength(3));
      // The hit lookup finds a cell token; the table still hides nothing.
      expect(model.tokenAt(bold.span.start + 3)?.kind, PreviewTokenKind.bold);
      expect(model.tokenAt(link.span.start)?.kind, PreviewTokenKind.wikilink);
      for (final focused in [true, false]) {
        expect(
          model.hiddenRanges(selection: _caret(0), focused: focused),
          isEmpty,
        );
      }
    });

    test('a transclusion with text or a space before it is not a transclusion line', () {
      for (final text in [
        ' ![[2026-11-30#^abc12]]',
        'x ![[2026-11-30#^abc12]]',
      ]) {
        final model = _model(text);
        expect(model.lines.single.kind, PreviewLineKind.plain, reason: text);
        expect(model.lines.single.hidden, isEmpty, reason: text);
        expect(
          _one(model, PreviewTokenKind.transclusion).followable,
          isTrue,
          reason: text,
        );
      }
    });
  });
}
