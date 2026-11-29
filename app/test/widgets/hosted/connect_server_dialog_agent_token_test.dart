// WI #217 (U4, Spec #197 R61, R64, P3; ruling D17; design pack 217 "Connect
// dialog (A6 · 3)"): the "connect to a vault server" dialog given the
// server's agent token instead of its access token. The probe
// (`GET /api/v1/info`) answers 403 `agent_token_not_allowed`
// (`ServerProbeKind.agentToken`); the dialog shows the A5 inline error under
// the token field, saves nothing, keeps connect enabled, and an edit of the
// token clears the error.
import 'package:flutter/widgets.dart' show Key, Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import 'wi98_connect_harness.dart';

const _url = 'http://nas.local:7878';
const _accessToken = 'tok-connect-217-access';

/// The exact error (WI #217 AC 7; lead ruling: `<vault root>`, matching the
/// dialog's hint; straight apostrophe as on board A6 · 3).
const _agentTokenError =
    "that's the agent token — paste the access token from "
    '<vault root>/.memex/access-token';

/// A server whose access token is [_accessToken] and whose agent token is
/// [fakeAgentToken]; it answers `GET /api/v1/info` with the frozen fixture.
FakeVaultServer _server() =>
    FakeVaultServer(token: _accessToken)..serveDomain('server');

/// Every info probe the dialog sent.
int _infoProbes(FakeVaultServer server) =>
    server.requests.where((r) => r.url.path == '/api/v1/info').length;

/// Whether any border drawn around the field keyed `key` is a danger tint.
bool _redBorder(WidgetTester tester, Key key) => wi98BorderColorsOf(
  tester,
  key,
).any((c) => c.withAlpha(255) == OmColors.danger.withAlpha(255));

void main() {
  holdFontFetches();

  testWidgets(
    'the connect dialog given the agent token shows the agent token error under the token field and does not connect',
    (tester) async {
      final env = await pumpWi98Host(tester, server: _server());
      await env.open();
      await env.fill(name: 'nas', url: _url, token: fakeAgentToken);

      await env.submit();
      await tester.pumpAndSettle();

      expect(_infoProbes(env.server), 1, reason: 'one probe');
      expectWi98A5Error(tester, _agentTokenError);
      expectWi98Between(
        tester,
        find.text(_agentTokenError),
        below: find.byKey(kWi98Token),
        above: find.byKey(kWi98Submit),
      );
      expect(
        find.text(kWi98ConnectHint),
        findsNothing,
        reason: 'the error replaces the keychain hint',
      );
      expect(
        _redBorder(tester, kWi98Token),
        isTrue,
        reason: 'the token input turns red',
      );
      expect(
        find.text(wi98NotMemex(_url)),
        findsNothing,
        reason: 'never "isn\'t a memex vault server"',
      );
      expect(find.text(kWi98TokenRejected), findsNothing);
      expect(find.byKey(kWi98Error), findsNothing, reason: 'no L9 box');

      // It doesn't connect: nothing saved, the dialog stays open.
      expect(find.byKey(kWi98Dialog), findsOneWidget);
      expect(env.returned, isFalse);
      expect(env.saved, isEmpty);
      expect(env.tokens.tokens, isEmpty);
      expect(
        env.tokens.calls.where((c) => c.startsWith('write')),
        isEmpty,
        reason: 'the agent token is never written to the keychain',
      );
      expect(await env.prefsWith(fakeAgentToken), isEmpty);
      // The field keeps the pasted text behind its dots (board A6 · 3), so
      // its EditableText holds it: the token stays obscured, and no Text
      // widget shows it.
      expect(
        wi98EditableOf(tester, kWi98Token).obscureText,
        isTrue,
        reason: 'the pasted token stays obscured',
      );
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Text &&
              (w.data ?? w.textSpan?.toPlainText() ?? '').contains(
                fakeAgentToken.substring(0, 16),
              ),
        ),
        findsNothing,
        reason: 'no label or message shows the token',
      );
    },
  );

  testWidgets(
    'after the agent token error editing the token clears it and connect with the access token saves the server',
    (tester) async {
      final env = await pumpWi98Host(tester, server: _server());
      await env.open();
      await env.fill(name: 'nas', url: _url, token: fakeAgentToken);
      await env.submit();
      await tester.pumpAndSettle();
      expect(find.text(_agentTokenError), findsOneWidget);

      // A url edit leaves a token error, as for "access token rejected".
      await env.fill(url: 'http://nas.local:7878/');
      expect(find.text(_agentTokenError), findsOneWidget);

      await env.fill(token: _accessToken);
      expect(find.text(_agentTokenError), findsNothing);
      expect(find.text(kWi98ConnectHint), findsOneWidget, reason: 'hint back');
      expect(_redBorder(tester, kWi98Token), isFalse);

      // Connect stayed enabled: the right token connects.
      await env.submit();
      await tester.pumpAndSettle();
      expect(find.byKey(kWi98Dialog), findsNothing);
      expect(env.returned, isTrue);
      final saved = env.saved.single;
      expect(env.tokens.tokens, {saved.id: _accessToken});
    },
  );

  testWidgets(
    'the edit server dialog given the agent token shows the agent token error and keeps the saved token',
    (tester) async {
      final env = await pumpWi98Host(
        tester,
        server: _server(),
        seed: [(name: 'nas', url: _url, token: _accessToken)],
        editIndex: 0,
      );
      final id = env.saved.single.id;
      await env.open();
      await env.fill(token: fakeAgentToken);

      await env.submit();
      await tester.pumpAndSettle();

      expectWi98A5Error(tester, _agentTokenError);
      expect(find.byKey(kWi98Dialog), findsOneWidget);
      expect(env.returned, isFalse);
      expect(env.tokens.tokens, {id: _accessToken});
      expect(env.saved.single.url, _url);
    },
  );
}
