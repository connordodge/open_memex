// WI #259 (B2, Spec #248 Req 30): the documented contracts of search the AC
// tests leave open: the Clear button, trimming, the one-character rule over
// earlier passages, "No results" only once the passages settled, passages
// alone, section headers, the note icons, the matched-word spans, and the
// server going away mid-debounce and coming back.
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:open_memex_app/src/mobile/search/search_screen.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/palette_passages.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_lists_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// A lists rig with the search route open.
Future<ListsRig> _wi259OpenedSearch(WidgetTester tester) async {
  final rig = await pumpListsShell(tester);
  await tapShown(tester, find.byKey(mobileSearchButtonKey));
  expect(shown(find.byKey(listsSearchFieldKey)), findsOneWidget);
  return rig;
}

/// Types [query] and lets the passages debounce and the answers land.
Future<void> _wi259Query(WidgetTester tester, ListsRig rig, String q) async {
  await tester.enterText(find.byKey(listsSearchFieldKey), q);
  await settleMobile(tester);
  rig.clock.advance(passagesDebounce);
  await settleMobile(tester);
}

Finder _wi259Section(String label) =>
    shown(find.text(label, findRichText: true));

/// The icon the row [key] shows.
IconData? _wi259RowIcon(WidgetTester tester, Key key) {
  final icons = tester
      .widgetList<Icon>(
        find.descendant(of: find.byKey(key), matching: find.byType(Icon)),
      )
      .map((i) => i.icon)
      .toList();
  expect(icons, hasLength(1), reason: 'one icon in the row');
  return icons.single;
}

