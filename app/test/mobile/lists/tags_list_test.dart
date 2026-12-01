// WI #259 (B2, Spec #248 Req 29, 54-56; boards A1.6, A1.7; pack 259 "Tags
// and tag notes"; ruling Q7): the Tags tab and the tag notes screen. Tag
// rows read "#errands" with the count "4"; a tag opens its notes
// (`notesForTagAsyncProvider`) titled "#fermentation" with back "Tags".
// Each tag note's subtitle is "topic note · edited 2 hours ago", "note ·
// edited 5 days ago" or "daily note · <first line>", timed by the FakeClock,
// and a row opens its note through MobileSelection.
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/shell/mobile_chrome.dart'
    show MobileLargeTitle;
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_lists_rig.dart';
import '../../support/mobile_shell_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// A lists rig on the Tags tab.
Future<ListsRig> _wi259Tags(
  WidgetTester tester, {
  bool empty = false,
  double? textScale,
  DateTime? now,
}) async {
  final rig = await pumpListsShell(
    tester,
    empty: empty,
    textScale: textScale,
    now: now,
  );
  await rig.tapTab(tester, MobileTab.tags);
  return rig;
}

/// The shown tag row of [tag] (no "#").
Finder _wi259TagRow(String tag) => shown(find.byKey(listsTagsRowKey(tag)));

/// The shown "Tags" text outside the tab bar and outside the shell's large
/// title: the tag notes screen's back label.
Finder _wi259Back() => shown(
  find.byElementPredicate((e) {
    final w = e.widget;
    if (w is! RichText || w.text.toPlainText() != 'Tags') return false;
    var chrome = false;
    e.visitAncestorElements((a) {
      if (a.widget.key == mobileTabKey(MobileTab.tags) ||
          a.widget is MobileLargeTitle) {
        chrome = true;
        return false;
      }
      return true;
    });
    return !chrome;
  }, description: 'the Tags back label'),
);

/// Opens the tag notes screen of #fermentation.
Future<void> _wi259OpenFermentation(WidgetTester tester) =>
    tapShown(tester, find.byKey(listsTagsRowKey('fermentation')));

/// The subtitle copy of each fermentation note.
const _wi259Subtitles = [
  (listsSourdough, 'topic note · edited 2 hours ago'),
  (listsRyeBread, 'note · edited 5 days ago'),
  (listsDay1128, 'daily note · Starter doubled in 5 hours'),
];

