// WI #261 (B4, Req 39, 39a, D9, Q16; boards A1.1, A1.9): the Today tab.
// Today opens straight into the editor with the caret at the end of the
// person text and the keyboard up, under the "2026-11-30 · TODAY" /
// "Monday, 30 November" header, with only the vault chip and search in its
// nav bar. On a day with no Daily note the first edit creates it through
// the virtual Today path, whose resolution goes to MobileSelection with the
// same `virtual-today:<date>` id and never builds `tabsProvider`. On a
// resume into a new local day the old day's edit is flushed to its note
// first, then Today shows the new day.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/daily_state.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/fake_clock.dart';
import '../../support/fake_vault_server.dart' show FakeServerFailure;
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

/// A FakeClock whose midnight timer never fires, as on a device that slept
/// through midnight: `after` with a delay of an hour or more is cancelled
/// at once. Everything else (the 500 ms debounce, the poller) runs.
class _LateMidnightClock extends FakeClock {
  _LateMidnightClock(super.start);

  @override
  Timer after(Duration delay, void Function() callback) {
    final timer = super.after(delay, callback);
    if (delay >= const Duration(hours: 1)) timer.cancel();
    return timer;
  }
}

/// What the editor held at the moment Today's note changed.
typedef _AtSwitch = ({String? todayNoteId, SaveStatus status});

