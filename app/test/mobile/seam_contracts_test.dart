// WI #249 (A0): contracts the red-mode tests left loose, found reading the
// production diff (verify pass). The links channel answers native calls
// only between the first read of `links` and `dispose`; `deviceWordFor`
// edges; the launch open skips a last vault whose server is not saved and
// one already open; the Mobile app root is a dark MaterialApp without a
// debug banner.
import 'dart:ui' show Display;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/device_word.dart';
import 'package:open_memex_app/src/state/ios_links_channel.dart';
import 'package:open_memex_app/src/state/vault_open_controller.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../support/font_fetch_hold.dart';
import '../support/ios_links_fakes.dart';
import '../support/mobile_pump.dart';

/// A display of [size] physical pixels at [devicePixelRatio].
class _Wi249Display implements Display {
  const _Wi249Display(this.size, this.devicePixelRatio);

  @override
  final Size size;

  @override
  final double devicePixelRatio;

  @override
  int get id => 0;

  @override
  double get refreshRate => 60;
}

class _Wi249OpenCounter extends VaultOpenController {
  _Wi249OpenCounter(super.ref);

  final List<VaultRef> asked = [];

  @override
  Future<VaultOpenOutcome> openVault(VaultRef vault) {
    asked.add(vault);
    return super.openVault(vault);
  }
}

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  holdFontFetches();

  group('links channel handler lifetime', () {
    test('IosLinksChannel answers native link calls only from the first read of links until dispose', () async {
      final channel = IosLinksChannel();
      addTearDown(channel.dispose);

      final before = sendNativeLink('openmemex://connect?server=a');
      await pumpEventQueue();
      expect(before.raw, isNull, reason: 'no handler before links is read');

      final first = channel.links;
      final again = <String>[];
      final sub2 = channel.links.listen(again.add);
      addTearDown(sub2.cancel);
      final got = <String>[];
      final sub = first.listen(got.add);
      addTearDown(sub.cancel);
      final during = sendNativeLink('openmemex://connect?server=b');
      await pumpEventQueue();
      expect(during.raw, isNotNull, reason: 'answered while handling');
      expect(got, ['openmemex://connect?server=b']);
      expect(again, got, reason: 'a second read shares the one stream');

      final unknown = sendNativeLinksCall('somethingElse', 'x');
      await pumpEventQueue();
      expect(unknown.raw, isNull, reason: 'an unknown method is not answered');
      expect(got, hasLength(1));

      var done = false;
      first.listen(null, onDone: () => done = true);
      channel.dispose();
      await pumpEventQueue();
      expect(done, isTrue, reason: 'dispose closes links');
      final after = sendNativeLink('openmemex://connect?server=c');
      await pumpEventQueue();
      expect(after.raw, isNull, reason: 'no handler after dispose');
      expect(got, hasLength(1));
      channel.dispose();
    });

    test(
      'iosLinksChannelProvider disposes its channel with the container',
      () async {
        final container = ProviderContainer();
        final channel = container.read(iosLinksChannelProvider);
        var done = false;
        channel.links.listen(null, onDone: () => done = true);
        container.dispose();
        await pumpEventQueue();
        expect(done, isTrue);
      },
    );
  });

  group('deviceWordFor edges', () {
    test('deviceWordFor reads iPhone for no display and for a zero pixel ratio and splits at 600 points', () {
      expect(deviceWordFor(null), 'iPhone');
      expect(deviceWordFor(const _Wi249Display(Size(2000, 3000), 0)), 'iPhone');
      expect(
        deviceWordFor(const _Wi249Display(Size(2000, 3000), -1)),
        'iPhone',
      );
      expect(deviceWordFor(const _Wi249Display(Size(1199, 2000), 2)), 'iPhone');
      expect(deviceWordFor(const _Wi249Display(Size(1200, 2000), 2)), 'iPad');
      expect(deviceWordFor(const _Wi249Display(Size(2000, 1200), 2)), 'iPad');
      expect(deviceWordFor(const _Wi249Display(Size(2000, 1199), 2)), 'iPhone');
      expect(iPadMinShortestSide, 600);
    });
  });

  group('launch open and root flags', () {
    testWidgets(
      'a saved server other than the last vault server opens nothing',
      (tester) async {
        const other = HostedVaultRef('other', 'home');
        final rig = await pumpMobileApp(
          tester,
          servers: [mobileServer()],
          recents: const [other],
          lastVault: other,
          overrides: [
            vaultOpenControllerProvider.overrideWith(_Wi249OpenCounter.new),
          ],
        );
        final counter =
            rig.read(vaultOpenControllerProvider) as _Wi249OpenCounter;
        expect(counter.asked, isEmpty, reason: 'its server is not saved');
        expect(rig.read(currentVaultProvider), isNull);
        // #291: no vault open and none to restore: the saved server's vault
        // list, never a shell with no vault.
        expect(find.byKey(const Key('mobile-vault-list')), findsOneWidget);
        expect(find.byKey(const Key('mobile-shell')), findsNothing);
        expect(
          rig.router.sent.where((r) => r.url.path != '/api/v1/vaults'),
          isEmpty,
          reason: 'only the vault list is asked for',
        );
      },
      variant: _ios,
    );

    testWidgets(
      'a hosted last vault already open at launch is not opened a second time',
      (tester) async {
        final rig = await pumpMobileApp(
          tester,
          servers: [mobileServer()],
          recents: const [mobileHomeRef],
          lastVault: mobileHomeRef,
          overrides: [
            vaultOpenControllerProvider.overrideWith(_Wi249OpenCounter.new),
            currentVaultProvider.overrideWith((_) => mobileHomeRef),
          ],
        );
        final counter =
            rig.read(vaultOpenControllerProvider) as _Wi249OpenCounter;
        expect(counter.asked, isEmpty);
        expect(rig.read(currentVaultProvider), mobileHomeRef);
      },
      variant: _ios,
    );

    testWidgets(
      'the Mobile app root is one dark MaterialApp titled Open Memex without a debug banner',
      (tester) async {
        await pumpMobileApp(tester);
        final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
        expect(app.themeMode, ThemeMode.dark);
        expect(app.debugShowCheckedModeBanner, isFalse);
        expect(app.title, 'Open Memex');
        expect(app.theme?.brightness, Brightness.dark);
        expect(app.darkTheme?.brightness, Brightness.dark);
      },
      variant: _ios,
    );
  });
}
