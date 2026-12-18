// WI #371 (C1, Spec #349 R60, R69, R76, R19, R54, TD8, TD14; pack 371,
// boards P1, P1b, P1c): the phone's sixth tab, Maps. The tab bar and the
// iPad pill draw six items; the Maps root lists the open vault's mind maps
// (`GET /notes?limit=200&role=mind-map`, kept to `role == mind-map` rows)
// under the shared sort control, each row the map icon, its title, `edited
// <when>` and a chevron; with no maps it shows the empty state. The "+" and
// the empty-state button show only while the new-map slot is wired (#373),
// and are disabled while writes are blocked. Notes rows, search rows and
// the editor's link suggestions show the map icon for a map note.
import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/db.dart' show NoteTitle;
import 'package:open_memex_app/src/mobile/editor/link_suggestions.dart';
import 'package:open_memex_app/src/mobile/lists/list_parts.dart';
import 'package:open_memex_app/src/mobile/lists/maps_list.dart';
import 'package:open_memex_app/src/mobile/lists/notes_list.dart';
import 'package:open_memex_app/src/mobile/shell/mobile_tab_bar.dart'
    show MobileTabPill;
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/mobile/note_actions_state.dart';
import 'package:open_memex_app/src/state/palette_passages.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/theme/app_theme.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_lists_rig.dart';
import '../../support/mobile_maps_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The map icon (pack 371, `361.md`: Lucide `network`).
const _wi371MapIcon = LucideIcons.network;

/// The tabs in P1 order with their labels.
const _wi371Tabs = [
  (MobileTab.today, 'Today'),
  (MobileTab.days, 'Days'),
  (MobileTab.topics, 'Topics'),
  (MobileTab.notes, 'Notes'),
  (MobileTab.tags, 'Tags'),
  (MobileTab.maps, 'Maps'),
];

/// Each tab change the selection made, in order.
class _Wi371TabLog extends ProviderObserver {
  final List<MobileTab> changes = [];

  @override
  void didUpdateProvider(
    ProviderBase<Object?> provider,
    Object? previousValue,
    Object? newValue,
    ProviderContainer container,
  ) {
    if (previousValue is MobileSelectionState &&
        newValue is MobileSelectionState &&
        previousValue.tab != newValue.tab) {
      changes.add(newValue.tab);
    }
  }
}

/// The segment of the Maps sort control reading [label].
Finder _wi371Segment(String label) => shown(
  find.descendant(
    of: find.byKey(mapsSortKey),
    matching: find.text(label, findRichText: true),
  ),
);

/// The one Text under [row] whose data is [text].
Finder _wi371TextIn(Finder row, String text) =>
    find.descendant(of: row, matching: find.text(text));

/// The large title [title] (Newsreader 34), not a tab bar label.
Finder _wi371LargeTitle(String title) => find
    .byElementPredicate(
      (e) =>
          e.widget is Text &&
          (e.widget as Text).data == title &&
          find
              .ancestor(
                of: find.byElementPredicate((x) => x == e),
                matching: find.byWidgetPredicate(
                  (w) =>
                      w.key is ValueKey<String> &&
                      (w.key! as ValueKey<String>).value.startsWith(
                        'mobile-tab-',
                      ),
                ),
              )
              .evaluate()
              .isEmpty,
    )
    .hitTestable();

/// The semantics node of the widget [finder] finds (its own or the nearest
/// enclosing one).
SemanticsNode _wi371Node(WidgetTester tester, Finder finder) {
  expect(finder, findsOneWidget);
  return tester.getSemantics(finder);
}

/// A maps rig with every write blocked ("Needs a connection to nas").
List<Override> get _wi371Blocked => [
  mobileWritesBlockedProvider.overrideWithValue(mapsOfflineHint),
];

/// A role mind-map note opens as the phone map (#372), not the read view.
const _wi372MapView = Key('mind-map-view');

