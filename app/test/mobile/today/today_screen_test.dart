// WI #261 (B4, Req 39, 39a, D9, Q16; boards A1.1, A1.9): the Today tab.
// Today opens straight into the editor with the caret at the end of the
// person text and the keyboard up, under the "2026-11-30 · TODAY" /
// "Monday, 30 November" header, with only the vault chip and search in its
// nav bar. On a day with no Daily note the first edit creates it through
// the virtual Today path, whose resolution goes to MobileSelection with the
// same `virtual-today:<date>` id and never builds `tabsProvider`. On a
// resume into a new local day the old day's edit is flushed to its note
// first, then Today shows the new day.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_editor_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart'
    show
        mobileNavMoreKey,
        mobileSearchButtonKey,
        mobileVaultChipSlotKey,
        shown,
        shownNavBar;

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _debounce = Duration(milliseconds: 500);

/// The daily note a first edit on [wi261Tomorrow] creates.
const _wi261TomorrowCreated = '01M6B4NEWT0000000000000A04';

/// Records every provider the container builds.
class _Wi261Recorder extends ProviderObserver {
  final List<ProviderBase<Object?>> added = [];

  @override
  void didAddProvider(
    ProviderBase<Object?> provider,
    Object? value,
    ProviderContainer container,
  ) => added.add(provider);
}

/// The text of Today's header (Key `mobile-today-header`).
String _header(WidgetTester tester) =>
    textUnder(tester, find.byKey(mobileTodayHeaderKey));

/// True for a request about [date]'s daily note or any note create.
bool Function(http.Request r) _about(String date) =>
    (r) =>
        r.url.path.contains(date) ||
        (r.method == 'POST' && r.url.path == wi261Path('/notes'));

/// Sends the app to the background, moves the FakeClock to 00:05 on
/// [wi261Tomorrow], and brings the app back.
Future<void> _resumeNextDay(WidgetTester tester, EditorRig rig) async {
  rig.mobile.lifecycle.pause();
  await settleMobile(tester);
  rig.clock.advanceTo(DateTime(2026, 12, 1, 0, 5));
  await settleMobile(tester);
  rig.mobile.lifecycle.resume();
  await settleMobile(tester);
}

