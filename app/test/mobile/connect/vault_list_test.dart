// WI #252 (A3, Spec #248 Req 8, 15, board A3.4, lead ruling on Back): the
// vault list after a connect. It lists the server's vaults from
// `GET /api/v1/vaults`; tapping one opens it through
// vaultOpenControllerProvider and shows the shell. A vault that is gone or a
// refused schema shows its error and stays on the list, changing nothing.
// Back returns to the scanner after a scan and to Enter manually after a
// manual entry.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_connect_rig.dart';
import '../../support/mobile_pump.dart';

const _footer = 'Create or delete vaults from the desktop app.';
const _schemaText = 'schema version unsupported: db=7, app=5';

/// The info route of the vault "home" on the connect server.
final _homeInfo = '/vaults/${wi252Vaults.first}/api/v1/info';

/// Scans a valid code on a first launch and lands on the vault list.
Future<Wi252Rig> _connected(WidgetTester tester) async {
  final rig = await pumpWi252App(tester);
  await wi252OpenScan(tester);
  await wi252Scan(tester, rig, wi252Code());
  expect(find.byKey(const Key('mobile-vault-list')), findsOneWidget);
  return rig;
}

void main() {
  holdFontFetches();

  group('AC12 vault list', () {
    testWidgets(
      'the vault list shows the server name, its status, the eyebrow, one row per vault and the footer',
      (tester) async {
        final rig = await _connected(tester);

        expect(rig.vaultLists, 1);
        expect(find.text('nas'), findsOneWidget);
        expect(find.text('$wi252Authority · connected'), findsOneWidget);
        expect(find.text('VAULTS ON NAS · 3'), findsOneWidget);
        for (final v in wi252Vaults) {
          final row = find.byKey(Key('mobile-vault-row-$v'));
          expect(row, findsOneWidget, reason: v);
          expect(
            find.descendant(of: row, matching: find.text(v)),
            findsOneWidget,
          );
        }
        expect(find.text(_footer), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('mobile-vault-back')),
            matching: find.text('Back'),
          ),
          findsOneWidget,
        );
      },
      variant: wi252Ios,
    );

    testWidgets(
      'the vault rows follow the server order with the footer under the last row',
      (tester) async {
        await _connected(tester);

        final tops = [
          for (final v in wi252Vaults)
            tester.getRect(find.byKey(Key('mobile-vault-row-$v'))).top,
        ];
        expect(tops[0], lessThan(tops[1]));
        expect(tops[1], lessThan(tops[2]));
        final last = tester.getRect(
          find.byKey(const Key('mobile-vault-row-work')),
        );
        expect(
          tester.getRect(find.text(_footer)).top,
          greaterThanOrEqualTo(last.bottom),
        );
        // Pack 252: rows 56 high (55 plus a 1 px divider).
        expect(last.height, closeTo(56, 1));
        expect(last.height, greaterThanOrEqualTo(44));
      },
      variant: wi252Ios,
    );

    testWidgets(
      'tapping home opens it through the vault open controller and shows the shell',
      (tester) async {
        final rig = await _connected(tester);
        final serverId = rig.mobile.settings.savedServers.single.id;

        await wi252Tap(tester, find.byKey(const Key('mobile-vault-row-home')));

        expect(
          rig.read(currentVaultProvider),
          HostedVaultRef(serverId, 'home'),
        );
        expect(
          rig.mobile.settings.lastVaultRef,
          HostedVaultRef(serverId, 'home'),
        );
        expect(find.byKey(const Key('mobile-shell')), findsOneWidget);
        expect(find.byKey(const Key('mobile-vault-list')), findsNothing);
        expect(find.byKey(const Key('mobile-scan-screen')), findsNothing);
        expect(
          rig.server.requests.where((r) => r.url.path == _homeInfo),
          isNotEmpty,
        );
      },
      variant: wi252Ios,
    );

    testWidgets('two taps on home in the same frame open it once', (
      tester,
    ) async {
      final rig = await _connected(tester);
      final row = find.byKey(const Key('mobile-vault-row-home'));

      await tester.tap(row);
      await tester.tap(row);
      await settleMobile(tester);

      expect(
        rig.server.requests.where((r) => r.url.path == _homeInfo).length,
        1,
      );
      expect(find.byKey(const Key('mobile-shell')), findsOneWidget);
    }, variant: wi252Ios);

    testWidgets('Back on the vault list after a scan returns to the scanner', (
      tester,
    ) async {
      final rig = await _connected(tester);

      await wi252Tap(tester, find.byKey(const Key('mobile-vault-back')));

      expect(find.byKey(const Key('mobile-vault-list')), findsNothing);
      expect(find.byKey(const Key('mobile-scan-screen')), findsOneWidget);
      expect(rig.scanner.active, isTrue);
      expect(rig.read(currentVaultProvider), isNull);
    }, variant: wi252Ios);

    testWidgets(
      'Back on the vault list after a manual entry returns to Enter manually',
      (tester) async {
        await pumpWi252App(tester);
        await wi252OpenManual(tester);
        await wi252Connect(tester);
        expect(find.byKey(const Key('mobile-vault-list')), findsOneWidget);

        await wi252Tap(tester, find.byKey(const Key('mobile-vault-back')));

        expect(find.byKey(const Key('mobile-vault-list')), findsNothing);
        expect(find.byKey(const Key('mobile-manual-url')), findsOneWidget);
        expect(find.byKey(const Key('mobile-scan-screen')), findsNothing);
      },
      variant: wi252Ios,
    );

    testWidgets(
      'the vault list Back and rows are at least 44 points with VoiceOver labels',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _connected(tester);

        final back = find.byKey(const Key('mobile-vault-back'));
        expect(tester.getSize(back).height, greaterThanOrEqualTo(44));
        expect(tester.getSize(back).width, greaterThanOrEqualTo(44));
        expect(
          tester.getSemantics(back),
          isSemantics(label: 'Back', isButton: true, hasTapAction: true),
        );
        final home = find.byKey(const Key('mobile-vault-row-home'));
        expect(tester.getSize(home).height, greaterThanOrEqualTo(44));
        expect(
          tester.getSemantics(home),
          isSemantics(label: 'home', isButton: true, hasTapAction: true),
        );
        semantics.dispose();
      },
      variant: wi252Ios,
    );
  });

  group('AC13 open failures', () {
    testWidgets(
      'picking a vault that is gone shows home is no longer on nas and stays on the list',
      (tester) async {
        final rig = await _connected(tester);
        rig.server.removeVault('home');

        await wi252Tap(tester, find.byKey(const Key('mobile-vault-row-home')));

        expect(find.text('home is no longer on nas'), findsOneWidget);
        expect(find.byKey(const Key('mobile-vault-list')), findsOneWidget);
        expect(find.byKey(const Key('mobile-shell')), findsNothing);
        expect(rig.read(currentVaultProvider), isNull);
        final settings = rig.mobile.settings;
        expect(settings.lastVaultRef, isNull);
        expect(settings.recentRefs.whereType<HostedVaultRef>(), isEmpty);
        expect(settings.savedServers, hasLength(1));
        for (final v in wi252Vaults) {
          expect(find.byKey(Key('mobile-vault-row-$v')), findsOneWidget);
        }
      },
      variant: wi252Ios,
    );

    testWidgets(
      'picking a vault whose schema is refused shows the server text and stays on the list',
      (tester) async {
        final rig = await _connected(tester);
        rig.server.route(
          'GET',
          _homeInfo,
          status: 500,
          json: {
            'error': {'code': 'internal', 'message': _schemaText},
          },
        );

        await wi252Tap(tester, find.byKey(const Key('mobile-vault-row-home')));

        expect(wi252SentenceText(_schemaText), findsOneWidget);
        expect(find.byKey(const Key('mobile-vault-list')), findsOneWidget);
        expect(find.byKey(const Key('mobile-shell')), findsNothing);
        expect(rig.read(currentVaultProvider), isNull);
        expect(rig.mobile.settings.lastVaultRef, isNull);
        expect(rig.mobile.settings.savedServers, hasLength(1));
      },
      variant: wi252Ios,
    );

    testWidgets('after a vault gone error another vault still opens', (
      tester,
    ) async {
      final rig = await _connected(tester);
      rig.server.removeVault('home');
      await wi252Tap(tester, find.byKey(const Key('mobile-vault-row-home')));
      expect(find.text('home is no longer on nas'), findsOneWidget);
      rig.mobile.servers; // the connect server is unsaved in the fixture list
      // The open vault shows the shell (#258), whose revision poll reads this
      // route; unrouted it is a 404 vault-gone and closes the vault.
      rig.server.route(
        'GET',
        '/vaults/work/api/v1/revision',
        json: {'revision': 'r1'},
      );
      // So does the Today root (#261): unrouted, its daily notes read is a
      // 404 vault-gone too.
      rig.server.route(
        'GET',
        '/vaults/work/api/v1/daily-notes',
        json: {'daily_notes': <Object?>[]},
      );
      // Today's field takes the focus on launch, and with it the keyboard
      // row (#308): its accessory bar reads the titles and the tags. The
      // editor Today mounts (#304) also reads the note titles to resolve
      // wikilinks: unrouted, either is a 404 vault-gone as well.
      rig.server
        ..route(
          'GET',
          '/vaults/work/api/v1/titles?limit=1000',
          json: {'titles': <Object?>[]},
        )
        ..route('GET', '/vaults/work/api/v1/tags', json: {'tags': <Object?>[]});
      rig.server.route(
        'GET',
        '/vaults/work/api/v1/info',
        json: {
          'name': 'work',
          'schema_version': 9,
          'vault_id': '01M5DK9Z8CWPQGFA893JX9VRZ4',
        },
      );

      await wi252Tap(tester, find.byKey(const Key('mobile-vault-row-work')));

      final serverId = rig.mobile.settings.savedServers.single.id;
      expect(rig.read(currentVaultProvider), HostedVaultRef(serverId, 'work'));
      expect(find.byKey(const Key('mobile-shell')), findsOneWidget);
    }, variant: wi252Ios);
  });

  group('AC12 list failures (verify round)', () {
    /// Scans a valid code while the server answers the vault list with
    /// [status] and [json].
    Future<Wi252Rig> failingList(
      WidgetTester tester, {
      required int status,
      Object? json,
    }) async {
      final rig = await pumpWi252App(tester);
      rig.server.route('GET', '/api/v1/vaults', status: status, json: json);
      await wi252OpenScan(tester);
      await wi252Scan(tester, rig, wi252Code());
      return rig;
    }

    testWidgets(
      'a vault list the server refuses with 401 says nas did not accept the token and Try again loads it',
      (tester) async {
        final rig = await failingList(
          tester,
          status: 401,
          json: {
            'error': {'code': 'unauthorized', 'message': 'bad token'},
          },
        );

        expect(find.byKey(const Key('mobile-vault-list')), findsOneWidget);
        expect(
          find.text("nas didn't accept this access token"),
          findsOneWidget,
        );
        expect(find.byKey(const Key('mobile-vault-retry')), findsOneWidget);
        expect(find.text('Try again'), findsOneWidget);
        expect(find.byKey(const Key('mobile-vault-row-home')), findsNothing);
        expect(find.text(_footer), findsNothing);
        expect(find.text('VAULTS ON NAS'), findsOneWidget);

        rig.server.route(
          'GET',
          '/api/v1/vaults',
          json: {
            'vaults': [
              {'name': 'home', 'vault_id': '01M5DK9Z8CWPQGFA893JX9VRZ4'},
            ],
          },
        );
        await wi252Tap(tester, find.byKey(const Key('mobile-vault-retry')));

        expect(find.byKey(const Key('mobile-vault-retry')), findsNothing);
        expect(find.byKey(const Key('mobile-vault-row-home')), findsOneWidget);
        expect(find.text('VAULTS ON NAS · 1'), findsOneWidget);
        expect(find.text(_footer), findsOneWidget);
      },
      variant: wi252Ios,
    );

    testWidgets(
      'a vault list that fails with a server error says it cannot list the vaults on nas',
      (tester) async {
        await failingList(
          tester,
          status: 500,
          json: {
            'error': {'code': 'internal', 'message': 'boom'},
          },
        );

        expect(find.text("Can't list the vaults on nas"), findsOneWidget);
        expect(find.byKey(const Key('mobile-vault-retry')), findsOneWidget);
        expect(find.byKey(const Key('mobile-shell')), findsNothing);
      },
      variant: wi252Ios,
    );

    testWidgets('a server with no vaults shows a zero count and the footer', (
      tester,
    ) async {
      final rig = await pumpWi252App(tester);
      rig.server.route('GET', '/api/v1/vaults', json: {'vaults': <Object>[]});
      await wi252OpenScan(tester);
      await wi252Scan(tester, rig, wi252Code());

      expect(find.text('VAULTS ON NAS · 0'), findsOneWidget);
      expect(find.text(_footer), findsOneWidget);
      expect(find.byKey(const Key('mobile-vault-retry')), findsNothing);
    }, variant: wi252Ios);

    testWidgets('a vault list entry without a string name is skipped', (
      tester,
    ) async {
      final rig = await pumpWi252App(tester);
      rig.server.route(
        'GET',
        '/api/v1/vaults',
        json: {
          'vaults': [
            {'name': 'home'},
            {'name': 7},
            'recipes',
          ],
        },
      );
      await wi252OpenScan(tester);
      await wi252Scan(tester, rig, wi252Code());

      expect(find.byKey(const Key('mobile-vault-row-home')), findsOneWidget);
      expect(find.text('VAULTS ON NAS · 1'), findsOneWidget);
    }, variant: wi252Ios);
  });
}
