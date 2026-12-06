// WI #259 (B2, Spec #248 Req 46a, 46, 54-56; pack 259 "Not loaded"): the
// lists while the server is unreachable. A list that could never load
// (the state an offline cold launch leaves) shows "Not loaded — nas isn't
// reachable" with "Retry", which re-probes the server once; when the
// server answers, the list loads. A list loaded earlier stays as it is
// under B1's unreachable banner.
//
// Each never-loaded test launches the app with the server refusing every
// connection, so the real offline cold launch (A5 #254, the launch open's
// fallback to `openHostedVaultOffline`) opens the vault and no list ever
// loaded.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_lists_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// A row each list shows once loaded.
Finder _wi259Loaded(MobileTab tab) => shown(
  find.byKey(switch (tab) {
    MobileTab.days => listsDaysRowKey('2026-11-29'),
    MobileTab.topics => listsTopicsRowKey(listsKitchen),
    MobileTab.notes => listsNotesRowKey(listsVaultGuide),
    MobileTab.tags => listsTagsRowKey('errands'),
    MobileTab.today => throw ArgumentError('Today has no list'),
    // WI #371 (TEST-CHANGE): the enum gained maps; its offline states are
    // in maps_list_test.dart.
    MobileTab.maps => throw ArgumentError('Maps is tested in WI 371'),
  }),
);

/// The shown "Not loaded" message.
Finder _wi259NotLoaded() => shown(find.text(listsNotLoadedCopy));

/// The shown list Retry button.
Finder _wi259Retry() => shown(find.byKey(listsRetryKey));

/// A rig launched while the server is unreachable (the offline cold launch),
/// now on [tab].
Future<ListsRig> _wi259NeverLoaded(WidgetTester tester, MobileTab tab) async {
  final rig = await pumpListsShell(tester, offline: true);
  await rig.tapTab(tester, tab);
  return rig;
}

