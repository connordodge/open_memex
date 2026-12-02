// #291: never a shell with no vault. A fresh install connects by code, then
// backs out of the vault list without picking a vault. The app must not
// strand the user on an empty Today with no vault chip: with a server saved
// and no vault open (none being restored), the app's root is that server's
// vault list, with no Back, so a vault can still be picked, and the shell
// then shows the vault chip.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../support/font_fetch_hold.dart';
import '../support/hosted_harness.dart';
import '../support/mobile_connect_rig.dart';
import '../support/mobile_pump.dart';

const _vaultList = Key('mobile-vault-list');
const _vaultBack = Key('mobile-vault-back');
const _shell = Key('mobile-shell');
const _chip = Key('mobile-vault-chip');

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
}
