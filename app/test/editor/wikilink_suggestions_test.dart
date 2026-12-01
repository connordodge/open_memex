// WI #262 (B5, ruling Q8): the `[[` suggestion model extracted from the
// desktop wikilink popover into `editor/wikilink_suggestions.dart`. The
// trigger is the last `[[` within 64 characters before the caret with no
// `]]` or newline after it; a newline, `]` or `[` in the query closes it. A
// blank query lists the first 8 titles; otherwise titles scoring above 0 by
// `fuzzyScore`, best first, at most 8. The "+ Create" decision is separate,
// so the desktop keeps its row and mobile has none. The desktop popover
// calls this model and lists exactly what it gives. `flutter test` runs
// with `app/` as the working directory.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/db.dart';
import 'package:open_memex_app/src/editor/wikilink_suggestions.dart';
import 'package:open_memex_app/src/widgets/wikilink_autocomplete.dart';

import '../support/editor_scope.dart';

NoteTitle _note(int i, String title) =>
    NoteTitle(id: 'wi262-note-$i', title: title, updatedAt: 1795000000000 + i);

/// Ten titles in the provider order the panel keeps for a blank query.
List<NoteTitle> _titles() => [
  for (final (i, t) in const [
    'Garden plan',
    'Sourdough bake log',
    'Library books',
    'Sourdough starter',
    'Our soup pot',
    'Seed outline',
    'Errands list',
    'Bread',
    'Feeding schedule',
    'Tomato seedlings',
  ].indexed)
    _note(i, t),
];

List<String> _names(List<NoteTitle> notes) => [for (final n in notes) n.title];

/// The titles the desktop popover lists for [query], top to bottom, and
/// whether it shows its "+ Create" row.
Future<(List<String>, bool)> _desktopList(
  WidgetTester tester,
  List<NoteTitle> titles,
  String query,
) async {
  final controller = TextEditingController();
  addTearDown(controller.dispose);
  await pumpEditorScoped(
    tester,
    MaterialApp(
      home: Scaffold(
        body: WikilinkAutocomplete(
          controller: controller,
          caretLocator: () => const Offset(20, 20),
          onNoteCreatedSelect: (_) {},
        ),
      ),
    ),
    titles: titles,
  );
  await tester.pumpAndSettle();
  final text = '[[$query';
  controller.value = TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: text.length),
  );
  await tester.pumpAndSettle();
  final shown = <(double, String)>[];
  for (final n in titles) {
    final item = find.byKey(
      Key('wikilink-popover-item-${n.title}'),
      skipOffstage: false,
    );
    if (item.evaluate().isNotEmpty) {
      shown.add((tester.getTopLeft(item).dy, n.title));
    }
  }
  shown.sort((a, b) => a.$1.compareTo(b.$1));
  final create = find
      .byKey(const Key('wikilink-popover-create'), skipOffstage: false)
      .evaluate()
      .isNotEmpty;
  return ([for (final s in shown) s.$2], create);
}

