// WI #262 (B5, Q8): the accessory bar's suggestion functions without a widget
// tree. The link panel lists the desktop `[[` model's titles; the tag panel
// lists the vault's tags narrowed by `tagQueryAt` the way the desktop `#`
// popover ranks them (system tags dropped, at most 8). Neither panel exists
// for a range selection, an invalid selection or a query nothing matches.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/db.dart' show NoteTitle;
import 'package:open_memex_app/src/db/tags_reads.dart' show TagRow;
import 'package:open_memex_app/src/editor/wikilink_suggestions.dart';
import 'package:open_memex_app/src/mobile/editor/link_suggestions.dart';
import 'package:open_memex_app/src/mobile/editor/tag_suggestions.dart';

TagRow _tag(String name, [int count = 1]) =>
    TagRow(tag: name, noteCount: count, system: false);

NoteTitle _note(String title) =>
    NoteTitle(id: 'note-$title', title: title, updatedAt: 1795000000000);

/// [text] as the field holds it with the caret at [caret].
TextEditingValue _at(String text, int caret) => TextEditingValue(
  text: text,
  selection: TextSelection.collapsed(offset: caret),
);

List<String> _names(List<TagRow> rows) => [for (final r in rows) r.tag];

void main() {
  group('AC7 tag matches', () {
    test('tag matches drop the system tags for a blank and a typed query', () {
      final tags = [
        _tag('inbox', 9),
        _tag('agent-authored', 8),
        _tag('errands'),
      ];
      expect(_names(tagMatches(tags, '')), ['errands']);
      expect(_names(tagMatches(tags, 'in')), isEmpty);
      expect(_names(tagMatches(tags, 'agent')), isEmpty);
    });

    test(
      'tag matches for a blank query list the most used first then by name',
      () {
        final tags = [_tag('beta', 2), _tag('alfa', 2), _tag('gamma', 5)];
        expect(_names(tagMatches(tags, '')), ['gamma', 'alfa', 'beta']);
      },
    );

    test('tag matches stop at 8 for a blank and a typed query', () {
      final tags = [for (var i = 0; i < 10; i++) _tag('tag-$i', 10 - i)];
      expect(_names(tagMatches(tags, '')), hasLength(8));
      expect(_names(tagMatches(tags, '')).first, 'tag-0');
      expect(_names(tagMatches(tags, 'tag')), hasLength(8));
      expect(_names(tagMatches(tags, 'tag')).last, 'tag-7');
    });

    test(
      'tag matches rank the better score first and ignore the query case',
      () {
        final tags = [_tag('xtra'), _tag('tra'), _tag('garden')];
        expect(_names(tagMatches(tags, 'tra')), ['tra', 'xtra']);
        expect(_names(tagMatches(tags, 'TRA')), ['tra', 'xtra']);
        expect(_names(tagMatches(tags, 'grdn')), ['garden']);
      },
    );

    test('tag matches with equal scores keep the provider order', () {
      final tags = [_tag('ab-y'), _tag('ab-x'), _tag('ab-z')];
      expect(_names(tagMatches(tags, 'ab')), ['ab-y', 'ab-x', 'ab-z']);
    });

    test('tag matches list nothing when no tag holds the letters', () {
      expect(tagMatches([_tag('errands'), _tag('baking')], 'zzz'), isEmpty);
    });
  });

  group('AC7 tag suggestions', () {
    final tags = [_tag('errands', 5), _tag('baking', 3)];

    test('a tag query at a collapsed caret lists the matching tags', () {
      const text = 'Buy flour #err';
      final found = tagSuggestionsFor(_at(text, text.length), tags);
      expect(found, isNotNull);
      expect(found!.query.query, 'err');
      expect(found.query.start, 10);
      expect(_names(found.matches), ['errands']);
    });

    test('a bare hash lists every tag', () {
      final found = tagSuggestionsFor(_at('Buy #', 5), tags);
      expect(_names(found!.matches), ['errands', 'baking']);
    });

    test('no tag query or no matching tag gives no panel', () {
      expect(tagSuggestionsFor(_at('Buy flour', 9), tags), isNull);
      expect(tagSuggestionsFor(_at('Buy #zzz', 8), tags), isNull);
      expect(tagSuggestionsFor(_at('Buy #err', 8), const []), isNull);
    });

    test('a range selection or an invalid selection gives no tag panel', () {
      const text = 'Buy flour #err';
      expect(
        tagSuggestionsFor(
          const TextEditingValue(
            text: text,
            selection: TextSelection(baseOffset: 10, extentOffset: 14),
          ),
          tags,
        ),
        isNull,
      );
      expect(
        tagSuggestionsFor(const TextEditingValue(text: text), tags),
        isNull,
      );
    });

    test(
      'choosing a tag replaces the query and keeps the text after the caret',
      () {
        const text = 'Buy #er now';
        final value = _at(text, 7);
        final query = tagSuggestionsFor(value, tags)!.query;
        final chosen = chooseTag(value, query, tags.first);
        expect(chosen.text, 'Buy #errands now');
        expect(chosen.selection, const TextSelection.collapsed(offset: 12));
      },
    );
  });

  group('AC2 AC3 link suggestions', () {
    final titles = [_note('Sourdough starter'), _note('Garden plan')];

    test(
      'an open double bracket at a collapsed caret lists the model titles',
      () {
        const text = 'Feed [[Sou';
        final found = linkSuggestionsFor(_at(text, text.length), titles);
        expect(found, isNotNull);
        expect(found!.query.query, 'Sou');
        expect(found.query.start, 5);
        expect([for (final m in found.matches) m.title], ['Sourdough starter']);
        expect(
          found.matches,
          wikilinkMatches(titles, 'Sou'),
          reason: 'the desktop model',
        );
      },
    );

    test('no open double bracket or no matching title gives no panel', () {
      expect(linkSuggestionsFor(_at('Feed Sou', 8), titles), isNull);
      expect(linkSuggestionsFor(_at('Feed [[Zzz', 10), titles), isNull);
      expect(linkSuggestionsFor(_at('Feed [[Sou', 10), const []), isNull);
    });

    test('a range selection or an invalid selection gives no link panel', () {
      const text = 'Feed [[Sou';
      expect(
        linkSuggestionsFor(
          const TextEditingValue(
            text: text,
            selection: TextSelection(baseOffset: 5, extentOffset: 10),
          ),
          titles,
        ),
        isNull,
      );
      expect(
        linkSuggestionsFor(const TextEditingValue(text: text), titles),
        isNull,
      );
    });

    test(
      'choosing a title replaces the query and keeps the text after the caret',
      () {
        const text = 'Feed [[Sou now';
        final value = _at(text, 10);
        final query = linkSuggestionsFor(value, titles)!.query;
        final chosen = chooseLink(value, query, titles.first);
        expect(chosen.text, 'Feed [[Sourdough starter]] now');
        expect(chosen.selection, const TextSelection.collapsed(offset: 26));
      },
    );
  });
}