/// Records the editor's save status at every change of Today's note: the
/// old day's edit must already be on its way (not dirty) when Today moves
/// to the new day, whatever sent it.
List<_AtSwitch> _watchTodaySwitch(EditorRig rig) {
  final seen = <_AtSwitch>[];
  rig.container.listen(mobileSelectionProvider, (previous, next) {
    if (next.todayNoteId == previous?.todayNoteId) return;
    seen.add((
      todayNoteId: next.todayNoteId,
      status: rig.read(editorControllerProvider).status,
    ));
  });
  return seen;
}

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
        final switches = _watchTodaySwitch(rig);
        final typed = '${wi261TodayPerson}Planted garlic\n';
        await rig.type(tester, typed);

        await _resumeNextDay(tester, rig);

        expect(rig.savedBodies(wi261TodayNote), [
          '$typed<!-- memex:topics -->\n[[Garden plan~about]]\n',
        ]);
        expect(
          rig.indexWhere(
            (r) =>
                r.method == 'PATCH' &&
                r.url.path == wi261Path('/notes/$wi261TodayNote'),
          ),
          isNonNegative,
          reason: 'the old day was saved',
        );
        expect(switches.map((s) => s.todayNoteId), [
          const VirtualTodayTab(wi261Tomorrow).id,
        ]);
        expect(
          switches.single.status,
          isNot(SaveStatus.dirty),
          reason: 'the old day was flushed before Today moved on',
        );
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
        final switches = _watchTodaySwitch(rig);
        await rig.type(tester, 'Planted garlic');

        await _resumeNextDay(tester, rig);

        expect(rig.creates, [
          {
            'title': wi261Today,
            'role': 'daily',
            'content_md': 'Planted garlic',
          },
        ]);
        expect(
          switches.map((s) => s.todayNoteId),
          contains(const VirtualTodayTab(wi261Tomorrow).id),
        );
        final toNewDay = switches.firstWhere(
          (s) => s.todayNoteId == const VirtualTodayTab(wi261Tomorrow).id,
        );
        expect(
          toNewDay.status,
          isNot(SaveStatus.dirty),
          reason: 'the old day was created before Today moved on',
        );
        expect(_header(tester), contains('2026-12-01 · TODAY'));
        expect(_header(tester), contains('Tuesday, 1 December'));
        expect(rig.fieldText(tester), '');
      },
      variant: _ios,
    );

    testWidgets(
      'a midnight that passes in the foreground flushes the unsent edit to the old day before Today shows the new day',
      (tester) async {
        // 23:59:59.8: the 500 ms debounce is due after midnight, so only the
        // rollover can send the edit first.
        final rig = await pumpEditorApp(
          tester,
          clock: FakeClock(DateTime(2026, 11, 30, 23, 59, 59, 800)),
        );
        final switches = _watchTodaySwitch(rig);
        final typed = '${wi261TodayPerson}Planted garlic\n';
        await rig.type(tester, typed);
        expect(rig.status, SaveStatus.dirty);
        expect(rig.patches(wi261TodayNote), isEmpty);

        await rig.advance(tester, const Duration(milliseconds: 250));

        expect(rig.read(todayDateProvider), wi261Tomorrow, reason: 'midnight');
        expect(
          rig.clock.now().isBefore(DateTime(2026, 12, 1, 0, 0, 0, 300)),
          isTrue,
          reason: 'the debounce itself is not yet due',
        );
        expect(rig.savedBodies(wi261TodayNote), [
          '$typed<!-- memex:topics -->\n[[Garden plan~about]]\n',
        ]);
        expect(switches.map((s) => s.todayNoteId), [
          const VirtualTodayTab(wi261Tomorrow).id,
        ]);
        expect(
          switches.single.status,
          SaveStatus.saving,
          reason: 'the old day was on its way when Today moved on',
        );
        expect(_header(tester), contains('2026-12-01 · TODAY'));
        expect(_header(tester), contains('Tuesday, 1 December'));
        expect(rig.fieldText(tester), '');
        expect(rig.patches(wi261TodayNote), hasLength(1), reason: 'once');
      },
      variant: _ios,
    );

    testWidgets(
      'a first edit left at a midnight that passes in the foreground is created for the old day before Today shows the new day',
      (tester) async {
        final rig = await pumpEditorApp(
          tester,
          todayNote: false,
          clock: FakeClock(DateTime(2026, 11, 30, 23, 59, 59, 800)),
          setup: (r) => r.serveCreate(
            wi261CreatedNote,
            title: wi261Today,
            body: 'Planted garlic',
          ),
        );
        final switches = _watchTodaySwitch(rig);
        await rig.type(tester, 'Planted garlic');
        expect(rig.creates, isEmpty);

        await rig.advance(tester, const Duration(milliseconds: 250));

        expect(rig.creates, [
          {
            'title': wi261Today,
            'role': 'daily',
            'content_md': 'Planted garlic',
          },
        ]);
        final toNewDay = switches.firstWhere(
          (s) => s.todayNoteId == const VirtualTodayTab(wi261Tomorrow).id,
        );
        expect(
          toNewDay.status,
          SaveStatus.saving,
          reason: 'the create was on its way when Today moved on',
        );
        expect(_header(tester), contains('2026-12-01 · TODAY'));
        expect(rig.fieldText(tester), '');
      },
      variant: _ios,
    );

    testWidgets(
      'resuming on a new day recomputes Today when the midnight timer never fired',
      (tester) async {
        final rig = await pumpEditorApp(
          tester,
          clock: _LateMidnightClock(DateTime(2026, 11, 30, 9)),
        );
        final switches = _watchTodaySwitch(rig);
        final typed = '${wi261TodayPerson}Planted garlic\n';
        await rig.type(tester, typed);

        rig.mobile.lifecycle.pause();
        await settleMobile(tester);
        rig.clock.advanceTo(DateTime(2026, 12, 1, 0, 5));
        await settleMobile(tester);
        expect(
          rig.read(todayDateProvider),
          wi261Today,
          reason: 'no timer fired: the date is still the old one',
        );
        expect(_header(tester), contains('2026-11-30 · TODAY'));

        rig.mobile.lifecycle.resume();
        await settleMobile(tester);

        expect(rig.read(todayDateProvider), wi261Tomorrow);
        expect(_header(tester), contains('2026-12-01 · TODAY'));
        expect(_header(tester), contains('Tuesday, 1 December'));
        expect(_header(tester), isNot(contains('2026-11-30')));
        expect(rig.fieldText(tester), '', reason: 'no Daily note yet');
        expect(rig.savedBodies(wi261TodayNote), [
          '$typed<!-- memex:topics -->\n[[Garden plan~about]]\n',
        ]);
        expect(switches.map((s) => s.todayNoteId), [
          const VirtualTodayTab(wi261Tomorrow).id,
        ]);
        expect(switches.single.status, isNot(SaveStatus.dirty));

        // The date is armed again: the next midnight is a timer once more.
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
      },
      variant: _ios,
    );

    testWidgets(
      'an inactive app that comes back on the same day does not recompute Today',
      (tester) async {
        final rig = await pumpEditorApp(
          tester,
          clock: _LateMidnightClock(DateTime(2026, 11, 30, 9)),
        );
        final switches = _watchTodaySwitch(rig);
        rig.mobile.lifecycle.inactive();
        await settleMobile(tester);
        rig.clock.advance(const Duration(hours: 3));
        rig.mobile.lifecycle.resume();
        await settleMobile(tester);

        expect(rig.read(todayDateProvider), wi261Today);
        expect(_header(tester), contains('2026-11-30 · TODAY'));
        expect(switches, isEmpty, reason: 'Today stayed on its note');
        expect(rig.fieldText(tester), wi261TodayPerson);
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

  group('D21 Today offline (Req 46a)', () {
    testWidgets('an offline cold launch shows a typeable Today editor', (
      tester,
    ) async {
      final rig = await pumpEditorApp(
        tester,
        todayNote: false,
        setup: (r) => r.server.failure = FakeServerFailure.refused,
      );

      expect(shown(find.byKey(mobileTodayScreenKey)), findsOneWidget);
      expect(rig.field, findsOneWidget, reason: 'the editor shows offline');
      expect(
        rig.read(selectedNoteIdProvider),
        const VirtualTodayTab(wi261Today).id,
        reason: 'Today holds the virtual Today note of the open day',
      );
      expect(
        rig.read(editorControllerProvider.notifier).activeNoteId,
        const VirtualTodayTab(wi261Today).id,
        reason: 'the controller holds the virtual note, so the field is live',
      );
      expect(rig.fieldWidget(tester).readOnly, isFalse);
      expect(_header(tester), contains('2026-11-30 · TODAY'));

      await rig.type(tester, 'Typed offline');
      expect(rig.fieldText(tester), 'Typed offline');
    }, variant: _ios);

    testWidgets('a non-network daily read error still shows the error state', (
      tester,
    ) async {
      final rig = await pumpEditorApp(
        tester,
        todayNote: false,
        setup: (r) => r.server.route(
          'GET',
          wi261Path('/daily-notes'),
          status: 500,
          json: {
            'error': {'code': 'internal', 'message': 'database is locked'},
          },
        ),
      );

      expect(find.byKey(mobileTodayScreenKey), findsOneWidget);
      expect(rig.field, findsNothing, reason: 'no editor on a server error');
      expect(rig.read(selectedNoteIdProvider), isNull);
      expect(rig.read(mobileSelectionProvider).todayNoteId, isNull);
    }, variant: _ios);

    testWidgets(
      'a read that fails offline after Today loaded keeps the real Daily note',
      (tester) async {
        final rig = await pumpEditorApp(tester);
        expect(rig.fieldText(tester), wi261TodayPerson);

        rig.server.failure = FakeServerFailure.refused;
        rig.container.invalidate(dailyNotesAsyncProvider);
        await settleMobile(tester);

        expect(
          rig.read(todayNoteAsyncProvider).error,
          isNotNull,
          reason: 'the refresh failed, the earlier value is kept',
        );
        expect(rig.read(selectedNoteIdProvider), wi261TodayNote);
        expect(rig.fieldText(tester), wi261TodayPerson);
        expect(rig.fieldWidget(tester).readOnly, isFalse);
      },
      variant: _ios,
    );
  });
}
