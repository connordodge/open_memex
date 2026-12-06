// WI #258 (B1, Spec #248 Req 22, 25, 41, 54-56; boards A1.1, A1.9, A7.1;
// pack 258 "iPhone shell", "Dynamic Type 200%"): the iPhone shell. The
// bottom tab bar (Today · Days · Topics · Notes · Tags · Maps; Maps since
// WI #371, TEST-CHANGE), one push stack per
// tab, back within a tab, a search button in every nav bar, the flush
// before a tab switch or a pop, the theme and type, text scale 2.0, and the
// 44 pt / VoiceOver / contrast floor of the tab bar and search.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/vault_open_controller.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The tab bar's icons (pack 258: sun, calendar, folderTree, fileText,
/// hash; WI #371 pack 371: network for Maps).
const _wi258TabIcons = {
  MobileTab.today: LucideIcons.sun,
  MobileTab.days: LucideIcons.calendar,
  MobileTab.topics: LucideIcons.folderTree,
  MobileTab.notes: LucideIcons.fileText,
  MobileTab.tags: LucideIcons.hash,
  MobileTab.maps: LucideIcons.network,
};

/// The label Text of [tab]'s item.
Finder _wi258Label(MobileTab tab) => find.descendant(
  of: find.byKey(mobileTabKey(tab)),
  matching: find.text(mobileTabLabels[tab]!),
);

/// Every provider a container built.
class _Wi258Recorder extends ProviderObserver {
  final List<ProviderBase<Object?>> added = [];

  @override
  void didAddProvider(
    ProviderBase<Object?> provider,
    Object? value,
    ProviderContainer container,
  ) => added.add(provider);
}

