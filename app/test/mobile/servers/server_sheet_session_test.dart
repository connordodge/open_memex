// WI #256 fix round 1 (review r1 findings 2-4): a URL edit of the open
// vault's server moves the open vault's session onto the new URL (its
// requests, and the access token they carry, never go to the old one), and
// a removal whose next vault does not open shows that server's vault list
// instead of a shell with no vault and no chip.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/vault_access_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_servers_rig.dart';

/// The URL nas is saved at before the edit.
const _wasUrl = fakeServerUrl;

/// The new URL: nas's Tailscale address.
const _newUrl = wi256NasUrl;

/// The requests [server] got from [mark] on, as `METHOD path`.
List<String> _since(FakeVaultServer server, int mark) => [
  for (final r in server.requests.skip(mark)) '${r.method} ${r.url.path}',
];

void main() {
  holdFontFetches();

  testWidgets(
    'after a URL edit of the open vault server the open vault sends its requests to the new URL only',
    (tester) async {
      final nas = wi256Nas(url: _wasUrl);
      final rig = await pumpWi256App(tester, servers: [nas, wi256Office()]);
      final fresh = mobileServer(url: _newUrl, vaultName: wi256Home).server
        ..token = wi256Token;
      rig.mobile.router.servers.add(fresh);
      await wi256OpenEditUrl(tester, wi256NasId);
      await wi256SaveUrl(tester, _newUrl);
      expect(rig.read(currentVaultProvider), wi256HomeRef);

      final oldMark = nas.server.requests.length;
      final newMark = fresh.requests.length;
      final listed = rig.read(vaultAccessProvider)!.notes.listNotes();
      await wi256Settle(tester);
      await listed;

      expect(
        _since(fresh, newMark),
        contains('GET /vaults/$wi256Home/api/v1/notes'),
      );
      expect(_since(nas.server, oldMark), isEmpty);
    },
    variant: wi256Ios,
  );

  testWidgets(
    'removing nas when the most recent office vault does not open shows the office vault list',
    (tester) async {
      final office = wi256Office();
      final rig = await pumpWi256App(tester, servers: [wi256Nas(), office]);
      // The office server no longer accepts the stored token: team's open
      // is refused (not unreachable).
      office.server.token = 'another-office-token';
      await wi256OpenRemove(tester, wi256NasId);

      await wi256Tap(tester, find.byKey(wi256ConfirmRemoveKey));
      await wi256Settle(tester);

      expect(rig.read(currentVaultProvider), isNull);
      expect(
        find.byKey(const Key('mobile-vault-list')).hitTestable(),
        findsOneWidget,
      );
    },
    variant: wi256Ios,
  );
}
