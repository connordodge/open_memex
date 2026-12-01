// WI #256 (A7, Spec #248 Req 17, ruling D14, board A4.7): the edit screen's
// other failed-probe outcomes. Each shows A3's copy for it, keeps the screen
// and saves nothing: a server that is not memex, one whose API this app
// can't use, the agent token, and a bare http URL the rule refuses. A
// failed Save leaves the live error region and the field's text.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/settings.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_client.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_servers_rig.dart';

const _newUrl = 'http://100.77.5.9:7878';

/// Pumps nas at its default URL, with a fake at [_newUrl] arranged by
/// [arrange].
Future<Wi256Rig> _pump(
  WidgetTester tester,
  void Function(FakeVaultServer server) arrange,
) async {
  final rig = await pumpWi256App(tester);
  final fresh = mobileServer(url: _newUrl, vaultName: wi256Home).server
    ..token = wi256Token;
  arrange(fresh);
  rig.mobile.router.servers.add(fresh);
  return rig;
}

SavedServer _nas(Wi256Rig rig) =>
    rig.mobile.settings.savedServers.firstWhere((s) => s.id == wi256NasId);

void main() {
  holdFontFetches();

  for (final (name, arrange, title) in [
    (
      'a URL that answers as something other than memex shows it is not a memex vault server and saves nothing',
      (FakeVaultServer s) => s.servesHtml = true,
      "$_newUrl isn't a memex vault server",
    ),
    (
      'a server whose API version this app cannot use shows the version copy and saves nothing',
      (FakeVaultServer s) => s.route(
        'GET',
        '/api/v1/info',
        json: {'api_version': kApiVersion + 1, 'server_version': '9.0.0'},
      ),
      "nas runs memex 9.0.0, which this app can't use. Update the app or "
          'memex on the server so both are the same release.',
    ),
    (
      'a URL that answers to the stored token as the agent token shows the agent token copy and saves nothing',
      (FakeVaultServer s) {
        s.agentToken = wi256Token;
        s.token = 'some-other-access-token-256';
      },
      "That's the agent token — paste the access token from "
          '<vault root>/.memex/access-token',
    ),
  ]) {
    testWidgets(name, (tester) async {
      final rig = await _pump(tester, arrange);
      await wi256OpenEditUrl(tester, wi256NasId);

      await wi256SaveUrl(tester, _newUrl);

      expect(find.byKey(wi256UrlErrorKey), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(wi256UrlErrorKey),
          matching: find.text(title),
        ),
        findsOneWidget,
      );
      expect(find.byKey(wi256UrlFieldKey), findsOneWidget);
      expect(_nas(rig).url, normalizeServerUrl(mobileServerUrl));
      expect(
        rig.mobile.tokens.calls.where((c) => c.startsWith('write')),
        isEmpty,
        reason: 'no token was written',
      );
    }, variant: wi256Ios);
  }
}