void main() {
  holdFontFetches();

  group('AC10 Not loaded', () {
    for (final (name, tab) in [
      (
        'Days shows Not loaded nas isnt reachable with Retry when it never loaded',
        MobileTab.days,
      ),
      (
        'Topics shows Not loaded nas isnt reachable with Retry when it never loaded',
        MobileTab.topics,
      ),
      (
        'Notes shows Not loaded nas isnt reachable with Retry when it never loaded',
        MobileTab.notes,
      ),
      (
        'Tags shows Not loaded nas isnt reachable with Retry when it never loaded',
        MobileTab.tags,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await _wi259NeverLoaded(tester, tab);

        expect(
          rig.read(hostedConnectionStatusProvider(fakeServerId)),
          HostedConnectionStatus.unreachable,
        );
        final message = _wi259NotLoaded();
        expect(message, findsOneWidget);
        expect(textStyleOf(tester, message).color, OmColors.fg2);
        expect(
          tester.getRect(message).center.dx,
          moreOrLessEquals(390 / 2, epsilon: 1),
        );
        final retry = _wi259Retry();
        expect(retry, findsOneWidget);
        expect(
          find.descendant(of: retry, matching: find.text('Retry')),
          findsOneWidget,
        );
        expect(
          tester.getRect(retry).top,
          greaterThanOrEqualTo(tester.getRect(message).bottom),
          reason: 'Retry under the message',
        );
        expect(tester.getSize(retry).height, greaterThanOrEqualTo(44 - 0.5));
        expect(_wi259Loaded(tab), findsNothing);
        expect(find.text('No daily notes yet'), findsNothing);
        expect(find.text('No Smart Folders yet'), findsNothing);
        expect(find.text('No notes yet'), findsNothing);
        expect(find.text('No tags yet'), findsNothing);
        expect(tester.takeException(), isNull);
      }, variant: _ios);
    }

    for (final (name, tab) in [
      (
        'Days Retry re-probes once and the list loads when the server answers',
        MobileTab.days,
      ),
      (
        'Topics Retry re-probes once and the list loads when the server answers',
        MobileTab.topics,
      ),
      (
        'Notes Retry re-probes once and the list loads when the server answers',
        MobileTab.notes,
      ),
      (
        'Tags Retry re-probes once and the list loads when the server answers',
        MobileTab.tags,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await _wi259NeverLoaded(tester, tab);
        expect(_wi259NotLoaded(), findsOneWidget);
        final probes = rig.serverProbes;
        rig.goOnline();

        await tapShown(tester, find.byKey(listsRetryKey));

        expect(rig.serverProbes, probes + 1, reason: 'one re-probe');
        expect(_wi259Loaded(tab), findsOneWidget, reason: 'the list loads');
        expect(_wi259NotLoaded(), findsNothing);
        expect(find.byKey(listsRetryKey), findsNothing);
      }, variant: _ios);
    }

    testWidgets(
      'Retry while the server is still unreachable keeps Not loaded',
      (tester) async {
        final rig = await _wi259NeverLoaded(tester, MobileTab.days);
        final probes = rig.serverProbes;

        await tapShown(tester, find.byKey(listsRetryKey));

        expect(rig.serverProbes, probes + 1);
        expect(_wi259NotLoaded(), findsOneWidget);
        expect(_wi259Retry(), findsOneWidget);
      },
      variant: _ios,
    );

    testWidgets('two Retry presses in the same frame start one probe', (
      tester,
    ) async {
      final rig = await _wi259NeverLoaded(tester, MobileTab.notes);
      final probes = rig.serverProbes;
      final retry = _wi259Retry();
      expect(retry, findsOneWidget);
      // The first probe stays in flight while the second press lands.
      rig.goOnline();
      rig.server.hold();

      await tester.tap(retry);
      await tester.tap(retry);
      await settleMobile(tester);

      expect(rig.serverProbes, probes + 1);
      rig.server.release();
      await settleMobile(tester);
      expect(rig.serverProbes, probes + 1);
    }, variant: _ios);

    testWidgets('Retry presses after the probe finished each start a probe', (
      tester,
    ) async {
      final rig = await _wi259NeverLoaded(tester, MobileTab.tags);
      final probes = rig.serverProbes;

      await tapShown(tester, find.byKey(listsRetryKey));
      await tapShown(tester, find.byKey(listsRetryKey));

      expect(rig.serverProbes, probes + 2);
    }, variant: _ios);

    testWidgets(
      'at text scale 2.0 Not loaded and Retry lay out without overflow',
      (tester) async {
        final rig = await pumpListsShell(tester, textScale: 2.0, offline: true);
        await rig.tapTab(tester, MobileTab.days);

        expect(_wi259NotLoaded(), findsOneWidget);
        expect(_wi259Retry(), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: _ios,
    );
  });

  group('AC11 loaded lists stay', () {
    for (final (name, tab) in [
      (
        'a loaded Days list stays visible under the banner when the server becomes unreachable',
        MobileTab.days,
      ),
      (
        'a loaded Topics list stays visible under the banner when the server becomes unreachable',
        MobileTab.topics,
      ),
      (
        'a loaded Notes list stays visible under the banner when the server becomes unreachable',
        MobileTab.notes,
      ),
      (
        'a loaded Tags list stays visible under the banner when the server becomes unreachable',
        MobileTab.tags,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await pumpListsShell(tester);
        await rig.tapTab(tester, tab);
        expect(_wi259Loaded(tab), findsOneWidget);

        rig.goOffline();
        // A resume re-reads the visible screen (B1); the read fails.
        rig.mobile.lifecycle.pause();
        await settleMobile(tester);
        rig.mobile.lifecycle.resume();
        await settleMobile(tester);

        expect(
          rig.read(hostedConnectionStatusProvider(fakeServerId)),
          HostedConnectionStatus.unreachable,
        );
        final banner = shown(find.byKey(mobileBannerUnreachableKey));
        expect(banner, findsOneWidget);
        final row = _wi259Loaded(tab);
        expect(row, findsOneWidget, reason: 'the loaded list stays');
        expect(
          tester.getRect(row).top,
          greaterThanOrEqualTo(tester.getRect(banner).bottom),
          reason: 'under the banner',
        );
        expect(_wi259NotLoaded(), findsNothing);
        expect(tester.takeException(), isNull);
      }, variant: _ios);
    }
  });
}
