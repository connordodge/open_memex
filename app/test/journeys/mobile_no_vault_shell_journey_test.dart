// #291: never a shell with no vault. A fresh install connects by code, then
// backs out of the vault list without picking a vault. The app must not
// strand the user on an empty Today with no vault chip: with a server saved
// and no vault open (none being restored), the app's root is that server's
// vault list, with no Back, so a vault can still be picked, and the shell
// then shows the vault chip. That root list is never a dead end (ruling
// D23a): its "Servers" button opens the server sheet with no vault open, so
// another saved server's vaults and "Connect another server" stay
// reachable when the listed server can't be.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../support/fake_vault_server.dart';
import '../support/font_fetch_hold.dart';
import '../support/hosted_harness.dart';
import '../support/mobile_connect_rig.dart';
import '../support/mobile_pump.dart';

const _vaultList = Key('mobile-vault-list');
const _vaultBack = Key('mobile-vault-back');
const _shell = Key('mobile-shell');
const _chip = Key('mobile-vault-chip');
const _servers = Key('mobile-vault-servers');
const _sheet = Key('mobile-server-sheet');

/// A second saved server (invented) whose vaults can be listed.
const _officeId = 'srv-office';
const _officeUrl = 'http://office.local:7878';
const _officeVault = 'team';

/// The vault the journey picks after backing out (served by the fake).
const _picked = 'recipes';

/// Drives the #291 journey by stable Keys.
class _NoVaultShellRobot {
  _NoVaultShellRobot(this.tester, this.rig);

  final WidgetTester tester;
  final Wi252Rig rig;

  Finder _shown(Key key) => find.byKey(key).hitTestable();

  Future<void> tapKey(Key key) async {
    expect(_shown(key), findsOneWidget, reason: '$key');
    await tester.tap(_shown(key));
    await settleMobile(tester);
  }

  Future<void> scanCode() async {
    await tapKey(const Key('mobile-first-scan'));
    rig.scanner.detect(wi252Code());
    await settleMobile(tester);
  }

  Future<void> backFromVaultList() => tapKey(_vaultBack);

  Future<void> cancelScan() => tapKey(const Key('mobile-scan-cancel'));

  Future<void> pickVault(String name) => tapKey(Key('mobile-vault-row-$name'));

  void expectVaultListWithoutBack() {
    expect(_shown(_vaultList), findsOneWidget, reason: 'the vault list shows');
    expect(find.byKey(_vaultBack), findsNothing, reason: 'no way back to it');
    expect(_shown(_shell), findsNothing, reason: 'never a vault-less shell');
  }

  Future<void> openServers() async {
    await tapKey(_servers);
    expect(_shown(_sheet), findsOneWidget, reason: 'the server sheet');
  }

  void expectShellWithChip(String vault) {
    expect(_shown(_shell), findsOneWidget);
    expect(
      find.descendant(of: _shown(_chip), matching: find.text(vault)),
      findsOneWidget,
      reason: 'the chip reaches the server sheet',
    );
  }
}

void main() {
  holdFontFetches();

  testWidgets(
    'connect then back out of the vault list then a vault can still be picked and the shell shows the vault chip',
    (tester) async {
      final rig = await pumpWi252App(tester);
      serveFixtureVaultAs(rig.server, _picked);
      final r = _NoVaultShellRobot(tester, rig);

      // Connect by code: the server is saved and its vault list shows.
      await r.scanCode();
      final saved = rig.mobile.settings.savedServers.single;
      expect(find.byKey(_vaultList).hitTestable(), findsOneWidget);

      // Back out of the list and out of the scanner without picking.
      await r.backFromVaultList();
      expect(find.byKey(const Key('mobile-scan-screen')), findsOneWidget);
      await r.cancelScan();

      // Not an empty shell: the saved server's vault list, no Back.
      expect(rig.read(currentVaultProvider), isNull);
      r.expectVaultListWithoutBack();
      expect(find.text(saved.name), findsOneWidget);

      // A vault can still be picked: the shell opens with its chip.
      await r.pickVault(_picked);
      expect(rig.read(currentVaultProvider), HostedVaultRef(saved.id, _picked));
      r.expectShellWithChip(_picked);
      expect(find.byKey(_vaultList), findsNothing);
    },
    variant: wi252Ios,
  );

  group('ruling D23a: the root vault list is not a dead end', () {
    /// Pumps "nas" (the listed server, unreachable) and "office" (listing
    /// [_officeVault]) saved, with nothing open: the root is nas's list.
    Future<(Wi252Rig, _NoVaultShellRobot)> unreachableRoot(
      WidgetTester tester,
    ) async {
      final nas = mobileServer();
      nas.server.failure = FakeServerFailure.refused;
      final office = mobileServer(
        id: _officeId,
        name: 'office',
        url: _officeUrl,
        vaultName: _officeVault,
      );
      office.server.route(
        'GET',
        '/api/v1/vaults',
        json: {
          'vaults': [
            {'name': _officeVault, 'vault_id': '01M5DK9Z8CWPQGFA893JX9VRZ4'},
          ],
        },
      );
      final rig = await pumpWi252App(
        tester,
        servers: [nas, office],
        // nas was used last, so its list is the root.
        recents: const [mobileHomeRef],
      );
      final r = _NoVaultShellRobot(tester, rig);
      expect(rig.read(currentVaultProvider), isNull);
      r.expectVaultListWithoutBack();
      expect(find.text(nas.name), findsOneWidget, reason: 'nas is listed');
      return (rig, r);
    }

    testWidgets(
      'root list for an unreachable server then Servers then another saved server vault is picked and the shell shows its chip',
      (tester) async {
        final (rig, r) = await unreachableRoot(tester);

        await r.openServers();
        await r.tapKey(Key('mobile-server-vault-$_officeId-$_officeVault'));

        expect(
          rig.read(currentVaultProvider),
          const HostedVaultRef(_officeId, _officeVault),
        );
        expect(find.byKey(_sheet), findsNothing);
        r.expectShellWithChip(_officeVault);
      },
      variant: wi252Ios,
    );

    testWidgets(
      'root list for an unreachable server then Servers then Connect another server reaches Scan and Enter manually',
      (tester) async {
        final (_, r) = await unreachableRoot(tester);

        await r.openServers();
        await r.tapKey(const Key('mobile-server-connect-another'));
        await r.tapKey(const Key('mobile-first-scan'));
        expect(find.byKey(const Key('mobile-scan-screen')), findsOneWidget);

        await r.cancelScan();
        await r.tapKey(const Key('mobile-first-manual'));
        expect(
          find.byKey(const Key('mobile-manual-url')).hitTestable(),
          findsOneWidget,
        );
      },
      variant: wi252Ios,
    );
  });
}
