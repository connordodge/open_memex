// WI #249 (A0, D1, ruling C3): `test/support/mobile_pump.dart`, the one pump
// every mobile widget test uses. It pumps the Mobile app root under
// TargetPlatform.iOS with `appPlatformProvider` ios, FakeVaultServers, a
// FakeClock, a FakeTokenStore and a FakeAppLifecycle, at 390×844, 1180×820
// and 590×820, and `deviceWordProvider` reads the device of each size.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mobile/mobile_app.dart';
import 'package:open_memex_app/src/state/app_lifecycle.dart';
import 'package:open_memex_app/src/state/app_platform.dart';
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/device_word.dart';
import 'package:open_memex_app/src/state/token_store.dart';
import 'package:open_memex_app/src/state/vault_open_controller.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_vault_access.dart';

import '../support/app_lifecycle_fakes.dart';
import '../support/font_fetch_hold.dart';
import '../support/hosted_harness.dart';
import '../support/mobile_pump.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _firstLaunch = Key('mobile-first-launch');
const _shell = Key('mobile-shell');

void main() {
  holdFontFetches();

  group('AC17 and AC18 sizes', () {
    for (final (name, size, window, word) in [
      (
        'mobile_pump pumps the Mobile app root at 390 by 844 under iOS with its fakes and the device word iPhone',
        MobileSize.iPhone,
        const Size(390, 844),
        'iPhone',
      ),
      (
        'mobile_pump pumps the Mobile app root at 1180 by 820 under iOS with its fakes and the device word iPad',
        MobileSize.iPad,
        const Size(1180, 820),
        'iPad',
      ),
      (
        'mobile_pump pumps the Mobile app root at 590 by 820 in Split View under iOS with its fakes and the device word iPad',
        MobileSize.iPadSplit,
        const Size(590, 820),
        'iPad',
      ),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await pumpMobileApp(tester, size: size);

        // The pump's own seams.
        expect(rig.read(appPlatformProvider), AppPlatform.ios);
        expect(rig.read(deviceWordProvider), word);
        expect(size.deviceWord, word);
        expect(size.window, window);
        expect(identical(rig.read(tokenStoreProvider), rig.tokens), isTrue);
        expect(identical(rig.read(clockProvider), rig.clock), isTrue);
        expect(
          identical(rig.read(hostedHttpClientProvider), rig.router),
          isTrue,
        );
        expect(
          rig.read(appLifecycleProvider.notifier),
          isA<FakeAppLifecycle>(),
        );
        expect(rig.read(appLifecycleProvider), AppLifecycleState.resumed);
        expect(rig.settings.savedServers, isEmpty);
        expect(rig.servers, isEmpty);
        expect(find.byType(MobileApp), findsOneWidget);
        final app = MediaQuery.sizeOf(tester.element(find.byType(MobileApp)));
        expect(app.width, closeTo(window.width, 0.01));
        expect(app.height, closeTo(window.height, 0.01));

        // The Mobile app root drawn at that size, under iOS.
        final root = find.byKey(_firstLaunch);
        expect(root, findsOneWidget, reason: 'no saved server: first launch');
        final context = tester.element(root);
        final media = MediaQuery.sizeOf(context);
        expect(media.width, closeTo(window.width, 0.01));
        expect(media.height, closeTo(window.height, 0.01));
        expect(Theme.of(context).platform, TargetPlatform.iOS);
        expect(Theme.of(context).brightness, Brightness.dark);
      }, variant: _ios);
    }
  });

  group('AC17 fakes', () {
    testWidgets(
      'mobile_pump serves a saved server from a FakeVaultServer and drives the app lifecycle through FakeAppLifecycle',
      (tester) async {
        final rig = await pumpMobileApp(
          tester,
          size: MobileSize.iPad,
          servers: [mobileServer()],
          recents: const [mobileHomeRef],
          lastVault: mobileHomeRef,
        );

        expect(find.byKey(_shell), findsOneWidget);
        expect(rig.read(currentVaultProvider), mobileHomeRef);
        expect(rig.servers.single.server.requests, isNotEmpty);
        expect(rig.router.sent, isNotEmpty);
        expect(rig.tokens.calls, contains('read ${rig.servers.single.id}'));
        expect(rig.settings.savedServers.single.url, mobileServerUrl);

        rig.lifecycle.pause();
        expect(rig.read(appLifecycleProvider), AppLifecycleState.paused);
        rig.lifecycle.resume();
        expect(rig.read(appLifecycleProvider), AppLifecycleState.resumed);
        expect(rig.lifecycle.driven, [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]);
      },
      variant: _ios,
    );

    testWidgets(
      'a test overrides deviceWordProvider through mobile_pump overrides',
      (tester) async {
        final rig = await pumpMobileApp(
          tester,
          overrides: [deviceWordProvider.overrideWithValue('iPad')],
        );

        expect(find.byKey(_firstLaunch), findsOneWidget);
        expect(rig.read(deviceWordProvider), 'iPad');
        expect(
          MediaQuery.sizeOf(tester.element(find.byKey(_firstLaunch))).width,
          closeTo(390, 0.01),
        );
      },
      variant: _ios,
    );
  });

  // Not mapped to an AC: the mobile server fixture serves the notes vault.
  test('the mobile server fixture serves the notes vault', () async {
    final h = await hostedContainer(servers: [mobileServer()]);
    final outcome = await h.controller.openVault(mobileHomeRef);
    expect(outcome, isA<VaultOpened>());
    expect(h.first.server.url.toString(), mobileServerUrl);
  });
}