void main() {
  holdFontFetches();

  group('AC7 search contracts', () {
    testWidgets(
      'the Clear button shows only with text is a leaf button and empties the query and the results',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await _wi259OpenedSearch(tester);
        expect(find.semantics.byLabel('Clear'), findsNothing);

        await _wi259Query(tester, rig, 'rye');

        final nodes = find.semantics.byLabel('Clear').evaluate().toList();
        expect(nodes, hasLength(1));
        final data = nodes.single.getSemanticsData();
        expect(data.flagsCollection.isButton, isTrue);
        expect(data.hasAction(SemanticsAction.tap), isTrue);
        expect(nodes.single.childrenCount, 0);
        expect(_wi259Section('TITLES'), findsOneWidget);
        final clear = find.byIcon(LucideIcons.x);
        expect(shown(clear), findsOneWidget);
        expect(
          tester
              .getSize(
                find.ancestor(of: clear, matching: find.byType(SizedBox)).first,
              )
              .height,
          greaterThanOrEqualTo(36 - 0.5),
        );

        await tester.tap(clear);
        await settleMobile(tester);

        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .controller
              .text,
          isEmpty,
        );
        expect(_wi259Section('TITLES'), findsNothing);
        expect(_wi259Section('PASSAGES'), findsNothing);
        expect(find.textContaining('No results'), findsNothing);
        expect(find.semantics.byLabel('Clear'), findsNothing);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets('a query is trimmed and a blank query shows nothing', (
      tester,
    ) async {
      final rig = await _wi259OpenedSearch(tester);

      await _wi259Query(tester, rig, '   ');
      expect(_wi259Section('TITLES'), findsNothing);
      expect(find.textContaining('No results'), findsNothing);
      expect(rig.searchRequests, 0);

      await _wi259Query(tester, rig, '  rye  ');
      expect(
        shown(find.byKey(listsSearchTitleKey(listsRyeBread))),
        findsOneWidget,
      );
      expect(_wi259Section('PASSAGES'), findsOneWidget);
      expect(rig.searchRequests, 1, reason: 'the trimmed query is searched');
    }, variant: _ios);

    testWidgets(
      'shortening the query to one character drops the passages of the longer one',
      (tester) async {
        final rig = await _wi259OpenedSearch(tester);
        await _wi259Query(tester, rig, 'ry');
        expect(_wi259Section('PASSAGES'), findsOneWidget);

        await _wi259Query(tester, rig, 'r');

        expect(_wi259Section('TITLES'), findsOneWidget);
        expect(_wi259Section('PASSAGES'), findsNothing);
        expect(find.textContaining('Switch to rye'), findsNothing);
      },
      variant: _ios,
    );

    testWidgets('a one character query with no title says No results', (
      tester,
    ) async {
      final rig = await _wi259OpenedSearch(tester);

      await _wi259Query(tester, rig, 'x');

      expect(
        shown(find.text('No results for “x”', findRichText: true)),
        findsOneWidget,
      );
      expect(rig.searchRequests, 0);
    }, variant: _ios);

    testWidgets(
      'No results waits for the passages to answer while the search is in flight',
      (tester) async {
        final rig = await _wi259OpenedSearch(tester);
        rig.server.hold();

        await _wi259Query(tester, rig, 'zzz');

        expect(rig.searchRequests, 1);
        expect(
          find.text('No results for “zzz”', findRichText: true),
          findsNothing,
          reason: 'the search has not answered',
        );

        rig.server.release();
        await settleMobile(tester);

        expect(
          shown(find.text('No results for “zzz”', findRichText: true)),
          findsOneWidget,
        );
      },
      variant: _ios,
    );

    testWidgets(
      'passages with no matching title show PASSAGES without a TITLES section',
      (tester) async {
        final rig = await _wi259OpenedSearch(tester);
        serveSearch(rig.server, 'xyz', listsRyeHits(listsNow));

        await _wi259Query(tester, rig, 'xyz');

        expect(_wi259Section('TITLES'), findsNothing);
        expect(_wi259Section('PASSAGES'), findsOneWidget);
        expect(
          shown(find.textContaining('Switch to rye', findRichText: true)),
          findsOneWidget,
        );
        expect(find.textContaining('No results'), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'the section eyebrows are headers and rows are leaf buttons with the note icons',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await _wi259OpenedSearch(tester);

        await _wi259Query(tester, rig, 'rye');

        for (final label in ['TITLES', 'PASSAGES']) {
          final nodes = find.semantics.byLabel(label).evaluate().toList();
          expect(nodes, hasLength(1), reason: label);
          expect(
            nodes.single.getSemanticsData().flagsCollection.isHeader,
            isTrue,
            reason: '$label is a header',
          );
        }
        for (final label in [
          'Rye bread',
          'Rye bread, Switch to rye for the winter loaves',
          '2026-11-28, Fed the rye starter at noon',
        ]) {
          final nodes = find.semantics.byLabel(label).evaluate().toList();
          expect(nodes, hasLength(1), reason: label);
          final data = nodes.single.getSemanticsData();
          expect(data.label, label);
          expect(data.flagsCollection.isButton, isTrue);
          expect(data.hasAction(SemanticsAction.tap), isTrue);
          expect(nodes.single.childrenCount, 0);
        }
        expect(
          _wi259RowIcon(tester, listsSearchTitleKey(listsRyeBread)),
          LucideIcons.fileText,
        );
        expect(
          _wi259RowIcon(tester, const Key('mobile-search-passage-c259-rye-1')),
          LucideIcons.fileText,
        );
        expect(
          _wi259RowIcon(tester, const Key('mobile-search-passage-c259-rye-2')),
          LucideIcons.calendar,
          reason: 'a daily note passage shows the calendar',
        );
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets('a daily note title shows the calendar icon', (tester) async {
      final rig = await _wi259OpenedSearch(tester);

      await _wi259Query(tester, rig, '2026-11-2');

      final key = listsSearchTitleKey(listsDay1129);
      expect(shown(find.byKey(key)), findsOneWidget);
      expect(_wi259RowIcon(tester, key), LucideIcons.calendar);
    }, variant: _ios);
  });

  group('AC9 search server away and back', () {
    testWidgets(
      'the server going away during the debounce sends no search and coming back runs the query without typing',
      (tester) async {
        final rig = await _wi259OpenedSearch(tester);
        final status = rig.container.read(
          hostedConnectionStatusProvider(fakeServerId).notifier,
        );
        await tester.enterText(find.byKey(listsSearchFieldKey), 'rye');
        await settleMobile(tester);

        rig.goOffline();
        status.state = HostedConnectionStatus.unreachable;
        await settleMobile(tester);
        rig.clock.advance(passagesDebounce);
        await settleMobile(tester);

        expect(rig.searchRequests, 0, reason: 'the pending search was closed');
        expect(shown(find.text(listsSearchOfflineCopy)), findsOneWidget);

        rig.goOnline();
        status.state = HostedConnectionStatus.connected;
        await settleMobile(tester);
        rig.clock.advance(passagesDebounce);
        await settleMobile(tester);

        expect(find.text(listsSearchOfflineCopy), findsNothing);
        expect(rig.searchRequests, 1, reason: 'the query ran again');
        expect(_wi259Section('PASSAGES'), findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets(
      'a connection status change that is not a return from unreachable does not search again',
      (tester) async {
        final rig = await _wi259OpenedSearch(tester);
        await _wi259Query(tester, rig, 'rye');
        expect(rig.searchRequests, 1);
        final status = rig.container.read(
          hostedConnectionStatusProvider(fakeServerId).notifier,
        );

        status.state = HostedConnectionStatus.tokenRejected;
        await settleMobile(tester);
        rig.clock.advance(passagesDebounce);
        await settleMobile(tester);

        expect(rig.searchRequests, 1);
      },
      variant: _ios,
    );
  });

  group('AC7 matched words', () {
    test('the snippet span colours each mark fg0 and keeps the text around them in fg1 at one weight', () {
      final span = mobileSnippetSpan('Feed the rye starter at noon', const [
        TextRange(start: 9, end: 12),
        TextRange(start: 24, end: 28),
      ]);

      final leaves = listsSpanStyles(span);
      expect(leaves.map((l) => l.$1).toList(), [
        'Feed the ',
        'rye',
        ' starter at ',
        'noon',
      ]);
      expect(leaves.map((l) => l.$2.color).toList(), [
        OmColors.fg1,
        OmColors.fg0,
        OmColors.fg1,
        OmColors.fg0,
      ]);
      expect(
        leaves.map((l) => l.$2.fontWeight).toSet(),
        hasLength(1),
        reason: 'one weight for the text and the marks',
      );
      expect(leaves.first.$2.fontWeight, FontWeight.w400);
      expect(leaves.first.$2.fontSize, 15);
      expect(span.toPlainText(), 'Feed the rye starter at noon');
    });

    test('the snippet span starts and ends on a mark without empty pieces', () {
      final span = mobileSnippetSpan('rye', const [
        TextRange(start: 0, end: 3),
      ]);

      expect(listsSpanStyles(span).map((l) => l.$1).toList(), ['rye']);
      expect(listsSpanStyles(span).single.$2.color, OmColors.fg0);
      expect(mobileSnippetSpan('plain', const []).toPlainText(), 'plain');
      expect(
        listsSpanStyles(mobileSnippetSpan('plain', const [])).single.$2.color,
        OmColors.fg1,
      );
    });

    test('the snippet span skips marks that overlap an earlier one or run past the text', () {
      final span = mobileSnippetSpan('abcdefghij', const [
        TextRange(start: 2, end: 5),
        TextRange(start: 4, end: 7),
        TextRange(start: 8, end: 11),
        TextRange(start: 5, end: 6),
      ]);

      expect(listsSpanStyles(span).map((l) => l.$1).toList(), [
        'ab',
        'cde',
        'f',
        'ghij',
      ]);
      expect(span.toPlainText(), 'abcdefghij');
    });
  });

  group('AC7 search review round 1', () {
    testWidgets(
      'eight canvases that out-rank a matching note never take its title slot',
      (tester) async {
        final rig = await pumpListsShell(tester);
        // Nine canvases whose titles score higher than the note "Garden plan".
        rig.server.route(
          'GET',
          '$listsApi/canvases',
          json: {
            'canvases': [
              for (var i = 0; i < 9; i++)
                {
                  'canvas_id': '01MB259CNV0000000000000C0$i',
                  'title': i == 0 ? 'Plan' : 'Plan $i',
                  'created_at': 1,
                  'updated_at': 2 + i,
                  'version': 1,
                  'node_count': 1,
                },
            ],
          },
        );
        serveSearch(rig.server, 'plan', const []);
        await tapShown(tester, find.byKey(mobileSearchButtonKey));

        await _wi259Query(tester, rig, 'plan');

        expect(
          shown(find.byKey(listsSearchTitleKey(listsGardenPlan))),
          findsOneWidget,
          reason: 'the note keeps a title slot',
        );
        expect(find.textContaining('Plan 1', findRichText: true), findsNothing);
        expect(find.textContaining('No results'), findsNothing);
      },
      variant: _ios,
    );

    testWidgets('opening search and typing never requests the canvases', (
      tester,
    ) async {
      final rig = await pumpListsShell(tester);
      expect(rig.gets('/canvases'), 0, reason: 'no canvases before search');
      await tapShown(tester, find.byKey(mobileSearchButtonKey));

      await _wi259Query(tester, rig, 'rye');

      expect(
        shown(find.byKey(listsSearchTitleKey(listsRyeBread))),
        findsOneWidget,
      );
      expect(rig.gets('/canvases'), 0);
    }, variant: _ios);

    testWidgets('the Clear target is at least 44 by 44', (tester) async {
      final rig = await _wi259OpenedSearch(tester);
      await _wi259Query(tester, rig, 'rye');

      final clear = find.byKey(const Key('mobile-search-clear'));
      expect(shown(clear), findsOneWidget);
      final size = tester.getSize(clear);
      expect(size.width, greaterThanOrEqualTo(44 - 0.5));
      expect(size.height, greaterThanOrEqualTo(44 - 0.5));
      final field = tester.getRect(find.byKey(listsSearchFieldKey));
      expect(
        tester.getRect(clear).right,
        moreOrLessEquals(field.right, epsilon: 0.5),
        reason: 'the target ends at the field right edge',
      );
      expect(
        tester.getRect(clear).center.dy,
        moreOrLessEquals(field.center.dy, epsilon: 0.5),
        reason: 'centred on the field',
      );
      expect(
        tester.getRect(find.byKey(listsSearchFieldKey)).height,
        greaterThanOrEqualTo(36 - 0.5),
      );
    }, variant: _ios);

    testWidgets('the input leaves room for the Clear target only with text', (
      tester,
    ) async {
      final rig = await _wi259OpenedSearch(tester);
      final field = tester.getRect(find.byKey(listsSearchFieldKey));
      expect(
        tester.getRect(find.byType(EditableText)).right,
        moreOrLessEquals(field.right - 10, epsilon: 0.5),
        reason: 'no Clear target: the input runs to the field padding',
      );

      await _wi259Query(tester, rig, 'rye');

      expect(
        tester.getRect(find.byType(EditableText)).right,
        lessThanOrEqualTo(
          tester.getRect(find.byKey(const Key('mobile-search-clear'))).left +
              0.5,
        ),
        reason: 'the input ends where the Clear target starts',
      );
    }, variant: _ios);

    testWidgets(
      'a tap on the Clear target outside the 36 pt field empties it',
      (tester) async {
        final rig = await _wi259OpenedSearch(tester);
        await _wi259Query(tester, rig, 'rye');
        final clear = find.byKey(const Key('mobile-search-clear'));
        final field = tester.getRect(find.byKey(listsSearchFieldKey));

        // 20 pt below the field's centre: inside the 44 target, outside the
        // 36 high field.
        await tester.tapAt(
          Offset(tester.getRect(clear).center.dx, field.center.dy + 20),
        );
        await settleMobile(tester);

        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .controller
              .text,
          isEmpty,
        );
      },
      variant: _ios,
    );

    testWidgets(
      'a query with no title and passages unavailable says No results',
      (tester) async {
        final rig = await _wi259OpenedSearch(tester);
        serveSearchUnavailable(rig.server, 'zzz');

        await _wi259Query(tester, rig, 'zzz');

        expect(rig.searchRequests, 1);
        expect(
          shown(find.text('No results for “zzz”', findRichText: true)),
          findsOneWidget,
        );
        expect(_wi259Section('TITLES'), findsNothing);
        expect(_wi259Section('PASSAGES'), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'a query with no title and a server error on the search says No results',
      (tester) async {
        final rig = await _wi259OpenedSearch(tester);
        rig.server.route(
          'GET',
          '$listsApi/search?q=zzz&limit=8',
          status: 500,
          json: {
            'error': {'code': 'internal', 'message': 'boom'},
          },
        );

        await _wi259Query(tester, rig, 'zzz');

        expect(rig.searchRequests, 1);
        expect(
          shown(find.text('No results for “zzz”', findRichText: true)),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );
  });
}
