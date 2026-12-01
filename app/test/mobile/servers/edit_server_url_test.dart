// WI #256 (A7, Spec #248 Req 17, 53, ruling D14, board A4.7, pack 256):
// "Edit server URL". The screen shows the saved URL in the field and "Was
// <the URL saved before the edit>". Save probes the new URL with the
// server's stored token through A3's `probeAndUpdateUrl`; only a connected
// probe saves, and then only the URL (`updateServer(id, url:)`): the id,
// name and token stay. A URL saved as another server is refused with the
// desktop's "already saved as" copy and no probe; a failed probe shows A3's
// outcome copy and saves nothing.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/settings.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_servers_rig.dart';

/// The URL "nas" is saved at before the edit (pack 256: "Was" shows it).
const _wasUrl = fakeServerUrl;

/// The new URL the tests type: nas's Tailscale address.
const _newUrl = wi256NasUrl;

/// Pumps nas saved at [_wasUrl] and office, with a fake at [_newUrl] that
/// accepts [token] (nas's stored token by default) when [serveNew].
Future<(Wi256Rig, FakeVaultServer?)> _pump(
  WidgetTester tester, {
  bool serveNew = true,
  String token = wi256Token,
}) async {
  final rig = await pumpWi256App(
    tester,
    servers: [
      wi256Nas(url: _wasUrl),
      wi256Office(),
    ],
  );
  FakeVaultServer? fresh;
  if (serveNew) {
    fresh = mobileServer(url: _newUrl, vaultName: wi256Home).server
      ..token = token;
    rig.mobile.router.servers.add(fresh);
  }
  return (rig, fresh);
}

SavedServer _nas(Wi256Rig rig) =>
    rig.mobile.settings.savedServers.firstWhere((s) => s.id == wi256NasId);

/// The `GET /api/v1/info` probes [server] got.
int _probes(FakeVaultServer server) => server.requests
    .where((r) => r.method == 'GET' && r.url.path == '/api/v1/info')
    .length;