void main() {
  holdFontFetches();

  group('AC1 tab bar', () {
    testWidgets(
      'at 390x844 the tab bar shows Today Days Topics Notes and Tags with their icons in order at the bottom',
      (tester) async {
        await pumpMobileShell(tester);

        expect(find.byKey(mobileShellKey), findsOneWidget);
        double? lastX;
        for (final tab in MobileTab.values) {
          final item = shown(find.byKey(mobileTabKey(tab)));
          expect(item, findsOneWidget, reason: '${tab.name} item shown');
          expect(_wi258Label(tab), findsOneWidget);
          expect(
            find.descendant(
              of: item,
              matching: find.byIcon(_wi258TabIcons[tab]!),
            ),
            findsOneWidget,
            reason: '${tab.name} icon',
          );
          final rect = tester.getRect(item);
          expect(
            rect.center.dy,
            greaterThan(844 - 100),
            reason: 'at the bottom',
          );
          if (lastX != null) expect(rect.center.dx, greaterThan(lastX));
          lastX = rect.center.dx;
        }
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );

    testWidgets(
      'Today is selected on launch in accent and the other tabs are fg2',
      (tester) async {
        final rig = await pumpMobileShell(tester);

        expect(rig.state.tab, MobileTab.today);
        expect(
          textStyleOf(tester, _wi258Label(MobileTab.today)).color,
          OmColors.accent,
        );
        for (final tab in MobileTab.values.skip(1)) {
          expect(
            textStyleOf(tester, _wi258Label(tab)).color,
            OmColors.fg2,
            reason: '${tab.name} is not selected',
          );
        }
      },
      variant: _ios,
    );

    testWidgets(
      'tapping a tab selects it and a vault open selects Today again',
      (tester) async {
        final rig = await pumpMobileShell(tester);
        rig.fixture
          ..serveVault('work')
          ..serveFixturesAs('work');

        await rig.tapTab(tester, MobileTab.days);
        expect(rig.state.tab, MobileTab.days);
        expect(
          textStyleOf(tester, _wi258Label(MobileTab.days)).color,
          OmColors.accent,
        );
        expect(
          textStyleOf(tester, _wi258Label(MobileTab.today)).color,
          OmColors.fg2,
        );

        await tester.runAsync(
          () => rig
              .read(vaultOpenControllerProvider)
              .openVault(const HostedVaultRef(fakeServerId, 'work')),
        );
        await settleMobile(tester);
        // Today's field takes the focus on the open, and its keyboard row
        // hides the tab bar (#308): the keyboard goes down.
        await unfocusTextField(tester);

        expect(
          rig.read(currentVaultProvider),
          const HostedVaultRef(fakeServerId, 'work'),
        );
        expect(rig.state.tab, MobileTab.today);
        expect(
          textStyleOf(tester, _wi258Label(MobileTab.today)).color,
          OmColors.accent,
        );
        expect(
          textStyleOf(tester, _wi258Label(MobileTab.days)).color,
          OmColors.fg2,
        );
      },
      variant: _ios,
    );
  });

  group('AC2 push stack per tab', () {
    testWidgets(
      'each tab keeps its push stack through the tab bar and back pops within the tab',
      (tester) async {
        final rig = await pumpMobileShell(tester);

        await rig.tapTab(tester, MobileTab.days);
        await rig.open(tester, shellNoteA);
        await rig.open(tester, shellNoteB);
        expect(shown(find.byKey(readStandInKey(shellNoteB))), findsOneWidget);
        expect(shown(find.byKey(readStandInKey(shellNoteA))), findsNothing);

        await rig.tapTab(tester, MobileTab.notes);
        await rig.open(tester, shellNoteC);
        expect(shown(find.byKey(readStandInKey(shellNoteC))), findsOneWidget);
        expect(shown(find.byKey(readStandInKey(shellNoteB))), findsNothing);

        await rig.tapTab(tester, MobileTab.days);
        expect(shown(find.byKey(readStandInKey(shellNoteB))), findsOneWidget);
        expect(shown(find.byKey(readStandInKey(shellNoteC))), findsNothing);

        await tapShown(tester, find.byKey(mobileNavBackKey));
        expect(shown(find.byKey(readStandInKey(shellNoteA))), findsOneWidget);
        expect(shown(find.byKey(readStandInKey(shellNoteB))), findsNothing);
        expect(rig.state.visibleNoteId, shellNoteA);

        await rig.tapTab(tester, MobileTab.notes);
        expect(
          shown(find.byKey(readStandInKey(shellNoteC))),
          findsOneWidget,
          reason: 'back in Days left the Notes stack alone',
        );

        await rig.tapTab(tester, MobileTab.days);
        expect(shown(find.byKey(readStandInKey(shellNoteA))), findsOneWidget);
        await tapShown(tester, find.byKey(mobileNavBackKey));
        expect(shown(find.byKey(readStandInKey(shellNoteA))), findsNothing);
        expect(rig.state.visibleNoteId, isNull, reason: 'Days at its root');
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );
  });

  group('AC3 search in every nav bar', () {
    for (final (name, tab) in [
      (
        'the Today root nav bar has a Search button that opens the search slot',
        MobileTab.today,
      ),
      (
        'the Days root nav bar has a Search button that opens the search slot',
        MobileTab.days,
      ),
      (
        'the Topics root nav bar has a Search button that opens the search slot',
        MobileTab.topics,
      ),
      (
        'the Notes root nav bar has a Search button that opens the search slot',
        MobileTab.notes,
      ),
      (
        'the Tags root nav bar has a Search button that opens the search slot',
        MobileTab.tags,
      ),
      (
        'the Maps root nav bar has a Search button that opens the search slot',
        MobileTab.maps,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await pumpMobileShell(tester);
        final semantics = tester.ensureSemantics();
        await rig.tapTab(tester, tab);

        final search = shown(find.byKey(mobileSearchButtonKey));
        expect(search, findsOneWidget);
        expect(
          tester.getSemantics(search),
          isSemantics(label: 'Search', isButton: true, hasTapAction: true),
        );
        expect(shown(find.byKey(searchStandInKey)), findsNothing);

        await tester.tap(search);
        await settleMobile(tester);
        expect(shown(find.byKey(searchStandInKey)), findsOneWidget);
        semantics.dispose();
      }, variant: _ios);
    }

    testWidgets(
      'the note screen nav bar has a Search button that opens the search slot',
      (tester) async {
        final rig = await pumpMobileShell(tester);
        await rig.tapTab(tester, MobileTab.notes);
        await rig.open(tester, shellNoteA);
        expect(shown(find.byKey(readStandInKey(shellNoteA))), findsOneWidget);

        final search = shown(find.byKey(mobileSearchButtonKey));
        expect(search, findsOneWidget);
        await tester.tap(search);
        await settleMobile(tester);
        expect(shown(find.byKey(searchStandInKey)), findsOneWidget);
      },
      variant: _ios,
    );
  });

  group('AC6 the mobile writer of the selection', () {
    testWidgets(
      'the shell opens notes through MobileSelection which writes selectedNoteIdProvider and never builds tabsProvider',
      (tester) async {
        final recorder = _Wi258Recorder();
        final rig = await pumpMobileShell(tester, observers: [recorder]);

        await rig.tapTab(tester, MobileTab.notes);
        await rig.open(tester, shellNoteA);
        expect(rig.read(selectedNoteIdProvider), shellNoteA);
        await rig.tapTab(tester, MobileTab.days);
        await rig.open(tester, shellNoteB);
        expect(rig.read(selectedNoteIdProvider), shellNoteB);
        await rig.tapTab(tester, MobileTab.notes);
        expect(rig.read(selectedNoteIdProvider), shellNoteA);

        expect(
          recorder.added,
          isNot(contains(tabsProvider)),
          reason: 'the mobile shell never builds tabsProvider',
        );
      },
      variant: _ios,
    );
  });

  group('AC7 flush before the next note loads', () {
    testWidgets(
      'tapping another tab flushes the pending save before the revealed note GET',
      (tester) async {
        final rig = await pumpMobileShell(tester);
        await rig.tapTab(tester, MobileTab.days);
        await rig.open(tester, shellNoteA);
        await rig.tapTab(tester, MobileTab.notes);
        await rig.open(tester, shellNoteB);
        rig.serveSave(shellNoteB);
        rig.typeUnsaved('typed in economy design, not saved yet');
        final mark = rig.requests.length;

        await rig.tapTab(tester, MobileTab.days);

        final save = rig.saveIndex(shellNoteB, from: mark);
        final get = rig.getIndex(shellNoteA, from: mark);
        expect(save, isNot(-1), reason: 'the tab switch sent the save');
        expect(get, isNot(-1), reason: 'the revealed note loaded');
        expect(save, lessThan(get));
        expect(shown(find.byKey(readStandInKey(shellNoteA))), findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets(
      'the back button flushes the pending save before the revealed note GET',
      (tester) async {
        final rig = await pumpMobileShell(tester);
        await rig.tapTab(tester, MobileTab.notes);
        await rig.open(tester, shellNoteA);
        await rig.open(tester, shellNoteB);
        rig.serveSave(shellNoteB);
        rig.typeUnsaved('typed in economy design, not saved yet');
        final mark = rig.requests.length;

        await tapShown(tester, find.byKey(mobileNavBackKey));

        final save = rig.saveIndex(shellNoteB, from: mark);
        final get = rig.getIndex(shellNoteA, from: mark);
        expect(save, isNot(-1), reason: 'the pop sent the save');
        expect(get, isNot(-1), reason: 'the revealed note loaded');
        expect(save, lessThan(get));
      },
      variant: _ios,
    );
  });

  group('AC8 only the visible note loads', () {
    testWidgets(
      'switching tabs through the tab bar loads only the top of the shown stack',
      (tester) async {
        final rig = await pumpMobileShell(tester);
        await rig.tapTab(tester, MobileTab.days);
        await rig.open(tester, shellNoteA);
        await rig.open(tester, shellNoteB);
        await rig.tapTab(tester, MobileTab.notes);
        await rig.open(tester, shellNoteC);
        final gets = rig.noteGets(shellNoteB);
        expect(gets, 1, reason: 'B loaded when it was pushed');

        await rig.tapTab(tester, MobileTab.tags);
        expect(rig.noteGets(shellNoteB), gets, reason: 'Days is not shown');

        await rig.tapTab(tester, MobileTab.days);
        expect(rig.noteGets(shellNoteA), 1, reason: 'A stays covered by B');
        expect(shown(find.byKey(readStandInKey(shellNoteB))), findsOneWidget);
      },
      variant: _ios,
    );
  });

  group('AC12 theme and type', () {
    testWidgets(
      'the mobile theme is dark only and built from OmColors with Inter Tight 17 body text',
      (tester) async {
        final rig = await pumpMobileShell(tester);
        final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
        expect(app.themeMode, ThemeMode.dark);
        expect(app.theme!.brightness, Brightness.dark);
        expect(app.darkTheme!.brightness, Brightness.dark);

        await rig.tapTab(tester, MobileTab.notes);
        await rig.open(tester, shellNoteA);
        final read = shown(find.byKey(readStandInKey(shellNoteA)));
        expect(read, findsOneWidget);
        final theme = Theme.of(tester.element(read));
        expect(theme.brightness, Brightness.dark);
        expect(theme.scaffoldBackgroundColor, OmColors.surface1);
        expect(theme.colorScheme.primary, OmColors.accent);

        final body = DefaultTextStyle.of(tester.element(read)).style;
        expect(body.fontFamily, contains('InterTight'));
        expect(body.fontSize, 17);
        expect(body.color, OmColors.fg0);
      },
      variant: _ios,
    );

    testWidgets(
      'tab labels are Inter Tight 500 11 and the Days large title is Newsreader 500 34',
      (tester) async {
        final rig = await pumpMobileShell(tester);
        for (final tab in MobileTab.values) {
          final style = textStyleOf(tester, _wi258Label(tab));
          expect(style.fontFamily, contains('InterTight'), reason: tab.name);
          expect(style.fontSize, 11, reason: tab.name);
          expect(style.fontWeight, FontWeight.w500, reason: tab.name);
        }

        await rig.tapTab(tester, MobileTab.days);
        final title = find
            .text('Days')
            .hitTestable()
            .evaluate()
            .where(
              (e) => find
                  .ancestor(
                    of: find.byElementPredicate((x) => x == e),
                    matching: find.byKey(mobileTabKey(MobileTab.days)),
                  )
                  .evaluate()
                  .isEmpty,
            );
        expect(title, hasLength(1), reason: 'one large title besides the tab');
        final style = textStyleOf(
          tester,
          find.byElementPredicate((x) => x == title.single),
        );
        expect(style.fontFamily, contains('Newsreader'));
        expect(style.fontSize, 34);
        expect(style.fontWeight, FontWeight.w500);
        expect(style.color, OmColors.fg0);
      },
      variant: _ios,
    );
  });

  group('AC13 text scale 2.0', () {
    for (final (name, scale, iconsOnly) in [
      (
        'at text scale 2.0 on 390x844 the tab bar shows icons only with VoiceOver labels and no overflow',
        2.0,
        true,
      ),
      ('at text scale 1.75 the tab bar already shows icons only', 1.75, true),
      ('at text scale 1.5 the tab bar still shows its labels', 1.5, false),
    ]) {
      testWidgets(name, (tester) async {
        await pumpMobileShell(tester, textScale: scale);
        final semantics = tester.ensureSemantics();

        for (final tab in MobileTab.values) {
          final item = shown(find.byKey(mobileTabKey(tab)));
          expect(item, findsOneWidget, reason: tab.name);
          expect(
            find.descendant(
              of: item,
              matching: find.byIcon(_wi258TabIcons[tab]!),
            ),
            findsOneWidget,
          );
          expect(
            _wi258Label(tab),
            iconsOnly ? findsNothing : findsOneWidget,
            reason: '${tab.name} label at $scale',
          );
          expect(
            tester.getSemantics(item),
            isSemantics(label: mobileTabLabels[tab], hasTapAction: true),
          );
        }
        expect(tester.takeException(), isNull, reason: 'no overflow');
        semantics.dispose();
      }, variant: _ios);
    }

    testWidgets(
      'at text scale 2.0 the Days nav bar keeps search and hides the vault chip',
      (tester) async {
        final rig = await pumpMobileShell(tester, textScale: 2.0);
        await rig.tapTab(tester, MobileTab.days);

        expect(shown(find.byKey(mobileSearchButtonKey)), findsOneWidget);
        expect(shown(find.byKey(mobileVaultChipSlotKey)), findsNothing);
        expect(tester.takeException(), isNull, reason: 'no overflow');
      },
      variant: _ios,
    );
  });

  group('AC14 touch targets labels and contrast', () {
    testWidgets(
      'tab items and the search button are at least 44 by 44 with VoiceOver labels',
      (tester) async {
        await pumpMobileShell(tester);
        final semantics = tester.ensureSemantics();

        for (final tab in MobileTab.values) {
          final item = shown(find.byKey(mobileTabKey(tab)));
          expect(item, findsOneWidget, reason: tab.name);
          final size = tester.getSize(item);
          expect(size.width, greaterThanOrEqualTo(44), reason: tab.name);
          expect(size.height, greaterThanOrEqualTo(44), reason: tab.name);
          expect(
            tester.getSemantics(item),
            isSemantics(
              label: mobileTabLabels[tab],
              isSelected: tab == MobileTab.today,
              hasTapAction: true,
            ),
          );
        }
        final search = shown(find.byKey(mobileSearchButtonKey));
        expect(search, findsOneWidget);
        final size = tester.getSize(search);
        expect(size.width, greaterThanOrEqualTo(44));
        expect(size.height, greaterThanOrEqualTo(44));
        semantics.dispose();
      },
      variant: _ios,
    );

    testWidgets(
      'selected and unselected tab label colours reach 4.5 to 1 against the tab bar',
      (tester) async {
        await pumpMobileShell(tester);
        for (final tab in MobileTab.values) {
          final label = _wi258Label(tab);
          expect(label, findsOneWidget, reason: tab.name);
          final ink = textStyleOf(tester, label).color!;
          final ratio = contrastRatio(ink, backgroundBehind(tester, label));
          expect(ratio, greaterThanOrEqualTo(4.5), reason: tab.name);
        }
      },
      variant: _ios,
    );
  });
}
