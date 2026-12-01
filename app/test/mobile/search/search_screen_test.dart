// WI #259 (B2, Spec #248 Req 30, 54-56; board A1.8; pack 259 "Search";
// ruling D8, Q7): the search route. It searches titles and passages with
// the Command palette's query rules: one character lists titles only, from
// `passagesMinQuery` (2) both "TITLES" and "PASSAGES" show, and titles
// still show when passages are unavailable. Canvases and app commands
// never appear. A title or a passage opens its note through
// MobileSelection. It reuses `paletteTitlesSourceProvider` and
// `palettePassagesProvider` through mobile override lines and never builds
// `tabsProvider` or a palette chooser. While the server is unreachable it
// shows "Search needs a connection to nas." and sends no search request.
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/command_palette_state.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/palette_passages.dart';
import 'package:open_memex_app/src/state/tabs_state.dart' show tabsProvider;
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:path/path.dart' as p;

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_lists_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// Every provider a container built.
class _Wi259Recorder extends ProviderObserver {
  final List<ProviderBase<Object?>> added = [];

  @override
  void didAddProvider(
    ProviderBase<Object?> provider,
    Object? value,
    ProviderContainer container,
  ) => added.add(provider);
}

/// Opens the search route from the shown nav bar's search button.
Future<void> _wi259OpenSearch(WidgetTester tester) async {
  await tapShown(tester, find.byKey(mobileSearchButtonKey));
  expect(
    shown(find.byKey(listsSearchFieldKey)),
    findsOneWidget,
    reason: 'the search field is shown',
  );
}

/// Types [query] into the search field and lets the passages debounce
/// ([passagesDebounce], on the FakeClock) and the answers land.
Future<void> _wi259Type(WidgetTester tester, ListsRig rig, String query) async {
  await tester.enterText(find.byKey(listsSearchFieldKey), query);
  await settleMobile(tester);
  rig.clock.advance(passagesDebounce);
  await settleMobile(tester);
}

/// A lists rig with the search route open.
Future<ListsRig> _wi259Search(
  WidgetTester tester, {
  double? textScale,
  List<ProviderObserver> observers = const [],
}) async {
  final rig = await pumpListsShell(
    tester,
    textScale: textScale,
    observers: observers,
  );
  await _wi259OpenSearch(tester);
  return rig;
}

/// The shown section eyebrow [label] ("TITLES", "PASSAGES").
Finder _wi259Section(String label) =>
    shown(find.text(label, findRichText: true));

/// The shown passage row text containing [snippet].
Finder _wi259Passage(String snippet) =>
    shown(find.textContaining(snippet, findRichText: true));

/// The shown "No results" copy for [query].
Finder _wi259NoResults(String query) =>
    shown(find.text('No results for “$query”', findRichText: true));