void main() {
  holdFontFetches();

  group('AC1 six tabs', () {
    testWidgets(
      'MobileTab ends with maps and the tab bar shows six items Today Days Topics Notes Tags Maps in order with the map icon on Maps',
      (tester) async {
        expect(MobileTab.values, [for (final (tab, _) in _wi371Tabs) tab]);
        await pumpMapsShell(tester, open: false);

        double? lastX;
        double? width;
        for (final (tab, label) in _wi371Tabs) {
          final item = shown(find.byKey(Key('mobile-tab-${tab.name}')));
          expect(item, findsOneWidget, reason: '${tab.name} item shown');
          expect(
            find.descendant(of: item, matching: find.text(label)),
            findsOneWidget,
            reason: '${tab.name} label',
          );
          final rect = tester.getRect(item);
          expect(rect.center.dy, greaterThan(844 - 100), reason: 'bottom');
          if (lastX != null) expect(rect.center.dx, greaterThan(lastX));
          lastX = rect.center.dx;
          width ??= rect.width;
          expect(
            rect.width,
            moreOrLessEquals(width, epsilon: 0.5),
            reason: 'six equal columns',
          );
        }
        final maps = shown(find.byKey(const Key('mobile-tab-maps')));
        expect(
          find.descendant(of: maps, matching: find.byIcon(_wi371MapIcon)),
          findsOneWidget,
          reason: 'the Maps item draws the map icon',
        );
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );

    testWidgets(
      'the Maps tab item is accent when selected and fg2 otherwise with its glyph 22',
      (tester) async {
        final rig = await pumpMapsShell(tester, open: false);
        final maps = find.byKey(const Key('mobile-tab-maps'));
        Icon icon() => tester.widget<Icon>(
          find.descendant(of: maps, matching: find.byIcon(_wi371MapIcon)),
        );
        expect(
          find.descendant(of: maps, matching: find.byIcon(_wi371MapIcon)),
          findsOneWidget,
          reason: 'the Maps item draws the map icon',
        );
        expect(icon().size, 22);
        expect(icon().color, OmColors.fg2);
        expect(
          textStyleOf(
            tester,
            find.descendant(of: maps, matching: find.text('Maps')),
          ).color,
          OmColors.fg2,
        );

        await rig.tapTab(tester, MobileTab.maps);

        expect(icon().color, OmColors.accent);
        expect(
          textStyleOf(
            tester,
            find.descendant(of: maps, matching: find.text('Maps')),
          ).color,
          OmColors.accent,
        );
      },
      variant: _ios,
    );
  });

  group('AC2 iPad pill and 200 percent', () {
    testWidgets(
      'the iPad tab pill shows the same six tabs in order with Maps last labelled Maps',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpMapsShell(tester, size: MobileSize.iPad, open: false);

        final pill = find.byType(MobileTabPill);
        expect(pill, findsOneWidget);
        double? lastX;
        for (final (tab, label) in _wi371Tabs) {
          final item = find.descendant(
            of: pill,
            matching: shown(find.byKey(Key('mobile-tab-${tab.name}'))),
          );
          expect(item, findsOneWidget, reason: '${tab.name} in the pill');
          expect(
            tester.getSemantics(item),
            isSemantics(label: label, isButton: true, hasTapAction: true),
          );
          final x = tester.getRect(item).center.dx;
          if (lastX != null) expect(x, greaterThan(lastX));
          lastX = x;
        }
        expect(
          find.descendant(
            of: find.byKey(const Key('mobile-tab-maps')),
            matching: find.byIcon(_wi371MapIcon),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        semantics.dispose();
      },
      variant: _ios,
    );

    for (final (name, size) in [
      (
        'at text scale 2.0 on the iPhone all six tabs are icons only with VoiceOver labels and none overflows 390',
        MobileSize.iPhone,
      ),
      (
        'at text scale 2.0 on the iPad the pill shows six icon only tabs with VoiceOver labels',
        MobileSize.iPad,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpMapsShell(tester, size: size, textScale: 2.0, open: false);
        final width = size.window.width;

        for (final (tab, label) in _wi371Tabs) {
          final item = shown(find.byKey(Key('mobile-tab-${tab.name}')));
          expect(item, findsOneWidget, reason: tab.name);
          expect(
            find.descendant(of: item, matching: find.text(label)),
            findsNothing,
            reason: '${tab.name} is icon only',
          );
          expect(
            find.descendant(of: item, matching: find.byType(Icon)),
            findsOneWidget,
          );
          expect(
            tester.getSemantics(item),
            isSemantics(label: label, isButton: true, hasTapAction: true),
          );
          final rect = tester.getRect(item);
          expect(rect.left, greaterThanOrEqualTo(-0.5), reason: tab.name);
          expect(rect.right, lessThanOrEqualTo(width + 0.5), reason: tab.name);
        }
        expect(
          find.descendant(
            of: find.byKey(const Key('mobile-tab-maps')),
            matching: find.byIcon(_wi371MapIcon),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull, reason: 'no overflow');
        semantics.dispose();
      }, variant: _ios);
    }
  });

  group('AC3 Maps root', () {
    testWidgets(
      'tapping mobile-tab-maps selects Maps once and shows the Maps root under the large title Maps',
      (tester) async {
        final log = _Wi371TabLog();
        final rig = await pumpMapsShell(tester, open: false, observers: [log]);
        expect(rig.state.tab, MobileTab.today);

        await tapShown(tester, find.byKey(const Key('mobile-tab-maps')));

        expect(rig.state.tab, MobileTab.maps);
        expect(log.changes, [MobileTab.maps], reason: 'one tab change');
        final title = _wi371LargeTitle('Maps');
        expect(title, findsOneWidget, reason: 'the large title Maps');
        final style = textStyleOf(tester, title);
        expect(style.fontFamily, contains('Newsreader'));
        expect(style.fontSize, 34);
        expect(style.color, OmColors.fg0);
        expect(mapsShownRow(mapsLisbon), findsOneWidget);
        expect(
          tester.getRect(mapsShownRow(mapsLisbon)).top,
          greaterThan(tester.getRect(title).bottom),
          reason: 'the list under the title',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'a note opened from the Maps list stays on the Maps stack across tab switches',
      (tester) async {
        final rig = await pumpMapsShell(tester);
        await tapShown(tester, find.byKey(mapsRowKey(mapsGarden)));
        expect(rig.state.stackOf(MobileTab.maps).map((e) => e.noteId), [
          mapsGarden,
        ]);

        await rig.tapTab(tester, MobileTab.notes);
        expect(shown(find.byKey(_wi372MapView)), findsNothing);
        await rig.tapTab(tester, MobileTab.maps);

        expect(rig.state.stackOf(MobileTab.maps).map((e) => e.noteId), [
          mapsGarden,
        ]);
        expect(shown(find.byKey(_wi372MapView)), findsOneWidget);
        await tapShown(tester, find.byKey(mobileNavBackKey));
        expect(mapsShownRow(mapsGarden), findsOneWidget);
        expect(rig.state.stackOf(MobileTab.maps), isEmpty);
      },
      variant: _ios,
    );
  });

  group('AC4 one read per visit', () {
    testWidgets(
      'the first visit to Maps sends one GET notes with role mind-map and limit 200',
      (tester) async {
        final rig = await pumpMapsShell(tester, open: false);
        expect(rig.mapReads, 0, reason: 'nothing before the first visit');

        await rig.tapTab(tester, MobileTab.maps);

        expect(rig.mapReads, 1);
        final uri = rig.mapReadUris.single;
        expect(uri.queryParameters['role'], 'mind-map');
        expect(uri.queryParameters['limit'], '200');
      },
      variant: _ios,
    );

    testWidgets(
      'returning to Maps without a vault revision sends no second read and a revision bump reads once more',
      (tester) async {
        final rig = await pumpMapsShell(tester);
        expect(rig.mapReads, 1);

        await rig.tapTab(tester, MobileTab.days);
        await rig.tapTab(tester, MobileTab.maps);
        expect(rig.mapReads, 1, reason: 'no read without a revision');

        rig.read(vaultRevisionProvider.notifier).state++;
        await settleMobile(tester);

        expect(rig.mapReads, 2, reason: 'one more read after the bump');
      },
      variant: _ios,
    );
  });

  group('AC5 role filter', () {
    testWidgets(
      'an answer with a topic row and a row without role lists only the mind-map rows',
      (tester) async {
        await pumpMapsShell(
          tester,
          maps: [
            mapsRow(
              mapsLisbon,
              'Trip to Lisbon',
              listsNow.subtract(const Duration(hours: 1)),
            ),
            mapsRow(
              mapsTopicNote,
              'Kitchen topic',
              listsNow.subtract(const Duration(hours: 2)),
              role: 'topic',
            ),
            mapsRow(
              mapsRolelessNote,
              'Loose thought',
              listsNow.subtract(const Duration(hours: 3)),
              withRole: false,
            ),
            mapsRow(
              mapsGarden,
              'Garden plan',
              listsNow.subtract(const Duration(days: 9)),
            ),
          ],
        );

        expect(mapsShownRow(mapsLisbon), findsOneWidget);
        expect(mapsShownRow(mapsGarden), findsOneWidget);
        expect(find.byKey(mapsRowKey(mapsTopicNote)), findsNothing);
        expect(find.byKey(mapsRowKey(mapsRolelessNote)), findsNothing);
        expect(find.text('Kitchen topic'), findsNothing);
        expect(find.text('Loose thought'), findsNothing);
      },
      variant: _ios,
    );
  });

  group('AC6 sort', () {
    const apple = '01MC371MAP00000000000APPLE';
    const bana1 = '01MC371MAP00000000000BANA1';
    const bana2 = '01MC371MAP00000000000BANA2';
    const bana3 = '01MC371MAP00000000000BANA3';
    const cherry = '01MC371MAP00000000000CHRRY';
    const date = '01MC371MAP000000000000DATE';
    // The server's order (its own; the list must not re-sort it).
    List<Map<String, Object?>> rows() => [
      mapsRow(
        bana2,
        'banana bread',
        listsNow.subtract(const Duration(days: 3)),
      ),
      mapsRow(date, 'Date ideas', listsNow.subtract(const Duration(hours: 1))),
      mapsRow(
        apple,
        'Apple orchard',
        listsNow.subtract(const Duration(days: 1)),
      ),
      mapsRow(
        bana3,
        'Banana bread',
        listsNow.subtract(const Duration(days: 2)),
      ),
      mapsRow(cherry, 'cherry jam', listsNow.subtract(const Duration(days: 5))),
      mapsRow(
        bana1,
        'BANANA BREAD',
        listsNow.subtract(const Duration(days: 4)),
      ),
    ];
    const ids = [apple, bana1, bana2, bana3, cherry, date];
    const serverOrder = [bana2, date, apple, bana3, cherry, bana1];
    const azOrder = [apple, bana1, bana2, bana3, cherry, date];

    testWidgets('Recently edited shows the maps in the server order', (
      tester,
    ) async {
      await pumpMapsShell(tester, maps: rows());

      expect(_wi371Segment('Recently edited'), findsOneWidget);
      expect(mapsOrder(tester, ids), serverOrder);
    }, variant: _ios);

    testWidgets(
      'A-Z orders the maps by title ignoring case with ties by id and sends no request',
      (tester) async {
        final rig = await pumpMapsShell(tester, maps: rows());
        final reads = rig.requests.length;

        await tapShown(tester, _wi371Segment('A–Z'));

        expect(mapsOrder(tester, ids), azOrder);
        expect(rig.requests.length, reads, reason: 'no request');
        expect(rig.read(mobileMapsSortProvider), MobileNotesSort.az);

        await tapShown(tester, _wi371Segment('Recently edited'));

        expect(mapsOrder(tester, ids), serverOrder);
        expect(rig.requests.length, reads, reason: 'still no request');
      },
      variant: _ios,
    );

    test('the Maps sort resets to Recently edited when the vault changes', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      c.read(currentVaultProvider.notifier).state = const LocalVaultRef(
        '/vaults/My Vault',
      );
      expect(c.read(mobileMapsSortProvider), MobileNotesSort.recentlyEdited);
      c.read(mobileMapsSortProvider.notifier).state = MobileNotesSort.az;
      expect(c.read(mobileMapsSortProvider), MobileNotesSort.az);

      c.read(currentVaultProvider.notifier).state = const LocalVaultRef(
        '/vaults/Work Vault',
      );

      expect(c.read(mobileMapsSortProvider), MobileNotesSort.recentlyEdited);
    });

    test('the Maps sort and the Notes sort are separate', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      c.read(mobileMapsSortProvider.notifier).state = MobileNotesSort.az;
      expect(c.read(mobileNotesSortProvider), MobileNotesSort.recentlyEdited);
    });
  });

  group('AC7 shared sort control', () {
    testWidgets(
      'the Maps sort control has two leaf button segments with the chosen one selected',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpMapsShell(tester);

        final control = shown(find.byKey(mapsSortKey));
        expect(control, findsOneWidget);
        final rect = tester.getRect(control);
        expect(rect.left, moreOrLessEquals(20, epsilon: 0.5));
        expect(rect.width, moreOrLessEquals(350, epsilon: 0.5));
        expect(rect.height, greaterThanOrEqualTo(44 - 0.5));
        expect(_wi371Segment('Recently edited'), findsOneWidget);
        expect(_wi371Segment('A–Z'), findsOneWidget);

        void expectSegments({required bool azSelected}) {
          for (final (label, selected) in [
            ('Recently edited', !azSelected),
            ('A–Z', azSelected),
          ]) {
            final nodes = find.semantics.byLabel(label).evaluate().toList();
            expect(nodes, hasLength(1), reason: label);
            final node = nodes.single;
            expect(node.childrenCount, 0, reason: '$label is a leaf');
            final data = node.getSemanticsData();
            expect(data.label, label);
            expect(data.flagsCollection.isButton, isTrue, reason: label);
            expect(data.hasAction(SemanticsAction.tap), isTrue, reason: label);
            expect(
              data.flagsCollection.isSelected,
              selected ? Tristate.isTrue : isNot(Tristate.isTrue),
              reason: '$label selected: $selected',
            );
            expect(node.rect.height, greaterThanOrEqualTo(44 - 0.5));
          }
        }

        expectSegments(azSelected: false);
        await tapShown(tester, _wi371Segment('A–Z'));
        expectSegments(azSelected: true);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'the Notes and Maps sort controls are the one shared MobileSortControl',
      (tester) async {
        final rig = await pumpMapsShell(tester);
        expect(find.byKey(mapsSortKey), findsOneWidget);
        expect(
          tester.widget(find.byKey(mapsSortKey)),
          isA<MobileSortControl>(),
        );

        await rig.tapTab(tester, MobileTab.notes);

        expect(
          tester.widget(find.byKey(listsNotesSortKey)),
          isA<MobileSortControl>(),
        );
      },
      variant: _ios,
    );

    test('notes_list.dart no longer declares its own sort control', () {
      final source = File('lib/src/mobile/lists/notes_list.dart')
          .readAsStringSync();
      expect(source, isNot(contains('class _SortControl')));
      expect(source, isNot(contains('class _Segment')));
      final maps = File('lib/src/mobile/lists/maps_list.dart')
          .readAsStringSync();
      expect(maps, isNot(contains('class _SortControl')));
      expect(maps, isNot(contains('class _Segment')));
    });
  });

  group('AC8 rows', () {
    testWidgets(
      'each Maps row shows the map icon the title on one ellipsized line and a chevron at the pack sizes',
      (tester) async {
        await pumpMapsShell(tester);

        for (final (id, title, _) in mapsBoard) {
          final row = mapsShownRow(id);
          expect(row, findsOneWidget, reason: title);
          final icons = mapsIconsUnder(tester, row);
          expect(icons.first, _wi371MapIcon, reason: '$title map icon');
          expect(icons, isNot(contains(LucideIcons.fileText)));
          final glyph = find.descendant(
            of: row,
            matching: find.byIcon(_wi371MapIcon),
          );
          final icon = tester.widget<Icon>(glyph);
          expect(icon.size, 18);
          expect(icon.color, OmColors.fg1);
          final rowRect = tester.getRect(row);
          expect(
            tester.getRect(glyph).left - rowRect.left,
            moreOrLessEquals(20, epsilon: 0.5),
            reason: 'glyph at x20',
          );
          expect(rowRect.height, moreOrLessEquals(65, epsilon: 0.5));
          final text = _wi371TextIn(row, title);
          expect(text, findsOneWidget, reason: title);
          final widget = tester.widget<Text>(text);
          expect(widget.maxLines, 1, reason: 'one line (pack 371)');
          expect(widget.overflow, TextOverflow.ellipsis);
          final style = textStyleOf(tester, text);
          expect(style.fontFamily, contains('InterTight'));
          expect(style.fontSize, 17);
          expect(style.color, OmColors.fg0);
          expect(
            tester.getRect(text).left - rowRect.left,
            moreOrLessEquals(50, epsilon: 0.5),
            reason: 'title at x50',
          );
          expect(
            find.descendant(of: row, matching: find.byType(MobileRowChevron)),
            findsOneWidget,
          );
        }
      },
      variant: _ios,
    );

    testWidgets(
      'a long Maps title stays on one line without overflow and the row keeps its height',
      (tester) async {
        const long =
            'A very long mind map title about planning the whole summer '
            'garden with every bed and every seed';
        await pumpMapsShell(
          tester,
          maps: [mapsRow(mapsGarden, long, listsNow)],
        );

        final row = mapsShownRow(mapsGarden);
        expect(row, findsOneWidget);
        expect(tester.getSize(row).height, moreOrLessEquals(65, epsilon: 0.5));
        expect(tester.getRect(row).right, lessThanOrEqualTo(390 + 0.5));
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );

    testWidgets(
      'VoiceOver reads the Maps row title and one tap opens that map once through openFromList',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpMapsShell(tester);

        final node = _wi371Node(tester, find.byKey(mapsRowKey(mapsLaunch)));
        final data = node.getSemanticsData();
        expect(data.label, startsWith('Q1 product launch'));
        expect(data.flagsCollection.isButton, isTrue);
        expect(data.hasAction(SemanticsAction.tap), isTrue);
        expect(node.childrenCount, 0, reason: 'the row is one leaf');

        await tapShown(tester, find.byKey(mapsRowKey(mapsLaunch)));

        expect(rig.state.tab, MobileTab.maps);
        expect(rig.state.stackOf(MobileTab.maps).map((e) => e.noteId), [
          mapsLaunch,
        ]);
        expect(shown(find.byKey(_wi372MapView)), findsOneWidget);
        expect(rig.noteGets(mapsLaunch), 1, reason: 'opened once');
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'at text scale 2.0 the Maps rows and sort control lay out without overflow',
      (tester) async {
        await pumpMapsShell(tester, textScale: 2.0);

        expect(find.byKey(mapsSortKey), findsOneWidget);
        expect(find.byKey(mapsRowKey(mapsLisbon)), findsOneWidget);
        expect(
          tester.getRect(find.byKey(mapsSortKey)).right,
          lessThanOrEqualTo(390 + 0.5),
        );
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );
  });

  group('AC9 meta line', () {
    testWidgets(
      'each Maps row meta line reads edited and its when in JetBrains Mono 11.5 fg2 with no node count',
      (tester) async {
        await pumpMapsShell(tester);

        for (final (id, title, _) in mapsBoard) {
          final row = mapsShownRow(id);
          final meta = _wi371TextIn(row, mapsBoardMeta[id]!);
          expect(meta, findsOneWidget, reason: '$title meta');
          final style = textStyleOf(tester, meta);
          expect(style.fontFamily, contains('JetBrainsMono'));
          expect(style.fontSize, 11.5);
          expect(style.color, OmColors.fg2);
          expect(
            tester.getRect(meta).top,
            greaterThan(tester.getRect(_wi371TextIn(row, title)).top),
            reason: 'the meta line under the title',
          );
          expect(listsTextOf(tester, row), isNot(contains('nodes')));
        }
      },
      variant: _ios,
    );

    final now = DateTime(2026, 11, 30, 9);
    DateTime daysBefore(int days) => DateTime(2026, 11, 30 - days, 9);
    for (final (name, at, updated, expected) in [
      (
        'edited when reads today for an earlier time the same local day',
        now,
        DateTime(2026, 11, 30, 0, 30),
        'today',
      ),
      (
        'edited when reads yesterday for late the previous evening only hours ago',
        now,
        DateTime(2026, 11, 29, 23),
        'yesterday',
      ),
      (
        'edited when reads 2 days ago two calendar days back though under two full days',
        now,
        DateTime(2026, 11, 28, 23, 59),
        '2 days ago',
      ),
      (
        'edited when reads 6 days ago at six days',
        now,
        daysBefore(6),
        '6 days ago',
      ),
      (
        'edited when reads last week at seven days',
        now,
        daysBefore(7),
        'last week',
      ),
      (
        'edited when reads last week at thirteen days',
        now,
        daysBefore(13),
        'last week',
      ),
      (
        'edited when reads 2 weeks ago at fourteen days',
        now,
        daysBefore(14),
        '2 weeks ago',
      ),
      (
        'edited when reads 3 weeks ago at twenty one days',
        now,
        daysBefore(21),
        '3 weeks ago',
      ),
      (
        'edited when reads 8 weeks ago at fifty nine days',
        now,
        daysBefore(59),
        '8 weeks ago',
      ),
      (
        'edited when reads 2 months ago at sixty days',
        now,
        daysBefore(60),
        '2 months ago',
      ),
      (
        'edited when reads 12 months ago at 364 days',
        now,
        daysBefore(364),
        '12 months ago',
      ),
      (
        'edited when reads 2 years ago at 730 days',
        now,
        daysBefore(730),
        '2 years ago',
      ),
      (
        'edited when reads yesterday across a month boundary',
        DateTime(2026, 12, 1, 8),
        DateTime(2026, 11, 30, 22),
        'yesterday',
      ),
      (
        'edited when reads yesterday across a year boundary',
        DateTime(2027, 1, 1, 0, 30),
        DateTime(2026, 12, 31, 23, 50),
        'yesterday',
      ),
      (
        'edited when reads today for a stamp later today after the clock went back',
        now,
        DateTime(2026, 11, 30, 12),
        'today',
      ),
      (
        'edited when reads today for a stamp days ahead after the clock went back',
        now,
        DateTime(2026, 12, 3, 9),
        'today',
      ),
    ]) {
      test(name, () => expect(mobileEditedWhen(at, updated), expected));
    }

    testWidgets(
      'edited when on a Maps row moves on at local midnight while the tab stays open',
      (tester) async {
        final at = DateTime(2026, 11, 30, 23, 30);
        final rig = await pumpMapsShell(
          tester,
          now: at,
          maps: [
            mapsRow(mapsLisbon, 'Trip to Lisbon', DateTime(2026, 11, 30, 20)),
          ],
        );
        final row = mapsShownRow(mapsLisbon);
        expect(_wi371TextIn(row, 'edited today'), findsOneWidget);

        rig.clock.advance(const Duration(hours: 1));
        await settleMobile(tester);

        expect(_wi371TextIn(row, 'edited yesterday'), findsOneWidget);
        expect(_wi371TextIn(row, 'edited today'), findsNothing);
      },
      variant: _ios,
    );

    test('edited when reads one year ago at 365 days', () {
      expect(
        mobileEditedWhen(now, daysBefore(365)),
        matches(RegExp(r'^1 years? ago$')),
      );
    });

    test('edited when flips at each day scale boundary', () {
      // 0|1, 1|2, 6|7, 13|14, 59|60, 364|365: the two sides differ.
      for (final (before, after) in [
        (0, 1),
        (1, 2),
        (6, 7),
        (13, 14),
        (59, 60),
        (364, 365),
      ]) {
        final a = mobileEditedWhen(now, daysBefore(before));
        final b = mobileEditedWhen(now, daysBefore(after));
        expect(a, isNotEmpty, reason: '$before days');
        expect(b, isNot(a), reason: '$before vs $after days');
      }
    });
  });

  group('AC10 empty state', () {
    testWidgets(
      'with no maps the empty state shows the map icon No mind maps yet and its body and no sort control',
      (tester) async {
        await pumpMapsShell(tester, maps: const []);

        final empty = shown(find.byKey(mapsEmptyKey));
        expect(empty, findsOneWidget);
        final glyph = find.descendant(
          of: empty,
          matching: find.byIcon(_wi371MapIcon),
        );
        expect(glyph, findsOneWidget);
        expect(tester.widget<Icon>(glyph).size, 36);
        expect(tester.widget<Icon>(glyph).color, OmColors.fg2);
        final title = _wi371TextIn(empty, mapsEmptyTitle);
        expect(title, findsOneWidget);
        final titleStyle = textStyleOf(tester, title);
        expect(titleStyle.fontSize, 19);
        expect(titleStyle.fontWeight, FontWeight.w600);
        expect(titleStyle.color, OmColors.fg0);
        final body = _wi371TextIn(empty, mapsEmptyBody);
        expect(body, findsOneWidget);
        final bodyStyle = textStyleOf(tester, body);
        expect(bodyStyle.fontSize, 15);
        expect(bodyStyle.color, OmColors.fg1);
        expect(tester.widget<Text>(body).textAlign, TextAlign.center);
        expect(
          tester.getRect(title).center.dx,
          moreOrLessEquals(390 / 2, epsilon: 1),
        );
        expect(
          tester.getRect(glyph).bottom,
          lessThanOrEqualTo(tester.getRect(title).top),
          reason: 'the glyph above the title',
        );
        expect(
          tester.getRect(body).top,
          greaterThanOrEqualTo(tester.getRect(title).bottom - 0.5),
          reason: 'the body under the title',
        );
        expect(find.byKey(mapsSortKey), findsNothing);
        expect(find.text('Recently edited'), findsNothing);
        expect(find.textContaining('Not loaded'), findsNothing);
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );

    testWidgets('an answer of only non map rows shows the empty state', (
      tester,
    ) async {
      await pumpMapsShell(
        tester,
        maps: [
          mapsRow(mapsTopicNote, 'Kitchen topic', listsNow, role: 'topic'),
          mapsRow(mapsRolelessNote, 'Loose thought', listsNow, withRole: false),
        ],
      );

      expect(shown(find.byKey(mapsEmptyKey)), findsOneWidget);
      expect(find.byKey(mapsSortKey), findsNothing);
    }, variant: _ios);
  });

  group('AC11 unwired slot', () {
    // #373 wires the slot in place (TEST-CHANGE): the unwired cases below
    // null it explicitly.
    test('the new map slot is wired by default', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect(c.read(mobileNewMindMapSlotProvider), isNotNull);
    });

    testWidgets(
      'with the new map slot unwired the Maps nav bar has no plus and the empty state has no New mind map button',
      (tester) async {
        await pumpMapsShell(
          tester,
          maps: const [],
          overrides: [mobileNewMindMapSlotProvider.overrideWithValue(null)],
        );

        expect(shown(find.byKey(mapsEmptyKey)), findsOneWidget);
        expect(find.byKey(mapsNewKey), findsNothing);
        expect(
          find.descendant(
            of: shownNavBar(),
            matching: find.byIcon(LucideIcons.plus),
          ),
          findsNothing,
        );
        expect(find.byKey(mapsEmptyNewKey), findsNothing);
        expect(find.text('New mind map'), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'with the new map slot unwired a Maps list with maps has no plus',
      (tester) async {
        await pumpMapsShell(
          tester,
          overrides: [mobileNewMindMapSlotProvider.overrideWithValue(null)],
        );

        expect(mapsShownRow(mapsLisbon), findsOneWidget);
        expect(find.byKey(mapsNewKey), findsNothing);
        expect(shown(find.byKey(listsNotesNewKey)), findsNothing);
      },
      variant: _ios,
    );
  });

  group('AC12 wired slot', () {
    testWidgets(
      'with the slot wired the Maps nav bar plus is 44 by 44 labelled New mind map and one tap calls the slot once',
      (tester) async {
        final semantics = tester.ensureSemantics();
        var calls = 0;
        await pumpMapsShell(tester, onNewMindMap: (_) => calls++);

        final plus = shown(find.byKey(mapsNewKey));
        expect(plus, findsOneWidget);
        expect(
          find.ancestor(of: plus, matching: find.byKey(mobileNavBarKey)),
          findsOneWidget,
          reason: 'in the nav bar',
        );
        final glyph = find.descendant(
          of: plus,
          matching: find.byIcon(LucideIcons.plus),
        );
        expect(glyph, findsOneWidget);
        expect(tester.widget<Icon>(glyph).size, 22);
        expect(tester.widget<Icon>(glyph).color, OmColors.accent);
        final size = tester.getSize(plus);
        expect(size.width, greaterThanOrEqualTo(44 - 0.5));
        expect(size.height, greaterThanOrEqualTo(44 - 0.5));
        final node = _wi371Node(tester, plus);
        expect(
          node,
          isSemantics(
            label: 'New mind map',
            isButton: true,
            hasTapAction: true,
          ),
        );
        expect(node.childrenCount, 0);
        expect(calls, 0);

        await tapShown(tester, find.byKey(mapsNewKey));

        expect(calls, 1);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'with the slot wired the empty state shows New mind map and one tap calls the slot once',
      (tester) async {
        final semantics = tester.ensureSemantics();
        var calls = 0;
        await pumpMapsShell(
          tester,
          maps: const [],
          onNewMindMap: (_) => calls++,
        );

        final button = shown(find.byKey(mapsEmptyNewKey));
        expect(button, findsOneWidget);
        expect(
          find.descendant(of: button, matching: find.text('New mind map')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: button, matching: find.byIcon(LucideIcons.plus)),
          findsOneWidget,
        );
        final size = tester.getSize(button);
        expect(size.width, moreOrLessEquals(342, epsilon: 0.5));
        expect(size.height, moreOrLessEquals(50, epsilon: 0.5));
        expect(
          textStyleOf(
            tester,
            find.descendant(of: button, matching: find.text('New mind map')),
          ).color,
          OmColors.accentFg,
        );
        expect(
          backgroundBehind(
            tester,
            find.descendant(of: button, matching: find.text('New mind map')),
          ),
          OmColors.accent,
          reason: 'the button fill is accent',
        );
        final node = _wi371Node(tester, button);
        expect(
          node,
          isSemantics(
            label: 'New mind map',
            isButton: true,
            hasTapAction: true,
          ),
        );
        expect(node.childrenCount, 0);
        expect(shown(find.byKey(mapsNewKey)), findsOneWidget);

        await tapShown(tester, find.byKey(mapsEmptyNewKey));

        expect(calls, 1);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets('the wired Maps plus shows only on the Maps tab', (
      tester,
    ) async {
      var mapCalls = 0;
      var noteCalls = 0;
      final rig = await pumpMapsShell(
        tester,
        onNewMindMap: (_) => mapCalls++,
        overrides: [
          mobileNewNoteSlotProvider.overrideWithValue((_) => noteCalls++),
        ],
      );
      expect(shown(find.byKey(mapsNewKey)), findsOneWidget);
      expect(shown(find.byKey(listsNotesNewKey)), findsNothing);

      await rig.tapTab(tester, MobileTab.notes);
      expect(shown(find.byKey(mapsNewKey)), findsNothing);
      await tapShown(tester, find.byKey(listsNotesNewKey));
      expect(noteCalls, 1);
      expect(mapCalls, 0, reason: 'the Notes plus is not the Maps one');

      await rig.tapTab(tester, MobileTab.days);
      expect(shown(find.byKey(mapsNewKey)), findsNothing);
    }, variant: _ios);
  });

  group('AC13 writes blocked', () {
    testWidgets(
      'while writes are blocked the Maps plus draws in fg2 a tap calls nothing and VoiceOver reads the hint',
      (tester) async {
        final semantics = tester.ensureSemantics();
        var calls = 0;
        await pumpMapsShell(
          tester,
          onNewMindMap: (_) => calls++,
          overrides: _wi371Blocked,
        );

        final plus = shown(find.byKey(mapsNewKey));
        expect(plus, findsOneWidget);
        expect(
          tester
              .widget<Icon>(
                find.descendant(
                  of: plus,
                  matching: find.byIcon(LucideIcons.plus),
                ),
              )
              .color,
          OmColors.fg2,
        );
        final node = _wi371Node(tester, plus);
        expect(
          node,
          isSemantics(
            label: 'New mind map',
            hint: mapsOfflineHint,
            isButton: true,
            hasEnabledState: true,
            isEnabled: false,
            hasTapAction: false,
          ),
        );
        expect(node.childrenCount, 0, reason: 'a leaf');

        // VoiceOver's double tap reaches the semantics action, not the
        // pointer path; a blocked button must not have one.
        RendererBinding.instance.rootPipelineOwner.semanticsOwner!
            .performAction(node.id, SemanticsAction.tap);
        await settleMobile(tester);
        expect(calls, 0, reason: 'a VoiceOver tap calls nothing');

        await tester.tap(plus);
        await settleMobile(tester);

        expect(calls, 0);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'while writes are blocked the empty state button draws in fg2 a tap calls nothing and VoiceOver reads the hint',
      (tester) async {
        final semantics = tester.ensureSemantics();
        var calls = 0;
        await pumpMapsShell(
          tester,
          maps: const [],
          onNewMindMap: (_) => calls++,
          overrides: _wi371Blocked,
        );

        final button = shown(find.byKey(mapsEmptyNewKey));
        expect(button, findsOneWidget);
        expect(
          textStyleOf(
            tester,
            find.descendant(of: button, matching: find.text('New mind map')),
          ).color,
          OmColors.fg2,
        );
        expect(
          tester
              .widget<Icon>(
                find.descendant(
                  of: button,
                  matching: find.byIcon(LucideIcons.plus),
                ),
              )
              .color,
          OmColors.fg2,
        );
        final node = _wi371Node(tester, button);
        expect(
          node,
          isSemantics(
            label: 'New mind map',
            hint: mapsOfflineHint,
            isButton: true,
            hasEnabledState: true,
            isEnabled: false,
            hasTapAction: false,
          ),
        );
        expect(node.childrenCount, 0, reason: 'a leaf');

        // VoiceOver's double tap reaches the semantics action, not the
        // pointer path; a blocked button must not have one.
        RendererBinding.instance.rootPipelineOwner.semanticsOwner!
            .performAction(node.id, SemanticsAction.tap);
        await settleMobile(tester);
        expect(calls, 0, reason: 'a VoiceOver tap calls nothing');

        await tester.tap(button);
        await settleMobile(tester);

        expect(calls, 0);
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'the Maps plus turns disabled when the server becomes unreachable and enabled when it answers again',
      (tester) async {
        var calls = 0;
        final rig = await pumpMapsShell(tester, onNewMindMap: (_) => calls++);
        Color? ink() => tester
            .widget<Icon>(
              find.descendant(
                of: shown(find.byKey(mapsNewKey)),
                matching: find.byIcon(LucideIcons.plus),
              ),
            )
            .color;
        expect(shown(find.byKey(mapsNewKey)), findsOneWidget);
        expect(ink(), OmColors.accent);

        rig.read(hostedConnectionStatusProvider(fakeServerId).notifier).state =
            HostedConnectionStatus.unreachable;
        await settleMobile(tester);
        expect(rig.read(mobileWritesBlockedProvider), mapsOfflineHint);
        expect(ink(), OmColors.fg2);
        await tester.tap(shown(find.byKey(mapsNewKey)));
        await settleMobile(tester);
        expect(calls, 0);

        rig.read(hostedConnectionStatusProvider(fakeServerId).notifier).state =
            HostedConnectionStatus.connected;
        await settleMobile(tester);
        expect(ink(), OmColors.accent);
        await tapShown(tester, find.byKey(mapsNewKey));
        expect(calls, 1);
      },
      variant: _ios,
    );
  });

  group('AC14 load error', () {
    testWidgets(
      'a failed Maps read shows the Not loaded state and Retry reads again exactly once',
      (tester) async {
        final rig = await pumpMapsShell(tester, error: true);
        expect(shown(find.byKey(listsNotLoadedKey)), findsOneWidget);
        expect(find.byKey(mapsEmptyKey), findsNothing);
        expect(find.byKey(mapsSortKey), findsNothing);
        final reads = rig.mapReads;
        serveMaps(rig.server, mapsBoardRows(listsNow));

        await tapShown(tester, find.byKey(listsRetryKey));

        expect(rig.mapReads, reads + 1, reason: 'one more read');
        expect(mapsShownRow(mapsLisbon), findsOneWidget);
        expect(find.byKey(listsNotLoadedKey), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'after an offline launch Maps shows Not loaded and Retry once online reads once and lists the maps',
      (tester) async {
        final rig = await pumpMapsShell(tester, offline: true);
        expect(shown(find.byKey(listsNotLoadedKey)), findsOneWidget);
        expect(find.textContaining(listsNotLoadedCopy), findsOneWidget);
        final reads = rig.mapReads;
        rig.goOnline();

        await tapShown(tester, find.byKey(listsRetryKey));

        expect(rig.mapReads, reads + 1, reason: 'exactly one more read');
        expect(mapsShownRow(mapsLisbon), findsOneWidget);
      },
      variant: _ios,
    );
  });

  group('AC15 Notes rows', () {
    const daily = listsDayToday;
    const plain = listsSourdough;
    testWidgets(
      'a Notes row of a mind map shows the map icon and daily and plain rows keep fileText',
      (tester) async {
        final rig = await pumpMapsShell(tester, open: false);
        rig.server.route(
          'GET',
          '$listsApi/notes?limit=200',
          json: {
            'notes': [
              mapsRow(mapsLisbon, 'Trip to Lisbon', listsNow),
              mapsRow(daily, '2026-11-30', listsNow, role: 'daily'),
              mapsRow(plain, 'Sourdough starter', listsNow, role: null),
              mapsRow(mapsTopicNote, 'Kitchen topic', listsNow, role: 'topic'),
            ],
          },
        );

        await rig.tapTab(tester, MobileTab.notes);

        for (final (id, icon) in [
          (mapsLisbon, _wi371MapIcon),
          (daily, LucideIcons.fileText),
          (plain, LucideIcons.fileText),
          (mapsTopicNote, LucideIcons.fileText),
        ]) {
          final row = shown(find.byKey(listsNotesRowKey(id)));
          expect(row, findsOneWidget, reason: id);
          expect(mapsIconsUnder(tester, row).first, icon, reason: id);
        }
      },
      variant: _ios,
    );
  });

  group('AC16 search rows', () {
    const plainId = '01MC371NTE00000000000TRAMS';
    testWidgets(
      'search shows the map icon on a map title row and a map passage row while daily keeps calendar and others fileText',
      (tester) async {
        final rig = await pumpMapsShell(tester, open: false);
        final titles = [
          for (final e in listsTitles.entries)
            {'id': e.key, 'title': e.value, 'updated_at': 1, 'role': null},
          {
            'id': mapsLisbon,
            'title': 'Trip to Lisbon',
            'updated_at': listsNow.millisecondsSinceEpoch,
            'role': 'mind-map',
          },
          {
            'id': plainId,
            'title': 'Lisbon tram notes',
            'updated_at': listsNow.millisecondsSinceEpoch,
            'role': null,
          },
        ];
        for (final limit in ['1073741824', '1000']) {
          rig.server.route(
            'GET',
            '$listsApi/titles?limit=$limit',
            json: {'titles': titles},
          );
        }
        Map<String, Object?> hit(
          String id,
          String title,
          String? role,
          String chunk,
        ) => {
          'note_id': id,
          'note_title': title,
          'note_role': role,
          'day': role == 'daily' ? '2026-11-28' : null,
          'chunk_id': chunk,
          'snippet': 'Lisbon in the spring',
          'start_byte': 0,
          'via': null,
          'note_updated_at': listsNow.millisecondsSinceEpoch,
        };
        serveSearch(rig.server, 'lisbon', [
          hit(mapsLisbon, 'Trip to Lisbon', 'mind-map', 'c371-map'),
          hit(plainId, 'Lisbon tram notes', null, 'c371-plain'),
          hit(listsDay1128, '2026-11-28', 'daily', 'c371-day'),
        ]);
        await tapShown(tester, find.byKey(mobileSearchButtonKey));
        await tester.enterText(find.byKey(listsSearchFieldKey), 'lisbon');
        await settleMobile(tester);
        rig.clock.advance(passagesDebounce);
        await settleMobile(tester);

        IconData? iconOf(Key key) {
          final row = find.byKey(key);
          expect(row, findsOneWidget, reason: '$key');
          return mapsIconsUnder(tester, row).first;
        }

        expect(iconOf(listsSearchTitleKey(mapsLisbon)), _wi371MapIcon);
        expect(iconOf(listsSearchTitleKey(plainId)), LucideIcons.fileText);
        expect(
          iconOf(const Key('mobile-search-passage-c371-map')),
          _wi371MapIcon,
        );
        expect(
          iconOf(const Key('mobile-search-passage-c371-plain')),
          LucideIcons.fileText,
        );
        expect(
          iconOf(const Key('mobile-search-passage-c371-day')),
          LucideIcons.calendar,
        );
      },
      variant: _ios,
    );
  });

  group('AC17 link suggestions', () {
    testWidgets(
      'a map note row in the LINK TO NOTE panel shows the map icon and other rows keep fileText',
      (tester) async {
        final matches = [
          NoteTitle(
            id: mapsLisbon,
            title: 'Trip to Lisbon',
            updatedAt: listsNow.millisecondsSinceEpoch,
            role: 'mind-map',
          ),
          NoteTitle(
            id: listsSourdough,
            title: 'Lisbon tram notes',
            updatedAt: listsNow.millisecondsSinceEpoch,
          ),
          NoteTitle(
            id: listsDayToday,
            title: '2026-11-30',
            updatedAt: listsNow.millisecondsSinceEpoch,
            role: 'daily',
          ),
          NoteTitle(
            id: mapsTopicNote,
            title: 'Kitchen topic',
            updatedAt: listsNow.millisecondsSinceEpoch,
            role: 'topic',
          ),
        ];
        await tester.pumpWidget(
          MaterialApp(
            theme: buildOmTheme(),
            home: Scaffold(
              body: LinkSuggestions(
                matches: matches,
                query: 'li',
                onChoose: (_) {},
              ),
            ),
          ),
        );

        for (final (i, icon) in [
          (0, _wi371MapIcon),
          (1, LucideIcons.fileText),
          (2, LucideIcons.fileText),
          (3, LucideIcons.fileText),
        ]) {
          final row = find.byKey(mobileLinkSuggestionKey(i));
          expect(row, findsOneWidget, reason: 'row $i');
          expect(mapsIconsUnder(tester, row), [icon], reason: 'row $i');
        }
      },
      variant: _ios,
    );
  });

  group('AC18 six roots and scroll', () {
    testWidgets('selecting each of the six tabs in turn shows that tab root', (
      tester,
    ) async {
      final rig = await pumpMapsShell(tester, open: false);
      for (final (tab, root) in [
        (MobileTab.today, find.byKey(listsTodayStandInKey)),
        (MobileTab.days, find.byKey(listsDaysRowKey('2026-11-30'))),
        (MobileTab.topics, find.byKey(listsTopicsRowKey(listsKitchen))),
        (MobileTab.notes, find.byKey(listsNotesRowKey(listsSourdough))),
        (MobileTab.tags, find.byKey(listsTagsRowKey('errands'))),
        (MobileTab.maps, find.byKey(mapsRowKey(mapsLisbon))),
      ]) {
        await rig.tapTab(tester, tab);
        expect(rig.state.tab, tab);
        expect(shown(root), findsOneWidget, reason: '${tab.name} root');
      }
      await rig.tapTab(tester, MobileTab.days);
      expect(shown(find.byKey(mapsRowKey(mapsLisbon))), findsNothing);
      expect(tester.takeException(), isNull);
    }, variant: _ios);

    testWidgets(
      'the Maps list keeps its scroll offset across a switch away and back',
      (tester) async {
        String id(int i) =>
            '01MC371MAP0000000000000M${i.toString().padLeft(2, '0')}';
        final rig = await pumpMapsShell(
          tester,
          maps: [
            for (var i = 0; i < 30; i++)
              mapsRow(
                id(i),
                'Map ${i.toString().padLeft(2, '0')}',
                listsNow.subtract(Duration(hours: i)),
              ),
          ],
        );
        expect(mapsShownRow(id(2)), findsOneWidget);
        await tester.drag(mapsShownRow(id(2)), const Offset(0, -420));
        await settleMobile(tester);
        expect(shown(find.byKey(mapsRowKey(id(0)))), findsNothing);
        final row = find.byKey(mapsRowKey(id(12)));
        expect(shown(row), findsOneWidget);
        final top = tester.getRect(row).top;

        await rig.tapTab(tester, MobileTab.notes);
        await rig.tapTab(tester, MobileTab.maps);

        expect(shown(find.byKey(mapsRowKey(id(12)))), findsOneWidget);
        expect(
          tester.getRect(find.byKey(mapsRowKey(id(12)))).top,
          moreOrLessEquals(top, epsilon: 0.5),
          reason: 'the list kept its scroll offset',
        );
        expect(rig.mapReads, 1, reason: 'no second read');
      },
      variant: _ios,
    );
  });

  group('WI 371 verify pins', () {
    test('edited when reads 1 year ago singular at 365 days', () {
      final now = DateTime(2026, 11, 30, 9);
      expect(mobileEditedWhen(now, DateTime(2025, 11, 30, 9)), '1 year ago');
      expect(
        mobileEditedWhen(
          now,
          DateTime(2025, 11, 30, 9).subtract(const Duration(days: 365)),
        ),
        '2 years ago',
      );
    });

    testWidgets(
      'the Maps sort segment chosen is filled surface5 in fg0 and the other is bare in fg1',
      (tester) async {
        await pumpMapsShell(tester);

        final fills = find.descendant(
          of: find.byKey(mapsSortKey),
          matching: find.byWidgetPredicate(
            (w) =>
                w is DecoratedBox &&
                w.decoration is BoxDecoration &&
                (w.decoration as BoxDecoration).color == OmColors.surface5,
          ),
        );

        void expectChosen(String chosen, String other) {
          expect(fills, findsOneWidget, reason: 'one filled segment');
          final fill = tester.getRect(fills);
          final chosenText = _wi371Segment(chosen);
          final otherText = _wi371Segment(other);
          expect(fill.contains(tester.getCenter(chosenText)), isTrue);
          expect(fill.contains(tester.getCenter(otherText)), isFalse);
          expect(textStyleOf(tester, chosenText).color, OmColors.fg0);
          expect(textStyleOf(tester, otherText).color, OmColors.fg1);
        }

        expectChosen('Recently edited', 'A–Z');
        await tapShown(tester, _wi371Segment('A–Z'));
        expectChosen('A–Z', 'Recently edited');
      },
      variant: _ios,
    );

    testWidgets(
      'while writes are blocked the empty state button is filled surface3 not accent',
      (tester) async {
        await pumpMapsShell(
          tester,
          maps: const [],
          onNewMindMap: (_) {},
          overrides: _wi371Blocked,
        );

        expect(
          backgroundBehind(
            tester,
            find.descendant(
              of: shown(find.byKey(mapsEmptyNewKey)),
              matching: find.text('New mind map'),
            ),
          ),
          OmColors.surface3,
        );
      },
      variant: _ios,
    );

    for (final (name, scale, side, glyph) in [
      (
        'while writes are blocked the Maps plus is 44 by 44 with a 22 glyph at normal text',
        1.0,
        44.0,
        22.0,
      ),
      (
        'while writes are blocked the Maps plus is 52 by 52 with a 28 glyph at text scale 2.0',
        2.0,
        52.0,
        28.0,
      ),
    ]) {
      testWidgets(name, (tester) async {
        await pumpMapsShell(
          tester,
          textScale: scale,
          onNewMindMap: (_) {},
          overrides: _wi371Blocked,
        );

        final plus = shown(find.byKey(mapsNewKey));
        expect(plus, findsOneWidget);
        final size = tester.getSize(plus);
        expect(size.width, moreOrLessEquals(side, epsilon: 0.5));
        expect(size.height, moreOrLessEquals(side, epsilon: 0.5));
        expect(
          tester
              .widget<Icon>(
                find.descendant(
                  of: plus,
                  matching: find.byIcon(LucideIcons.plus),
                ),
              )
              .size,
          glyph,
        );
      }, variant: _ios);
    }
  });
}
