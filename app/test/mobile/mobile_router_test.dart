// #291: the Mobile app root's launch routing. With a saved server and no
// vault open, and none being restored, the root is the vault list of the
// most recently used saved server (else the first), with no Back: never a
// shell with no vault. A cold launch with a remembered vault goes straight
// to the shell, online and offline (ruling D21), and the vault list is never
// in the tree on the way.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../support/fake_vault_server.dart';
import '../support/font_fetch_hold.dart';
import '../support/mobile_pump.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _vaultList = Key('mobile-vault-list');
const _vaultBack = Key('mobile-vault-back');
const _shell = Key('mobile-shell');
const _chip = Key('mobile-vault-chip');

/// A second saved server (invented).
const _officeId = 'srv-office';
const _officeUrl = 'http://office.local:7878';

/// Lists [vaults] on [server] (`GET /api/v1/vaults`).
void _listVaults(FakeVaultServer server, List<String> vaults) => server.route(
  'GET',
  '/api/v1/vaults',
  json: {
    'vaults': [
      for (final v in vaults)
        {'name': v, 'vault_id': '01M5DK9Z8CWPQGFA893JX9VRZ${v.length}'},
    ],
  },
);

/// Records, after every frame from its creation, whether the vault list was
/// in the tree (onstage or not).
class _ListWatch {
  _ListWatch(WidgetTester tester) {
    tester.binding.addPersistentFrameCallback((_) {
      if (!_on) return;
      if (find.byKey(_vaultList, skipOffstage: false).evaluate().isNotEmpty) {
        seen = true;
      }
    });
    addTearDown(() => _on = false);
  }

  bool _on = true;
  bool seen = false;
}

void _expectShellWithChip(String vault) {
  expect(find.byKey(_shell).hitTestable(), findsOneWidget);
  expect(
    find.descendant(
      of: find.byKey(_chip).hitTestable(),
      matching: find.text(vault),
    ),
    findsOneWidget,
  );
}

void main() {
  holdFontFetches();

  group('#291 saved server with no vault', () {
    testWidgets(
      'a saved server with no vault to restore lands on its vault list without Back, never the shell',
      (tester) async {
        final nas = mobileServer();
        _listVaults(nas.server, const [mobileVaultName]);
        final rig = await pumpMobileApp(tester, servers: [nas]);

        expect(rig.read(currentVaultProvider), isNull);
        expect(find.byKey(_vaultList).hitTestable(), findsOneWidget);
        expect(find.byKey(_vaultBack), findsNothing);
        expect(find.byKey(_shell), findsNothing);
        expect(find.text(nas.name), findsOneWidget);

        await tester.tap(
          find.byKey(const Key('mobile-vault-row-$mobileVaultName')),
        );
        await settleMobile(tester);

        expect(rig.read(currentVaultProvider), mobileHomeRef);
        _expectShellWithChip(mobileVaultName);
        expect(find.byKey(_vaultList), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'with two saved servers the vault list is the most recently used one',
      (tester) async {
        final nas = mobileServer();
        final office = mobileServer(
          id: _officeId,
          name: 'office',
          url: _officeUrl,
        );
        _listVaults(nas.server, const [mobileVaultName]);
        _listVaults(office.server, const [mobileVaultName]);
        await pumpMobileApp(
          tester,
          servers: [nas, office],
          // Recently used, but not the last vault: nothing reopens.
          recents: const [HostedVaultRef(_officeId, mobileVaultName)],
        );

        expect(find.byKey(_vaultList).hitTestable(), findsOneWidget);
        expect(find.text('office'), findsOneWidget);
        expect(find.text(nas.name), findsNothing);
        expect(find.byKey(_shell), findsNothing);
      },
      variant: _ios,
    );

    testWidgets(
      'a remembered vault that fails to open at launch lands on its server vault list',
      (tester) async {
        final nas = mobileServer();
        _listVaults(nas.server, const [mobileVaultName]);
        nas.server.removeVault(mobileVaultName);
        final rig = await pumpMobileApp(
          tester,
          servers: [nas],
          recents: const [mobileHomeRef],
          lastVault: mobileHomeRef,
        );

        expect(rig.read(currentVaultProvider), isNull);
        expect(find.byKey(_vaultList).hitTestable(), findsOneWidget);
        expect(find.byKey(_vaultBack), findsNothing);
        expect(find.byKey(_shell), findsNothing);
      },
      variant: _ios,
    );
  });

  group('#291 cold launch with a remembered vault', () {
    testWidgets(
      'online it goes straight to the shell and the vault list is never shown',
      (tester) async {
        final watch = _ListWatch(tester);
        final nas = mobileServer();
        _listVaults(nas.server, const [mobileVaultName]);
        final rig = await pumpMobileApp(
          tester,
          servers: [nas],
          recents: const [mobileHomeRef],
          lastVault: mobileHomeRef,
        );

        expect(rig.read(currentVaultProvider), mobileHomeRef);
        _expectShellWithChip(mobileVaultName);
        expect(watch.seen, isFalse, reason: 'no vault list flash');
        expect(
          nas.server.requests.where((r) => r.url.path == '/api/v1/vaults'),
          isEmpty,
        );
      },
      variant: _ios,
    );

    testWidgets(
      'offline it opens the vault offline on the shell and the vault list is never shown',
      (tester) async {
        final watch = _ListWatch(tester);
        final nas = mobileServer();
        nas.server.failure = FakeServerFailure.refused;
        final rig = await pumpMobileApp(
          tester,
          servers: [nas],
          recents: const [mobileHomeRef],
          lastVault: mobileHomeRef,
        );

        expect(rig.read(currentVaultProvider), mobileHomeRef);
        _expectShellWithChip(mobileVaultName);
        expect(watch.seen, isFalse, reason: 'no vault list flash');
      },
      variant: _ios,
    );
  });
}