void main() {
  holdFontFetches();

  group('AC7 the edit screen', () {
    testWidgets(
      'Edit server URL opens Vaults back nas Save Server URL prefilled the Tailscale hint and Was with the saved URL',
      (tester) async {
        await _pump(tester);
        await wi256OpenEditUrl(tester, wi256NasId);

        expect(find.text('Vaults').hitTestable(), findsOneWidget);
        expect(find.text(wi256NasName).hitTestable(), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(wi256SaveKey),
            matching: find.text('Save'),
          ),
          findsOneWidget,
        );
        expect(find.text('Server URL'), findsOneWidget);
        expect(wi256Field(tester, wi256UrlFieldKey).controller.text, _wasUrl);
        expect(
          find.text(
            "To reach it away from home, use the server's Tailscale address.",
          ),
          findsOneWidget,
        );
        expect(find.text('Was http://nas.local:7878'), findsOneWidget);
      },
      variant: wi256Ios,
    );

    testWidgets('Was keeps the saved URL while a new one is typed', (
      tester,
    ) async {
      await _pump(tester);
      await wi256OpenEditUrl(tester, wi256NasId);

      await tester.enterText(find.byKey(wi256UrlFieldKey), _newUrl);
      await tester.pump();

      expect(find.text('Was http://nas.local:7878'), findsOneWidget);
      expect(find.text('Was $_newUrl'), findsNothing);
    }, variant: wi256Ios);

    testWidgets('the Vaults back button returns to the sheet saving nothing', (
      tester,
    ) async {
      final (rig, fresh) = await _pump(tester);
      await wi256OpenEditUrl(tester, wi256NasId);
      await tester.enterText(find.byKey(wi256UrlFieldKey), _newUrl);
      await tester.pump();

      await wi256Tap(tester, find.text('Vaults').hitTestable());

      expect(find.byKey(wi256UrlFieldKey), findsNothing);
      expect(find.byKey(wi256SheetKey).hitTestable(), findsOneWidget);
      expect(_nas(rig).url, _wasUrl);
      expect(_probes(fresh!), 0);
    }, variant: wi256Ios);
  });

  group('AC8 Save probes with the same token and saves only the URL', () {
    testWidgets(
      'the keyboard Done key on the URL field saves like the Save button',
      (tester) async {
        final (rig, fresh) = await _pump(tester);
        await wi256OpenEditUrl(tester, wi256NasId);

        await tester.enterText(find.byKey(wi256UrlFieldKey), _newUrl);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await wi256Settle(tester);

        expect(_probes(fresh!), 1, reason: 'Done probed the new URL once');
        expect(_nas(rig).url, normalizeServerUrl(_newUrl));
        expect(find.byKey(wi256UrlFieldKey), findsNothing);
      },
      variant: wi256Ios,
    );

    testWidgets(
      'a connected probe of the new URL saves it through updateServer keeping the id name and token',
      (tester) async {
        final (rig, fresh) = await _pump(tester);
        await wi256OpenEditUrl(tester, wi256NasId);
        final writesBefore = rig.mobile.tokens.calls
            .where((c) => c.startsWith('write'))
            .length;

        await wi256SaveUrl(tester, _newUrl);

        expect(_probes(fresh!), 1, reason: 'the new URL was probed once');
        final probe = fresh.requests.firstWhere(
          (r) => r.url.path == '/api/v1/info',
        );
        expect(probe.headers['Authorization'], 'Bearer $wi256Token');
        final nas = _nas(rig);
        expect(nas.url, normalizeServerUrl(_newUrl));
        expect(nas.id, wi256NasId);
        expect(nas.name, wi256NasName);
        expect(rig.mobile.settings.savedServers, hasLength(2));
        expect(rig.mobile.tokens.tokens[wi256NasId], wi256Token);
        expect(
          rig.mobile.tokens.calls.where((c) => c.startsWith('write')).length,
          writesBefore,
          reason: 'the token is never rewritten',
        );
        final office = rig.mobile.settings.savedServers.firstWhere(
          (s) => s.id == wi256OfficeId,
        );
        expect(office.url, wi256OfficeUrl, reason: 'office is untouched');
      },
      variant: wi256Ios,
    );

    testWidgets(
      'a probe the new server answers with 401 shows the token copy and saves nothing',
      (tester) async {
        final (rig, fresh) = await _pump(tester, token: 'another-token-256');
        await wi256OpenEditUrl(tester, wi256NasId);

        await wi256SaveUrl(tester, _newUrl);

        expect(_probes(fresh!), 1);
        expect(
          find.descendant(
            of: find.byKey(wi256UrlErrorKey),
            matching: find.text("nas didn't accept this access token"),
          ),
          findsOneWidget,
        );
        expect(_nas(rig).url, _wasUrl);
        expect(find.byKey(wi256UrlFieldKey), findsOneWidget);
      },
      variant: wi256Ios,
    );

    testWidgets('two Save taps in one frame send one probe', (tester) async {
      final (rig, fresh) = await _pump(tester);
      await wi256OpenEditUrl(tester, wi256NasId);
      await tester.enterText(find.byKey(wi256UrlFieldKey), _newUrl);
      await tester.pump();

      await tester.tap(find.byKey(wi256SaveKey));
      await tester.tap(find.byKey(wi256SaveKey));
      await wi256Settle(tester);

      expect(_probes(fresh!), 1);
      expect(_nas(rig).url, normalizeServerUrl(_newUrl));
    }, variant: wi256Ios);

    testWidgets(
      'the token never reaches debugPrint or semantics during an edit',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final (_, fresh) = await _pump(tester, token: 'another-token-256');
        late List<String> labels;
        final lines = await wi256CapturingDebugPrint(() async {
          await wi256OpenEditUrl(tester, wi256NasId);
          await wi256SaveUrl(tester, _newUrl);
          fresh!.token = wi256Token;
          await wi256Tap(tester, find.byKey(wi256SaveKey));
          labels = wi256SemanticsLabels(tester);
        });

        for (final l in [...lines, ...labels]) {
          expect(l, isNot(contains(wi256Token)));
        }
        expect(_probes(fresh!), 2);
        semantics.dispose();
      },
      variant: wi256Ios,
    );
  });

  group('AC9 a URL saved as another server', () {
    testWidgets(
      'Save with office URL shows already saved as office and sends no probe',
      (tester) async {
        final (rig, fresh) = await _pump(tester);
        await wi256OpenEditUrl(tester, wi256NasId);
        final officeBefore = rig.office.requests.length;
        final sentBefore = rig.mobile.router.sent.length;

        await wi256SaveUrl(tester, wi256OfficeUrl);

        expect(
          find.descendant(
            of: find.byKey(wi256UrlErrorKey),
            matching: find.text(
              'http://100.88.4.12:7878 is already saved as office',
            ),
          ),
          findsOneWidget,
        );
        expect(
          rig.office.requests.length,
          officeBefore,
          reason: 'no probe reached office',
        );
        expect(
          rig.mobile.router.sent
              .skip(sentBefore)
              .where((r) => r.url.path == '/api/v1/info'),
          isEmpty,
          reason: 'no probe was sent anywhere',
        );
        expect(_probes(fresh!), 0);
        expect(_nas(rig).url, _wasUrl);
      },
      variant: wi256Ios,
    );
  });

  group('AC10 a probe that fails', () {
    testWidgets(
      'Save with a URL nothing answers shows Can t reach 100.101.102.103:7878 and saves nothing',
      (tester) async {
        final (rig, _) = await _pump(tester, serveNew: false);
        await wi256OpenEditUrl(tester, wi256NasId);

        await wi256SaveUrl(tester, _newUrl);

        expect(
          find.descendant(
            of: find.byKey(wi256UrlErrorKey),
            matching: find.text("Can't reach 100.101.102.103:7878"),
          ),
          findsOneWidget,
        );
        expect(_nas(rig).url, _wasUrl);
        expect(rig.mobile.tokens.tokens[wi256NasId], wi256Token);
        expect(find.byKey(wi256UrlFieldKey), findsOneWidget);
      },
      variant: wi256Ios,
    );

    testWidgets(
      'a URL that is not http or https sends nothing and saves nothing',
      (tester) async {
        final (rig, _) = await _pump(tester, serveNew: false);
        await wi256OpenEditUrl(tester, wi256NasId);
        final sentBefore = rig.mobile.router.sent.length;

        await wi256SaveUrl(tester, 'ftp://100.101.102.103');

        expect(find.byKey(wi256UrlErrorKey), findsOneWidget);
        expect(rig.mobile.router.sent.length, sentBefore);
        expect(_nas(rig).url, _wasUrl);
      },
      variant: wi256Ios,
    );

    testWidgets('a failed Save followed by a connected one saves the new URL', (
      tester,
    ) async {
      final (rig, _) = await _pump(tester, serveNew: false);
      await wi256OpenEditUrl(tester, wi256NasId);
      await wi256SaveUrl(tester, _newUrl);
      expect(find.byKey(wi256UrlErrorKey), findsOneWidget);
      final fresh = mobileServer(url: _newUrl, vaultName: wi256Home).server
        ..token = wi256Token;
      rig.mobile.router.servers.add(fresh);

      await wi256Tap(tester, find.byKey(wi256SaveKey));

      expect(_probes(fresh), 1);
      expect(_nas(rig).url, normalizeServerUrl(_newUrl));
    }, variant: wi256Ios);
  });

  group('AC17 the edit screen at text scale 2', () {
    testWidgets(
      'at text scale 2 the edit screen with an error lays out without overflow',
      (tester) async {
        await _pump(tester, serveNew: false);
        await wi256OpenEditUrl(tester, wi256NasId);
        await wi256SaveUrl(tester, _newUrl);

        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pump();
        await settleMobile(tester);

        expect(tester.takeException(), isNull);
        expect(find.byKey(wi256SaveKey).hitTestable(), findsOneWidget);
        final save = tester.getSize(find.byKey(wi256SaveKey));
        expect(save.width, greaterThanOrEqualTo(44));
        expect(save.height, greaterThanOrEqualTo(44));
      },
      variant: wi256Ios,
    );
  });
}
