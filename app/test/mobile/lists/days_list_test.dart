// WI #259 (B2, Spec #248 Req 26, 54-56; boards A1.3, A7.1; pack 259
// "Days"; rulings Q6, Q7): the Days tab. The Today row first ("Today
// 2026-11-30" with today's preview), then the daily notes newest first,
// grouped by month under each `DaysMonthGroup.header`, every dated row with
// the weekday, the ISO date, the preview and the review dot in
// `reviewStateColor`. Tapping Today goes to the Today tab (the editor);
// tapping a dated row opens its read view through MobileSelection.
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_lists_rig.dart';
import '../../support/mobile_shell_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// A lists rig on the Days tab.
Future<ListsRig> _wi259Days(
  WidgetTester tester, {
  bool empty = false,
  double? textScale,
}) async {
  final rig = await pumpListsShell(tester, empty: empty, textScale: textScale);
  await rig.tapTab(tester, MobileTab.days);
  return rig;
}

/// The shown Days row of [date].
Finder _wi259Row(String date) => shown(find.byKey(listsDaysRowKey(date)));

void main() {
  holdFontFetches();

  group('AC1 Days list', () {
    testWidgets(
      'the first Days row is Today 2026-11-30 with the preview of today',
      (tester) async {
        await _wi259Days(tester);

        final today = _wi259Row('2026-11-30');
        expect(today, findsOneWidget);
        final text = listsTextOf(tester, today);
        expect(text, contains('Today'));
        expect(text, contains('2026-11-30'));
        expect(text, contains('Feed the Sourdough starter'));
        expect(text, isNot(contains('Monday')), reason: 'Today, not Monday');

        final top = tester.getRect(today).top;
        for (final (date, _, _, _) in listsDays) {
          if (date == '2026-11-30') continue;
          expect(
            tester.getRect(_wi259Row(date)).top,
            greaterThan(top),
            reason: '$date comes after the Today row',
          );
        }
        for (final month in ['2026-11', '2026-10']) {
          expect(
            tester.getRect(find.byKey(listsDaysMonthKey(month))).top,
            greaterThan(top),
            reason: 'the $month header comes after the Today row',
          );
        }
        expect(
          find.byKey(listsDaysRowKey('2026-11-30')),
          findsOneWidget,
          reason: 'today is never also a dated row',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'the Today row follows the FakeClock date and the day after it is a dated row',
      (tester) async {
        final rig = await pumpListsShell(
          tester,
          now: DateTime(2026, 11, 29, 9),
        );
        await rig.tapTab(tester, MobileTab.days);

        final today = _wi259Row('2026-11-29');
        final todayText = listsTextOf(tester, today);
        expect(todayText, contains('Today'));
        expect(todayText, contains('2026-11-29'));
        expect(todayText, contains('Frost forecast, fleece over the leeks'));
        expect(todayText, isNot(contains('Sunday')));
        final top = tester.getRect(today).top;

        final next = _wi259Row('2026-11-30');
        final nextText = listsTextOf(tester, next);
        expect(nextText, isNot(contains('Today')), reason: 'not today');
        expect(nextText, contains('Monday'));
        expect(nextText, contains('Feed the Sourdough starter'));
        expect(tester.getRect(next).top, greaterThan(top));
        expect(find.byKey(listsDaysRowKey('2026-11-29')), findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets(
      'daily notes follow newest first grouped by month with weekday ISO date and preview',
      (tester) async {
        await _wi259Days(tester);

        final nov = find.byKey(listsDaysMonthKey('2026-11'));
        final oct = find.byKey(listsDaysMonthKey('2026-10'));
        expect(nov, findsOneWidget);
        expect(oct, findsOneWidget);
        const expected = [
          ('2026-11-29', 'Sunday', 'Frost forecast, fleece over the leeks'),
          ('2026-11-28', 'Saturday', 'Starter doubled in 5 hours at 24°C'),
          ('2026-11-27', 'Friday', 'Pressed the apple cider'),
          ('2026-10-31', 'Saturday', 'Planted garlic along the fence'),
        ];
        double? last;
        for (final (date, weekday, preview) in expected) {
          final row = _wi259Row(date);
          expect(row, findsOneWidget, reason: '$date row shown');
          final text = listsTextOf(tester, row);
          expect(text, contains(weekday), reason: '$date weekday');
          expect(text, contains(date), reason: '$date ISO date');
          expect(text, contains(preview), reason: '$date preview');
          final top = tester.getRect(row).top;
          if (last != null) {
            expect(top, greaterThan(last), reason: '$date newest first');
          }
          last = top;
        }
        final novTop = tester.getRect(nov).top;
        final octTop = tester.getRect(oct).top;
        expect(
          novTop,
          lessThan(tester.getRect(_wi259Row('2026-11-29')).top),
          reason: 'November header above its rows',
        );
        expect(
          octTop,
          greaterThan(tester.getRect(_wi259Row('2026-11-27')).top),
          reason: 'October header after the last November row',
        );
        expect(
          octTop,
          lessThan(tester.getRect(_wi259Row('2026-10-31')).top),
          reason: 'October header above its row',
        );
      },
      variant: _ios,
    );

    testWidgets('the month headers read November 2026 and October 2026', (
      tester,
    ) async {
      await _wi259Days(tester);

      expect(
        listsTextOf(tester, find.byKey(listsDaysMonthKey('2026-11'))),
        'November 2026',
      );
      expect(
        listsTextOf(tester, find.byKey(listsDaysMonthKey('2026-10'))),
        'October 2026',
      );
      expect(
        find.text('NOVEMBER 2026'),
        findsNothing,
        reason: 'sentence case, not upper case (Q6)',
      );
    }, variant: _ios);

    testWidgets(
      'each dated row shows the review dot in reviewStateColor of its review state',
      (tester) async {
        await _wi259Days(tester);

        const expected = {
          '2026-11-29': OmColors.accentSoft,
          '2026-11-28': OmColors.fg3,
          '2026-11-27': OmColors.warn,
          '2026-10-31': OmColors.fg3,
        };
        for (final MapEntry(key: date, value: color) in expected.entries) {
          final dot = find.descendant(
            of: _wi259Row(date),
            matching: find.byKey(listsDaysDotKey(date)),
          );
          expect(dot, findsOneWidget, reason: '$date has a review dot');
          expect(listsDotColor(tester, dot), color, reason: '$date dot colour');
        }
      },
      variant: _ios,
    );

    testWidgets('the Days list reads the daily notes once on first show', (
      tester,
    ) async {
      final rig = await pumpListsShell(tester);
      final before = rig.gets('/daily-notes');

      await rig.tapTab(tester, MobileTab.days);

      expect(rig.gets('/daily-notes'), before + 1);
      expect(_wi259Row('2026-11-29'), findsOneWidget);
    }, variant: _ios);
  });

  group('AC2 Days taps', () {
    testWidgets('tapping the Today row goes to the Today tab in the editor', (
      tester,
    ) async {
      final rig = await _wi259Days(tester);

      await tapShown(tester, find.byKey(listsDaysRowKey('2026-11-30')));

      expect(rig.state.tab, MobileTab.today);
      expect(rig.state.stackOf(MobileTab.today), isEmpty);
      expect(rig.state.stackOf(MobileTab.days), isEmpty);
      expect(shown(find.byKey(listsTodayStandInKey)), findsOneWidget);
      expect(find.byKey(readStandInKey(listsDayToday)), findsNothing);
    }, variant: _ios);

    testWidgets('tapping Sunday 2026-11-29 opens that daily note read view', (
      tester,
    ) async {
      final rig = await _wi259Days(tester);

      await tapShown(tester, find.byKey(listsDaysRowKey('2026-11-29')));

      expect(rig.state.tab, MobileTab.days);
      expect(rig.state.stackOf(MobileTab.days).map((e) => e.noteId), [
        listsDay1129,
      ]);
      expect(rig.state.visibleNoteId, listsDay1129);
      expect(shown(find.byKey(readStandInKey(listsDay1129))), findsOneWidget);
      expect(find.byKey(editorStandInKey(listsDay1129)), findsNothing);
      expect(rig.noteGets(listsDay1129), 1);
    }, variant: _ios);
  });

  group('AC12 Days empty', () {
    testWidgets(
      'an empty vault keeps the Today row and shows No daily notes yet under it centred in fg2',
      (tester) async {
        await _wi259Days(tester, empty: true);

        final today = _wi259Row('2026-11-30');
        expect(today, findsOneWidget);
        expect(listsTextOf(tester, today), contains('Today'));
        final empty = shown(find.text('No daily notes yet'));
        expect(empty, findsOneWidget);
        expect(textStyleOf(tester, empty).color, OmColors.fg2);
        final rect = tester.getRect(empty);
        expect(rect.top, greaterThanOrEqualTo(tester.getRect(today).bottom));
        expect(rect.center.dx, moreOrLessEquals(390 / 2, epsilon: 1));
        expect(find.textContaining('Not loaded'), findsNothing);
        expect(find.byKey(listsDaysMonthKey('2026-11')), findsNothing);
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );
  });

  group('AC13 Days at 200 percent', () {
    testWidgets(
      'at text scale 2.0 on 390x844 Days rows show the weekday and date with no preview and no overflow',
      (tester) async {
        await _wi259Days(tester, textScale: 2.0);

        final today = _wi259Row('2026-11-30');
        expect(today, findsOneWidget);
        final todayText = listsTextOf(tester, today);
        expect(todayText, contains('Today'));
        expect(todayText, contains('2026-11-30'));
        expect(todayText, isNot(contains('Feed the Sourdough starter')));
        final sunday = _wi259Row('2026-11-29');
        expect(sunday, findsOneWidget);
        final sundayText = listsTextOf(tester, sunday);
        expect(sundayText, contains('Sunday'));
        expect(sundayText, contains('2026-11-29'));
        expect(sundayText, isNot(contains('Frost forecast')));
        expect(tester.getRect(sunday).right, lessThanOrEqualTo(390 + 0.5));
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );

    testWidgets('at text scale 1.75 Days rows already drop the preview', (
      tester,
    ) async {
      await _wi259Days(tester, textScale: 1.75);

      final sunday = _wi259Row('2026-11-29');
      expect(sunday, findsOneWidget);
      expect(listsTextOf(tester, sunday), isNot(contains('Frost forecast')));
      expect(tester.takeException(), isNull);
    }, variant: _ios);

    testWidgets('at text scale 1.7 Days rows keep the preview', (tester) async {
      await _wi259Days(tester, textScale: 1.7);

      final sunday = _wi259Row('2026-11-29');
      expect(sunday, findsOneWidget);
      expect(listsTextOf(tester, sunday), contains('Frost forecast'));
    }, variant: _ios);
  });

  group('AC14 Days rows', () {
    testWidgets(
      'Days rows are at least 44 tall with VoiceOver labels like Today 2026-11-30',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _wi259Days(tester);

        for (final (label, date) in [
          (r'^Today, 2026-11-30', '2026-11-30'),
          (r'^Sunday, 2026-11-29', '2026-11-29'),
        ]) {
          final node = listsSemanticsNode(RegExp(label));
          expect(
            node.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
            reason: '$date row is tappable for VoiceOver',
          );
          expect(node.rect.height, greaterThanOrEqualTo(44 - 0.5));
          expect(
            tester.getSize(_wi259Row(date)).height,
            greaterThanOrEqualTo(44 - 0.5),
          );
        }
        semantics.dispose();
      },
      variant: _ios,
    );
  });
}