void main() {
  holdFontFetches();

  group('AC7 search', () {
    testWidgets('the search field has Cancel which closes search', (
      tester,
    ) async {
      await _wi259Search(tester);

      final cancel = shown(find.byKey(listsSearchCancelKey));
      expect(cancel, findsOneWidget);
      expect(
        find.descendant(of: cancel, matching: find.text('Cancel')),
        findsOneWidget,
      );
      expect(
        tester.getRect(cancel).left,
        greaterThanOrEqualTo(
          tester.getRect(shown(find.byKey(listsSearchFieldKey))).right - 0.5,
        ),
        reason: 'Cancel sits right of the field',
      );

      await tapShown(tester, find.byKey(listsSearchCancelKey));

      expect(find.byKey(listsSearchFieldKey), findsNothing);
      expect(shown(find.byKey(mobileSearchButtonKey)), findsOneWidget);
    }, variant: _ios);

    testWidgets('an empty query shows nothing below the field', (tester) async {
      final rig = await _wi259Search(tester);

      expect(_wi259Section('TITLES'), findsNothing);
      expect(_wi259Section('PASSAGES'), findsNothing);
      expect(find.textContaining('No results'), findsNothing);
      expect(rig.searchRequests, 0);
    }, variant: _ios);

    testWidgets(
      'a one character query shows titles only and sends no search request',
      (tester) async {
        final rig = await _wi259Search(tester);

        await _wi259Type(tester, rig, 'r');

        expect(_wi259Section('TITLES'), findsOneWidget);
        expect(
          shown(find.byKey(listsSearchTitleKey(listsRyeBread))),
          findsOneWidget,
        );
        expect(_wi259Section('PASSAGES'), findsNothing);
        expect(rig.searchRequests, 0);
      },
      variant: _ios,
    );

    testWidgets('from two characters both TITLES and PASSAGES sections show', (
      tester,
    ) async {
      expect(passagesMinQuery, 2);
      final rig = await _wi259Search(tester);

      await _wi259Type(tester, rig, 'ry');

      final titles = _wi259Section('TITLES');
      final passages = _wi259Section('PASSAGES');
      expect(titles, findsOneWidget);
      expect(passages, findsOneWidget);
      expect(
        shown(find.byKey(listsSearchTitleKey(listsRyeBread))),
        findsOneWidget,
      );
      final rye = _wi259Passage('Switch to rye for the winter loaves');
      final daily = _wi259Passage('Fed the rye starter at noon');
      expect(rye, findsOneWidget);
      expect(daily, findsOneWidget);
      expect(rig.searchRequests, 1);
      final passagesTop = tester.getRect(passages).top;
      expect(tester.getRect(titles).top, lessThan(passagesTop));
      expect(tester.getRect(rye).top, greaterThan(passagesTop));
      expect(tester.getRect(daily).top, greaterThan(passagesTop));
    }, variant: _ios);

    testWidgets('with passages unavailable titles still show', (tester) async {
      final rig = await _wi259Search(tester);
      serveSearchUnavailable(rig.server, 'ry');

      await _wi259Type(tester, rig, 'ry');

      expect(rig.searchRequests, 1);
      expect(_wi259Section('TITLES'), findsOneWidget);
      expect(
        shown(find.byKey(listsSearchTitleKey(listsRyeBread))),
        findsOneWidget,
      );
      expect(_wi259Passage('Switch to rye'), findsNothing);
      expect(_wi259NoResults('ry'), findsNothing);
      expect(tester.takeException(), isNull);
    }, variant: _ios);

    testWidgets('canvases and app commands never appear in search', (
      tester,
    ) async {
      final rig = await _wi259Search(tester);

      await _wi259Type(tester, rig, 'rye');
      expect(
        shown(find.byKey(listsSearchTitleKey(listsRyeBread))),
        findsOneWidget,
      );
      expect(
        find.textContaining(listsCanvasTitle, findRichText: true),
        findsNothing,
      );
      expect(find.byKey(listsSearchTitleKey(listsCanvas)), findsNothing);

      for (final (query, command) in [
        ('days', 'Show Days'),
        ('new', 'New note'),
        ('new', 'New canvas'),
      ]) {
        await _wi259Type(tester, rig, query);
        expect(
          find.text(command, findRichText: true),
          findsNothing,
          reason: 'the app command $command',
        );
      }
    }, variant: _ios);

    testWidgets('tapping a title opens that note and closes search', (
      tester,
    ) async {
      final rig = await _wi259Search(tester);
      await _wi259Type(tester, rig, 'rye');

      await tapShown(tester, find.byKey(listsSearchTitleKey(listsRyeBread)));

      expect(find.byKey(listsSearchFieldKey), findsNothing);
      expect(rig.state.top?.noteId, listsRyeBread);
      expect(shown(find.byKey(readStandInKey(listsRyeBread))), findsOneWidget);
      expect(rig.noteGets(listsRyeBread), 1);
    }, variant: _ios);

    testWidgets('tapping a passage opens that note and closes search', (
      tester,
    ) async {
      final rig = await _wi259Search(tester);
      await _wi259Type(tester, rig, 'rye');

      await tapShown(tester, _wi259Passage('Fed the rye starter at noon'));

      expect(find.byKey(listsSearchFieldKey), findsNothing);
      expect(rig.state.top?.noteId, listsDay1128);
      expect(shown(find.byKey(readStandInKey(listsDay1128))), findsOneWidget);
    }, variant: _ios);

    testWidgets(
      'a query with no titles and no passages shows No results for zzz centred in fg2',
      (tester) async {
        final rig = await _wi259Search(tester);

        await _wi259Type(tester, rig, 'zzz');

        expect(rig.searchRequests, 1);
        final empty = _wi259NoResults('zzz');
        expect(empty, findsOneWidget);
        expect(textStyleOf(tester, empty).color, OmColors.fg2);
        expect(
          tester.getRect(empty).center.dx,
          moreOrLessEquals(390 / 2, epsilon: 1),
        );
        expect(_wi259Section('TITLES'), findsNothing);
        expect(_wi259Section('PASSAGES'), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'the matched word in a passage is fg0 at weight 400 against fg1 text',
      (tester) async {
        final rig = await _wi259Search(tester);
        await _wi259Type(tester, rig, 'rye');

        final snippet = _wi259Passage('Switch to rye for the winter loaves');
        expect(snippet, findsOneWidget);
        final rich = tester.widget<RichText>(
          find
              .descendant(
                of: snippet,
                matching: find.byType(RichText),
                matchRoot: true,
              )
              .first,
        );
        final spans = listsSpanStyles(rich.text);
        final matched = [
          for (final (text, style) in spans)
            if (text.toLowerCase() == 'rye') style,
        ];
        expect(matched, hasLength(1), reason: 'rye is its own span');
        expect(matched.single.color, OmColors.fg0);
        expect(matched.single.fontWeight ?? FontWeight.w400, FontWeight.w400);
        final context = [
          for (final (text, style) in spans)
            if (text.trim().isNotEmpty && text.toLowerCase() != 'rye') style,
        ];
        expect(context, isNotEmpty);
        for (final style in context) {
          expect(style.color, OmColors.fg1, reason: 'snippet context in fg1');
        }
      },
      variant: _ios,
    );
  });

  group('AC8 search providers', () {
    testWidgets(
      'search builds paletteTitlesSourceProvider and palettePassagesProvider and never tabsProvider or a palette chooser',
      (tester) async {
        final recorder = _Wi259Recorder();
        final rig = await _wi259Search(tester, observers: [recorder]);
        await _wi259Type(tester, rig, 'rye');
        expect(_wi259Passage('Fed the rye starter'), findsOneWidget);
        await tapShown(tester, find.byKey(listsSearchTitleKey(listsRyeBread)));
        await _wi259OpenSearch(tester);
        await _wi259Type(tester, rig, 'rye');
        await tapShown(tester, _wi259Passage('Fed the rye starter at noon'));

        expect(recorder.added, contains(paletteTitlesSourceProvider));
        expect(recorder.added, contains(palettePassagesProvider));
        for (final (name, provider) in <(String, ProviderBase<Object?>)>[
          ('tabsProvider', tabsProvider),
          ('paletteCommandChooserProvider', paletteCommandChooserProvider),
          ('paletteNoteChooserProvider', paletteNoteChooserProvider),
          ('palettePassageChooserProvider', palettePassageChooserProvider),
          (
            'paletteAttachmentChooserProvider',
            paletteAttachmentChooserProvider,
          ),
        ]) {
          expect(
            recorder.added.where((x) => identical(x, provider)),
            isEmpty,
            reason: '$name is built 0 times',
          );
        }
        expect(rig.state.top?.noteId, listsDay1128);
      },
      variant: _ios,
    );

    test('mobile overrides add their own palette source lines and never spread palettePassagesOverrides', () {
      final overrides = File(
        p.join('lib', 'src', 'mobile', 'mobile_overrides.dart'),
      ).readAsStringSync();
      expect(
        overrides,
        matches(RegExp(r'paletteTitles(Override|SourceProvider)')),
        reason: 'a mobile titles source line',
      );
      expect(
        overrides,
        matches(RegExp(r'palettePassagesProvider\s*\.\s*overrideWith')),
        reason: 'a mobile passages source line',
      );
      expect(overrides, isNot(contains('palettePassagesOverrides')));
      for (final f
          in Directory(p.join('lib', 'src', 'mobile'))
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart'))) {
        final code = f.readAsStringSync().replaceAll(RegExp(r'//[^\n]*'), '');
        expect(
          code,
          isNot(matches(RegExp(r'palette\w*ChooserProvider'))),
          reason: '${f.path} reads no palette chooser',
        );
        expect(
          code,
          isNot(matches(RegExp(r'\btabsProvider\b'))),
          reason: '${f.path} never reads tabsProvider',
        );
      }
    });
  });

  group('AC9 search offline', () {
    testWidgets(
      'while the server is unreachable search shows Search needs a connection to nas and sends no search request',
      (tester) async {
        final rig = await pumpListsShell(tester);
        rig.goOffline();
        rig.container
                .read(hostedConnectionStatusProvider(fakeServerId).notifier)
                .state =
            HostedConnectionStatus.unreachable;
        await settleMobile(tester);
        await _wi259OpenSearch(tester);

        await _wi259Type(tester, rig, 'rye');

        final message = shown(find.text(listsSearchOfflineCopy));
        expect(message, findsOneWidget);
        expect(textStyleOf(tester, message).color, OmColors.fg2);
        expect(
          tester.getRect(message).center.dx,
          moreOrLessEquals(390 / 2, epsilon: 1),
        );
        expect(rig.searchRequests, 0);
        expect(_wi259Section('PASSAGES'), findsNothing);
      },
      variant: _ios,
    );

    testWidgets('once the server answers again search runs again', (
      tester,
    ) async {
      final rig = await pumpListsShell(tester);
      rig.goOffline();
      final status = rig.container.read(
        hostedConnectionStatusProvider(fakeServerId).notifier,
      );
      status.state = HostedConnectionStatus.unreachable;
      await settleMobile(tester);
      await _wi259OpenSearch(tester);
      await _wi259Type(tester, rig, 'rye');
      expect(shown(find.text(listsSearchOfflineCopy)), findsOneWidget);

      rig.goOnline();
      status.state = HostedConnectionStatus.connected;
      await settleMobile(tester);
      await _wi259Type(tester, rig, 'ry');

      expect(find.text(listsSearchOfflineCopy), findsNothing);
      expect(_wi259Section('PASSAGES'), findsOneWidget);
      expect(rig.searchRequests, 1);
    }, variant: _ios);
  });

  group('AC13 search at 200 percent', () {
    testWidgets(
      'at text scale 2.0 on 390x844 search with titles and passages lays out without overflow',
      (tester) async {
        final rig = await _wi259Search(tester, textScale: 2.0);

        await _wi259Type(tester, rig, 'rye');

        expect(_wi259Section('PASSAGES'), findsOneWidget);
        expect(shown(find.byKey(listsSearchCancelKey)), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );
  });

  group('AC14 search controls', () {
    testWidgets(
      'Cancel and search rows are at least 44 tall with VoiceOver labels',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await _wi259Search(tester);
        await _wi259Type(tester, rig, 'rye');

        expect(
          tester.getSize(shown(find.byKey(listsSearchCancelKey))).height,
          greaterThanOrEqualTo(44 - 0.5),
        );
        final cancel = listsSemanticsNode(RegExp(r'^Cancel$'));
        expect(
          cancel.getSemanticsData().hasAction(SemanticsAction.tap),
          isTrue,
        );
        final title = shown(find.byKey(listsSearchTitleKey(listsRyeBread)));
        expect(tester.getSize(title).height, greaterThanOrEqualTo(44 - 0.5));
        final row = listsSemanticsNode(RegExp(r'^Rye bread'));
        expect(row.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
        expect(row.rect.height, greaterThanOrEqualTo(44 - 0.5));
        semantics.dispose();
      },
      variant: _ios,
    );
  });
}