void main() {
  group('AC5 trigger and closing rules', () {
    test('a query after the last open double bracket is found', () {
      const text = 'Feed the [[Sou';
      final q = wikilinkQueryAt(text, text.length);
      expect(q, isNotNull);
      expect(q!.start, 9);
      expect(q.query, 'Sou');

      final bare = wikilinkQueryAt('[[', 2);
      expect(bare, isNotNull);
      expect(bare!.start, 0);
      expect(bare.query, '');

      const twice = '[[Garden plan]] then [[Bre';
      final last = wikilinkQueryAt(twice, twice.length);
      expect(last, isNotNull);
      expect(last!.start, 21);
      expect(last.query, 'Bre');

      const mid = 'Feed [[Sou and more';
      final atCaret = wikilinkQueryAt(mid, 10);
      expect(atCaret, isNotNull);
      expect(atCaret!.start, 5);
      expect(atCaret.query, 'Sou', reason: 'the query ends at the caret');
    });

    test(
      'the open double bracket must sit within 64 characters of the caret',
      () {
        for (final lead in ['', 'Buy flour ']) {
          final inside = '$lead[[${'a' * 62}';
          final q = wikilinkQueryAt(inside, inside.length);
          expect(q, isNotNull, reason: 'lead "$lead": 64 characters back');
          expect(q!.start, lead.length);
          expect(q.query, 'a' * 62);

          final outside = '$lead[[${'a' * 63}';
          expect(
            wikilinkQueryAt(outside, outside.length),
            isNull,
            reason: 'lead "$lead": 65 characters back',
          );
        }
      },
    );

    for (final (name, text) in [
      ('a closing bracket in the query closes the trigger', 'Feed [[Sou]'),
      ('an opening bracket in the query closes the trigger', 'Feed [[Sou['),
      ('a newline in the query closes the trigger', 'Feed [[Sou\nmore'),
      (
        'a closed wikilink before the caret is no trigger',
        'Feed the [[Sourdough starter]] now',
      ),
      ('text without an open double bracket is no trigger', 'Feed the Sou'),
    ]) {
      test(name, () {
        expect(
          wikilinkQueryAt('Feed [[Sou', 10),
          isNotNull,
          reason: 'the open trigger it is compared with',
        );
        expect(wikilinkQueryAt(text, text.length), isNull, reason: text);
      });
    }

    test('a negative caret has no trigger', () {
      expect(wikilinkQueryAt('[[Sou', 5), isNotNull);
      expect(wikilinkQueryAt('[[Sou', -1), isNull);
    });
  });

  group('AC3 matches', () {
    test('a blank query lists the first 8 titles in provider order', () {
      final titles = _titles();
      final first8 = _names(titles).take(8).toList();
      expect(_names(wikilinkMatches(titles, '')), first8);
      expect(_names(wikilinkMatches(titles, '   ')), first8, reason: 'trimmed');
    });

    test(
      'Sou lists the fuzzy matches best first with Sourdough starter first',
      () {
        final titles = _titles();
        const expected = [
          'Sourdough starter',
          'Sourdough bake log',
          'Our soup pot',
          'Seed outline',
        ];
        expect(_names(wikilinkMatches(titles, 'Sou')), expected);
        expect(
          _names(wikilinkMatches(titles, 'SOU')),
          expected,
          reason: 'case',
        );
        expect(
          _names(wikilinkMatches(titles, ' sou ')),
          expected,
          reason: 'trim',
        );
      },
    );

    test('a query matching no title lists nothing', () {
      expect(_names(wikilinkMatches(_titles(), 'Bread')), ['Bread']);
      expect(wikilinkMatches(_titles(), 'Bakers percentages'), isEmpty);
    });

    test('matches stop at 8 best first', () {
      final titles = [
        for (var i = 12; i >= 1; i--) _note(i, 'Sourdough ${'x' * i}'),
      ];
      expect(_names(wikilinkMatches(titles, 'sour')), [
        for (var i = 1; i <= 8; i++) 'Sourdough ${'x' * i}',
      ]);
    });

    test('only titles scoring above zero are listed', () {
      // fuzzyScore of an in-order match is 108 - length here: 1 at 107
      // characters, 0 at 108, below 0 past it.
      final one = 'S${'a' * 51}ou${'b' * 53}';
      final zero = 'S${'a' * 52}ou${'b' * 53}';
      final below = 'S${'a' * 60}ou${'b' * 60}';
      expect(one.length, 107);
      expect(zero.length, 108);
      final titles = [_note(1, below), _note(2, zero), _note(3, one)];
      expect(_names(wikilinkMatches(titles, 'sou')), [one]);
    });

    test(
      'the create decision needs a query naming no listed title exactly',
      () {
        final titles = _titles();
        final sou = wikilinkMatches(titles, 'Sou');
        expect(wikilinkShowCreate('Sou', sou), isTrue);
        final exact = wikilinkMatches(titles, 'Sourdough starter');
        expect(wikilinkShowCreate('Sourdough starter', exact), isFalse);
        expect(
          wikilinkShowCreate(' Sourdough starter ', exact),
          isFalse,
          reason: 'trimmed',
        );
        expect(
          wikilinkShowCreate('sourdough starter', exact),
          isTrue,
          reason: 'the exact title is case sensitive, as on desktop',
        );
        expect(wikilinkShowCreate('', wikilinkMatches(titles, '')), isFalse);
        expect(
          wikilinkShowCreate('  ', wikilinkMatches(titles, '  ')),
          isFalse,
        );
        expect(
          wikilinkShowCreate('Bakers percentages', const []),
          isTrue,
          reason: 'desktop offers create when nothing matches',
        );
      },
    );

    for (final (name, query) in [
      ('the desktop popover lists the model matches for a blank query', ''),
      ('the desktop popover lists the model matches for Sou', 'Sou'),
      (
        'the desktop popover lists the model matches for Bakers percentages',
        'Bakers percentages',
      ),
      (
        'the desktop popover lists the model matches for Sourdough starter',
        'Sourdough starter',
      ),
    ]) {
      testWidgets(name, (tester) async {
        final titles = _titles();
        final (listed, create) = await _desktopList(tester, titles, query);
        final model = wikilinkMatches(titles, query);
        expect(listed, _names(model));
        expect(create, wikilinkShowCreate(query, model));
        if (query == 'Sou') {
          expect(listed.first, 'Sourdough starter', reason: 'a real list');
        }
      });
    }
  });

  group('AC6 desktop calls the extracted model', () {
    test(
      'the desktop wikilink popover calls the extracted suggestion model',
      () {
        final source = File('lib/src/widgets/wikilink_autocomplete.dart')
            .readAsStringSync();
        expect(
          source,
          contains("import '../editor/wikilink_suggestions.dart'"),
        );
        expect(source, contains('wikilinkQueryAt('));
        expect(source, contains('wikilinkMatches('));
        expect(source, contains('wikilinkShowCreate('));
        expect(
          source,
          isNot(contains('fuzzyScore(')),
          reason: 'the matching lives in the model only',
        );
        expect(
          source,
          isNot(contains("lastIndexOf('[[')")),
          reason: 'the trigger lives in the model only',
        );
      },
    );

    test('the mobile link suggestions use the extracted model and no desktop popover', () {
      const dir = 'lib/src/mobile/editor';
      final link = File('$dir/link_suggestions.dart');
      expect(link.existsSync(), isTrue, reason: 'link_suggestions.dart');
      expect(
        link.readAsStringSync(),
        contains('editor/wikilink_suggestions.dart'),
      );
      expect(File('$dir/tag_suggestions.dart').existsSync(), isTrue);
      for (final f in Directory(dir).listSync().whereType<File>()) {
        final src = f.readAsStringSync();
        expect(
          src,
          isNot(contains('wikilink_autocomplete.dart')),
          reason: f.path,
        );
        expect(src, isNot(contains('tag_autocomplete.dart')), reason: f.path);
      }
    });
  });
}