void main() {
  holdFontFetches();

  group('AC4 Today opens in the editor', () {
    testWidgets(
      'Today opens in the editor with focus and the caret at the end of the person text',
      (tester) async {
        final rig = await pumpEditorApp(tester);

        expect(shown(find.byKey(mobileTodayScreenKey)), findsOneWidget);
        expect(rig.field, findsOneWidget);
        expect(rig.fieldText(tester), wi261TodayPerson);
        expect(rig.fieldFocused(tester), isTrue);
        expect(
          rig.fieldSelection(tester),
          const TextSelection.collapsed(offset: wi261TodayPerson.length),
        );
        expect(tester.testTextInput.isVisible, isTrue, reason: 'keyboard up');
      },
      variant: _ios,
    );

    testWidgets(
      'the Today header reads the ISO date with TODAY and Monday 30 November on FakeClock 2026-11-30',
      (tester) async {
        final rig = await pumpEditorApp(tester);

        final header = find.byKey(mobileTodayHeaderKey);
        expect(shown(header), findsOneWidget);
        expect(_header(tester), contains('2026-11-30 · TODAY'));
        expect(_header(tester), contains('Monday, 30 November'));
        expect(
          tester.getRect(header).bottom,
          lessThanOrEqualTo(tester.getRect(rig.field).top + 0.5),
          reason: 'the header sits above the field',
        );

        final date = runStyleContaining(tester, header, '2026-11-30');
        expect(date.color, OmColors.fg2);
        expect(date.fontFamily, contains('JetBrainsMono'));
        expect(date.fontSize, 12);
        final today = runStyleContaining(tester, header, 'TODAY');
        expect(today.color, OmColors.accent);
        final title = runStyleContaining(tester, header, 'Monday');
        expect(title.fontFamily, contains('Newsreader'));
        expect(title.fontSize, 30);
        expect(title.color, OmColors.fg0);
      },
      variant: _ios,
    );

    testWidgets(
      'the Today nav bar has the vault chip and search and no More button',
      (tester) async {
        await pumpEditorApp(tester);
        expect(shown(find.byKey(mobileTodayScreenKey)), findsOneWidget);

        final bar = shownNavBar();
        expect(bar, findsOneWidget);
        Finder inBar(Finder f) => find.descendant(of: bar, matching: f);
        expect(inBar(find.byKey(mobileVaultChipSlotKey)), findsOneWidget);
        expect(inBar(find.byKey(mobileSearchButtonKey)), findsOneWidget);
        expect(find.byKey(mobileNavMoreKey), findsNothing);
        expect(find.byIcon(LucideIcons.ellipsis), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'returning to Today from another tab shows Today in the editor again',
      (tester) async {
        final rig = await pumpEditorApp(tester);
        expect(rig.fieldText(tester), wi261TodayPerson);

        final away = rig.selection.selectTab(MobileTab.days);
        await settleMobile(tester);
        await away;
        final back = rig.selection.selectTab(MobileTab.today);
        await settleMobile(tester);
        await back;

        expect(rig.fieldText(tester), wi261TodayPerson);
        final typed = '${wi261TodayPerson}Planted garlic\n';
        await rig.type(tester, typed);
        await rig.advance(tester, _debounce);
        expect(rig.savedBodies(wi261TodayNote), [
          '$typed<!-- memex:topics -->\n[[Garden plan~about]]\n',
        ]);
      },
      variant: _ios,
    );
  });

  group('AC5 virtual Today', () {
    testWidgets(
      'on a day with no Daily note the first edit creates it and the resolved id goes to MobileSelection without building tabsProvider',
      (tester) async {
        final recorder = _Wi261Recorder();
        final rig = await pumpEditorApp(
          tester,
          todayNote: false,
          observers: [recorder],
          setup: (r) => r.serveCreate(
            wi261CreatedNote,
            title: wi261Today,
            body: 'Planted garlic',
          ),
        );
        expect(rig.fieldText(tester), '');
        expect(
          rig.read(selectedNoteIdProvider),
          const VirtualTodayTab(wi261Today).id,
          reason: 'Today holds the virtual-today:<date> id',
        );
        expect(rig.creates, isEmpty, reason: 'nothing is created unedited');

        await rig.type(tester, 'Planted garlic');
        await rig.advance(tester, _debounce);

        expect(rig.creates, [
          {
            'title': wi261Today,
            'role': 'daily',
            'content_md': 'Planted garlic',
          },
        ]);
        expect(rig.read(selectedNoteIdProvider), wi261CreatedNote);
        expect(
          rig.read(editorControllerProvider.notifier).activeNoteId,
          wi261CreatedNote,
        );
        expect(rig.fieldText(tester), 'Planted garlic');
        expect(_header(tester), contains('2026-11-30 · TODAY'));

        rig.serveSave(wi261CreatedNote);
        await rig.type(tester, 'Planted garlic\nand onions');
        await rig.advance(tester, _debounce);
        expect(rig.patches(wi261CreatedNote), hasLength(1));
        expect(rig.creates, hasLength(1), reason: 'one create only');

        expect(
          recorder.added.where((p) => p == tabsProvider),
          isEmpty,
          reason: 'tabsProvider is never built on mobile',
        );
      },
      variant: _ios,
    );
  });

  group('AC9 day rollover', () {
    testWidgets(
      'an unsent edit left on 2026-11-30 is flushed to that note before Today shows 2026-12-01 after resume',
      (tester) async {
        final rig = await pumpEditorApp(tester);
        final typed = '${wi261TodayPerson}Planted garlic\n';
        await rig.type(tester, typed);

        await _resumeNextDay(tester, rig);

        expect(rig.savedBodies(wi261TodayNote), [
          '$typed<!-- memex:topics -->\n[[Garden plan~about]]\n',
        ]);
        final saved = rig.indexWhere(
          (r) =>
              r.method == 'PATCH' &&
              r.url.path == wi261Path('/notes/$wi261TodayNote'),
        );
        final newDay = rig.indexWhere(_about(wi261Tomorrow));
        if (newDay >= 0) {
          expect(saved, lessThan(newDay), reason: 'old day flushed first');
        }
        expect(_header(tester), contains('2026-12-01 · TODAY'));
        expect(_header(tester), contains('Tuesday, 1 December'));
        expect(_header(tester), isNot(contains('2026-11-30')));
        expect(rig.fieldText(tester), '', reason: 'no Daily note yet');

        rig.serveCreate(
          _wi261TomorrowCreated,
          title: wi261Tomorrow,
          body: 'Fresh start',
        );
        await rig.type(tester, 'Fresh start');
        await rig.advance(tester, _debounce);
        expect(rig.creates, [
          {
            'title': wi261Tomorrow,
            'role': 'daily',
            'content_md': 'Fresh start',
          },
        ]);
        expect(rig.patches(wi261TodayNote), hasLength(1));
      },
      variant: _ios,
    );

    testWidgets(
      'a first edit left on a day with no Daily note is created for 2026-11-30 before Today shows 2026-12-01',
      (tester) async {
        final rig = await pumpEditorApp(
          tester,
          todayNote: false,
          setup: (r) => r.serveCreate(
            wi261CreatedNote,
            title: wi261Today,
            body: 'Planted garlic',
          ),
        );
        await rig.type(tester, 'Planted garlic');

        await _resumeNextDay(tester, rig);

        expect(rig.creates, [
          {
            'title': wi261Today,
            'role': 'daily',
            'content_md': 'Planted garlic',
          },
        ]);
        final created = rig.indexWhere(
          (r) => r.method == 'POST' && r.url.path == wi261Path('/notes'),
        );
        final newDay = rig.indexWhere(
          (r) => r.url.path.contains(wi261Tomorrow),
        );
        if (newDay >= 0) {
          expect(created, lessThan(newDay), reason: 'old day created first');
        }
        expect(_header(tester), contains('2026-12-01 · TODAY'));
        expect(_header(tester), contains('Tuesday, 1 December'));
        expect(rig.fieldText(tester), '');
      },
      variant: _ios,
    );

    testWidgets('resuming on the same day keeps the Today note and its text', (
      tester,
    ) async {
      final rig = await pumpEditorApp(tester);
      rig.mobile.lifecycle.pause();
      await settleMobile(tester);
      rig.clock.advance(const Duration(hours: 3));
      await settleMobile(tester);
      rig.mobile.lifecycle.resume();
      await settleMobile(tester);

      expect(_header(tester), contains('2026-11-30 · TODAY'));
      expect(rig.fieldText(tester), wi261TodayPerson);
      expect(rig.indexWhere(_about(wi261Tomorrow)), -1);
      expect(rig.patches(wi261TodayNote), isEmpty, reason: 'nothing to save');
    }, variant: _ios);
  });
}
