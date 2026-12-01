// WI #256 (A7, Spec #248 Req 46a, 53, rulings C4, Q14), the sheet's flows the
// AC table's rows leave to the implementation: a switch the server refuses
// shows its message in the sheet and leaves the open vault; a switch to an
// unreachable server opens that vault offline as at launch; the sheet lists
// a server again after its URL was saved; Connect another server's "Vaults"
// back button returns to the sheet.
import 'package:flutter/widgets.dart' show Key;
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_servers_rig.dart';

const _newUrl = 'http://100.77.5.9:7878';
const _backKey = Key('mobile-connect-another-back');
const _errorKey = Key('mobile-server-sheet-error');

void main() {
  holdFontFetches();

  group('a switch that does not open the vault', () {
    testWidgets(
      'a switch the server refuses shows its message in the sheet keeps the open vault and lets the next tap try again',
      (tester) async {
        final rig = await pumpWi256App(tester);
        await wi256OpenSheet(tester);
        // The sheet already listed office; its token is now rejected.
        rig.office.token = 'rotated-token-256';
        expect(find.byKey(_errorKey), findsNothing);

        await wi256Tap(
          tester,
          find.byKey(wi256VaultRowKey(wi256OfficeId, wi256Team)),
        );

        expect(find.byKey(wi256SheetKey), findsOneWidget);
        expect(find.byKey(_errorKey), findsOneWidget);
        expect(rig.read(currentVaultProvider), wi256HomeRef);

        rig.office.token = wi256Token;
        await wi256Tap(
          tester,
          find.byKey(wi256VaultRowKey(wi256OfficeId, wi256Team)),
        );

        expect(find.byKey(wi256SheetKey), findsNothing);
        expect(rig.read(currentVaultProvider), wi256TeamRef);
      },
      variant: wi256Ios,
    );

    testWidgets(
      'a switch to a server that cannot be reached opens the vault offline and closes the sheet',
      (tester) async {
        final rig = await pumpWi256App(tester);
        await wi256OpenSheet(tester);
        rig.office.failure = FakeServerFailure.refused;

        await wi256Tap(
          tester,
          find.byKey(wi256VaultRowKey(wi256OfficeId, wi256Team)),
        );

        expect(find.byKey(wi256SheetKey), findsNothing);
        expect(rig.read(currentVaultProvider), wi256TeamRef);
      },
      variant: wi256Ios,
    );
  });

  group('after a URL save', () {
    testWidgets('the sheet lists the server again from its new URL', (
      tester,
    ) async {
      final rig = await pumpWi256App(tester);
      final fresh = mobileServer(url: _newUrl, vaultName: wi256Home).server
        ..token = wi256Token;
      wi256ServeVaultList(fresh, [wi256Home, wi256Recipes]);
      rig.mobile.router.servers.add(fresh);
      await wi256OpenEditUrl(tester, wi256NasId);
      final before = rig.vaultLists(rig.nas);

      await wi256SaveUrl(tester, _newUrl);

      expect(find.byKey(wi256UrlFieldKey), findsNothing);
      expect(find.byKey(wi256SheetKey), findsOneWidget);
      expect(rig.vaultLists(fresh), 1, reason: 'listed once from the new URL');
      expect(rig.vaultLists(rig.nas), before, reason: 'not from the old URL');
      expect(
        find.byKey(wi256VaultRowKey(wi256NasId, wi256Recipes)),
        findsOneWidget,
      );
      expect(
        find.byKey(wi256VaultRowKey(wi256NasId, wi256Work)),
        findsNothing,
        reason: 'the new URL lists no work vault',
      );
    }, variant: wi256Ios);
  });

  group('Connect another server', () {
    testWidgets(
      'the Vaults back button returns to the sheet and the sheet still works',
      (tester) async {
        final rig = await pumpWi256App(tester);
        await wi256OpenSheet(tester);
        await wi256Tap(tester, find.byKey(wi256ConnectAnotherKey));
        expect(find.text('Enter manually'), findsOneWidget);
        expect(find.byKey(wi256SheetKey), findsNothing);

        await wi256Tap(tester, find.byKey(_backKey));

        expect(find.text('Enter manually'), findsNothing);
        expect(find.byKey(wi256SheetKey), findsOneWidget);
        expect(rig.read(currentVaultProvider), wi256HomeRef);
        await wi256Tap(tester, find.byKey(wi256ConnectAnotherKey));
        expect(
          find.text('Enter manually'),
          findsOneWidget,
          reason: 'the busy guard was released',
        );
      },
      variant: wi256Ios,
    );
  });
}