void main() {
  holdFontFetches();

  group('AC5 Tags list', () {
    testWidgets('tag rows read the hash tag with its count like errands 4', (
      tester,
    ) async {
      await _wi259Tags(tester);

      for (final (tag, count) in listsTags) {
        final row = _wi259TagRow(tag);
        expect(row, findsOneWidget, reason: '#$tag row shown');
        final text = listsTextOf(tester, row);
        expect(text, contains('#$tag'));
        expect(text, contains('$count'));
      }
      final errands = listsTextOf(tester, _wi259TagRow('errands'));
      expect(errands, isNot(contains('##')));
      expect(
        tester.getRect(_wi259TagRow('errands')).top,
        lessThan(tester.getRect(_wi259TagRow('fermentation')).top),
      );
    }, variant: _ios);

    testWidgets(
      'tapping a tag opens the tag notes screen titled with the tag and back Tags',
      (tester) async {
        final rig = await _wi259Tags(tester);

        await _wi259OpenFermentation(tester);

        expect(
          shown(find.text('#fermentation', findRichText: true)),
          findsWidgets,
        );
        expect(_wi259TagRow('errands'), findsNothing, reason: 'list covered');
        expect(_wi259Back(), findsOneWidget, reason: 'back reads Tags');
        expect(rig.gets('/tags/fermentation/notes'), 1);
        expect(rig.state.stackOf(MobileTab.tags), isEmpty);
        for (final (id, _) in _wi259Subtitles) {
          expect(shown(find.byKey(listsTagNoteKey(id))), findsOneWidget);
        }

        await tapShown(tester, _wi259Back());

        expect(_wi259TagRow('errands'), findsOneWidget);
        expect(shown(find.byKey(listsTagNoteKey(listsRyeBread))), findsNothing);
      },
      variant: _ios,
    );
  });

  group('AC6 Tag notes', () {
    for (final (name, now) in [
      (
        'tag note subtitles read the role and the age from the FakeClock or the first line of a daily note',
        DateTime(2026, 11, 30, 9),
      ),
      (
        'tag note subtitles follow the FakeClock on another date',
        DateTime(2026, 6, 15, 14, 30),
      ),
    ]) {
      testWidgets(name, (tester) async {
        await _wi259Tags(tester, now: now);
        await _wi259OpenFermentation(tester);

        for (final (id, subtitle) in _wi259Subtitles) {
          final row = shown(find.byKey(listsTagNoteKey(id)));
          expect(row, findsOneWidget);
          final text = listsTextOf(tester, row);
          expect(text, contains(listsTitles[id]), reason: '$id title');
          expect(text, contains(subtitle), reason: '$id subtitle');
        }
      }, variant: _ios);
    }

    testWidgets('tapping a tag note opens it in the read view', (tester) async {
      final rig = await _wi259Tags(tester);
      await _wi259OpenFermentation(tester);

      await tapShown(tester, find.byKey(listsTagNoteKey(listsRyeBread)));

      expect(rig.state.tab, MobileTab.tags);
      expect(rig.state.top?.noteId, listsRyeBread);
      expect(shown(find.byKey(readStandInKey(listsRyeBread))), findsOneWidget);
      expect(find.byKey(editorStandInKey(listsRyeBread)), findsNothing);
    }, variant: _ios);

    testWidgets(
      'a tag note edited after the clock never shows a negative age',
      (tester) async {
        final rig = await pumpListsShell(tester);
        rig.server.route(
          'GET',
          '$listsApi/tags/garden/notes',
          json: {
            'notes': [
              {
                'note_id': listsGardenPlan,
                'title': 'Garden plan',
                'role': null,
                'first_line': null,
                'updated_at': listsNow
                    .add(const Duration(hours: 3))
                    .millisecondsSinceEpoch,
              },
            ],
          },
        );
        await rig.tapTab(tester, MobileTab.tags);

        await tapShown(tester, find.byKey(listsTagsRowKey('garden')));

        final row = shown(find.byKey(listsTagNoteKey(listsGardenPlan)));
        expect(row, findsOneWidget);
        final text = listsTextOf(tester, row);
        expect(text, contains('note · edited'));
        expect(text, isNot(contains('-')));
      },
      variant: _ios,
    );
  });

  group('AC12 Tags empty', () {
    testWidgets(
      'an empty vault shows No tags yet centred in fg2 with no error',
      (tester) async {
        await _wi259Tags(tester, empty: true);

        final empty = shown(find.text('No tags yet'));
        expect(empty, findsOneWidget);
        expect(textStyleOf(tester, empty).color, OmColors.fg2);
        expect(
          tester.getRect(empty).center.dx,
          moreOrLessEquals(390 / 2, epsilon: 1),
        );
        expect(find.textContaining('Not loaded'), findsNothing);
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );
  });

  group('AC13 Tags at 200 percent', () {
    testWidgets(
      'at text scale 2.0 on 390x844 the Tags list and the tag notes screen lay out without overflow',
      (tester) async {
        await _wi259Tags(tester, textScale: 2.0);
        expect(_wi259TagRow('fermentation'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await _wi259OpenFermentation(tester);

        expect(
          shown(find.byKey(listsTagNoteKey(listsSourdough))),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );
  });

  group('AC14 Tags rows', () {
    testWidgets(
      'tag rows and tag note rows are at least 44 tall with VoiceOver labels',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _wi259Tags(tester);

        final tag = listsSemanticsNode(RegExp(r'#errands'));
        expect(tag.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
        expect(tag.rect.height, greaterThanOrEqualTo(44 - 0.5));
        expect(
          tester.getSize(_wi259TagRow('errands')).height,
          greaterThanOrEqualTo(44 - 0.5),
        );

        await _wi259OpenFermentation(tester);
        final note = listsSemanticsNode(RegExp(r'^Rye bread'));
        expect(note.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
        expect(note.rect.height, greaterThanOrEqualTo(44 - 0.5));
        semantics.dispose();
      },
      variant: _ios,
    );
  });
}
