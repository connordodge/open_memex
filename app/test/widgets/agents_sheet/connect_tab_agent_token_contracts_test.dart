// WI #217 (U4, Spec #197 R65-R67; verify round): the contracts of the hosted
// Connect tab's agent token that the AC-mapped tests leave open: the
// Semantics of the token row in agent mode and of its disabled buttons, what
// the unavailable states hide, a 401 with an agent token already kept, no
// access token in the keychain, no saved server, the older-server notice's
// docs link, a keychain write that fails, and the order of the config read
// against the agent-token request.
import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/agents_sheet/connect/claude_config_reader.dart';
import 'package:open_memex_app/src/agents_sheet/connect/token_text.dart';
import 'package:open_memex_app/src/state/settings.dart';
import 'package:open_memex_app/src/state/token_store.dart';
import 'package:open_memex_app/src/state/url_opener.dart';
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:open_memex_app/src/widgets/agents_sheet/connect/older_server_notice.dart';
import 'package:open_memex_app/src/widgets/agents_sheet/agents_sheet.dart'
    show agentsHostedDocsUrl;

import '../../support/connect_tab_rig.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/token_store_fakes.dart';

const _access = 'om217c-access-token-Hq4Z-Lp8Vw3N-c91e';
const _agentLabel = 'Agent token · from nas';
const _accessLabel = 'Access token · from this computer’s keychain';
const _cantReach = 'can’t reach nas to get the agent token';
const _refused =
    'nas refused this computer’s access token — reconnect the vault server';
const _noticeTitle = 'Update the vault server to give agents their own token.';
const _noToken = 'No token in this computer’s keychain for this server';
const _hostedIntro =
    'Agents reach this vault through its vault server. Every client needs '
    'the MCP address and the access token.';
const _setUp = 'Claude Desktop is set up for this vault as "memex-studio"';
const _usesAccess =
    'Claude Desktop is set up for this vault as "memex-studio" · uses the '
    'access token — copy again to give it the agent token';

final _agentId = agentTokenStoreId(agentsSheetServer.id);
final _agentLast4 = fakeAgentToken.substring(fakeAgentToken.length - 4);

FakeVaultServer _newServer() =>
    FakeVaultServer(token: _access, url: 'http://nas.local:7878')
      ..serveDomain('agent_token');

String _hostedConfig(String token) =>
    '{"mcpServers":{"memex-studio":{"command":"$connectMemexPath",'
    '"args":["serve","--remote","$connectMcpAddress"],'
    '"env":{"MEMEX_ACCESS_TOKEN":"$token"}}}}';

Future<ConnectRig> _pump(
  WidgetTester tester, {
  Map<String, String>? tokens,
  FakeVaultServer? server,
  FakeClaudeConfigReader? reader,
  List<SavedServer> servers = const [agentsSheetServer],
  List<Override> overrides = const [],
}) => pumpConnect(
  tester,
  vault: agentsSheetHostedVault,
  tokens: tokens ?? {agentsSheetServer.id: _access},
  server: server ?? _newServer(),
  reader: reader,
  servers: servers,
  overrides: overrides,
);

class _Opener implements UrlOpener {
  final opened = <String>[];

  @override
  Future<void> open(String url) async => opened.add(url);
}

/// A token store whose write of the agent token entry fails.
class _WriteFails extends FakeTokenStore {
  _WriteFails(super.initial);

  @override
  Future<void> write(String serverId, String token) async {
    calls.add('write $serverId');
    throw StateError('keychain write refused');
  }
}

/// A config reader that answers only once [release] is called.
class _HeldReader extends FakeClaudeConfigReader {
  _HeldReader(super.contents) : super.contents();

  final _gate = Completer<void>();

  void release() => _gate.complete();

  @override
  Future<ClaudeConfigRead> read() async {
    reads++;
    await _gate.future;
    return result;
  }
}

/// The semantics node labelled exactly [label] (one).
SemanticsNode _node(String label) =>
    find.semantics.byLabel(label).evaluate().single;

/// The unavailable-state texts and controls that must not be there.
void _expectNoSnippets(ConnectRig rig, {required String at}) {
  expect(inSheet(find.text('Claude Desktop')), findsNothing, reason: at);
  expect(inSheet(find.text('Claude Code')), findsNothing, reason: at);
  expect(inSheet(find.text('Check again')), findsNothing, reason: at);
  expect(copyButton(copyDesktopConfigLabel), findsNothing, reason: at);
  expect(copyButton(copyCodeCommandLabel), findsNothing, reason: at);
  expect(textContaining('Claude Desktop is set up'), findsNothing, reason: at);
  expect(textContaining('MEMEX_ACCESS_TOKEN'), findsNothing, reason: at);
}

void main() {
  holdFontFetches();

  group('semantics', () {
    testWidgets(
      'the agent token row announces the agent token and its Reveal Hide and Copy buttons',
      (tester) async {
        final handle = tester.ensureSemantics();
        final rig = await _pump(tester);

        expect(
          find.semantics.byLabel('agent token ending $_agentLast4'),
          findsOne,
        );
        expect(
          find.semantics.byLabel('access token ending $_agentLast4'),
          findsNothing,
        );
        expect(find.semantics.byLabel('Reveal agent token'), findsOne);
        expect(find.semantics.byLabel('Copy agent token'), findsOne);
        expect(find.semantics.byLabel('Reveal access token'), findsNothing);
        expect(find.semantics.byLabel('Copy access token'), findsNothing);

        await rig.tap(inSheet(find.text('Reveal')));
        expect(find.semantics.byLabel('Hide agent token'), findsOne);
        expect(find.semantics.byLabel('Hide access token'), findsNothing);
        expect(find.semantics.byLabel('Reveal agent token'), findsNothing);
        handle.dispose();
      },
    );

    testWidgets(
      'the access token row keeps the access token labels against an older server',
      (tester) async {
        final handle = tester.ensureSemantics();
        await pumpConnect(
          tester,
          vault: agentsSheetHostedVault,
          tokens: {agentsSheetServer.id: _access},
        );

        final last4 = _access.substring(_access.length - 4);
        expect(find.semantics.byLabel('access token ending $last4'), findsOne);
        expect(find.semantics.byLabel('Reveal access token'), findsOne);
        expect(find.semantics.byLabel('Copy access token'), findsOne);
        expect(find.semantics.byLabel('Reveal agent token'), findsNothing);
        handle.dispose();
      },
    );

    testWidgets(
      'the disabled Reveal and Copy are announced as disabled buttons without children',
      (tester) async {
        final handle = tester.ensureSemantics();
        await _pump(
          tester,
          server: _newServer()..failure = FakeServerFailure.refused,
        );

        for (final label in ['Reveal agent token', 'Copy agent token']) {
          final node = _node(label);
          final flags = node.getSemanticsData().flagsCollection;
          expect(flags.isButton, isTrue, reason: label);
          expect(flags.isEnabled, Tristate.isFalse, reason: label);
          expect(node.childrenCount, 0, reason: '$label is a leaf');
        }
        handle.dispose();
      },
    );
  });

  group('unavailable states', () {
    testWidgets(
      'with no kept token and nas not answering the client switch the detection line and the snippets are hidden',
      (tester) async {
        final rig = await _pump(
          tester,
          server: _newServer()..failure = FakeServerFailure.refused,
          reader: FakeClaudeConfigReader.contents(_hostedConfig(_access)),
        );

        expect(inSheet(textShowing(_agentLabel)), findsOneWidget);
        expect(inSheet(textShowing(_cantReach)), findsOneWidget);
        expect(inSheet(textShowing('MCP address')), findsOneWidget);
        _expectNoSnippets(rig, at: 'unreachable');
      },
    );

    testWidgets(
      'a refused access token hides the client switch the detection line and the snippets',
      (tester) async {
        final rig = await _pump(
          tester,
          tokens: {agentsSheetServer.id: 'om217c-stale-access-token-9999'},
          reader: FakeClaudeConfigReader.contents(_hostedConfig(_access)),
        );

        expect(inSheet(textShowing(_refused)), findsOneWidget);
        _expectNoSnippets(rig, at: 'refused');
      },
    );

    testWidgets(
      'a 401 shows the refused state even with an agent token kept from before and copies nothing',
      (tester) async {
        const kept = 'om217c-kept-agent-token-1234567890abcdef';
        final rig = await _pump(
          tester,
          tokens: {
            agentsSheetServer.id: 'om217c-stale-access-token-9999',
            _agentId: kept,
          },
        );

        expect(inSheet(textShowing(_refused)), findsOneWidget);
        expect(inSheet(textShowing(_cantReach)), findsNothing);
        expect(inSheet(textShowing(maskToken(kept))), findsNothing);
        expect(textContaining(kept), findsNothing);
        _expectNoSnippets(rig, at: '401 with a kept token');
        expect(rig.sensitive, isEmpty);
        expect(
          rig.harness.tokens.tokens[_agentId],
          kept,
          reason: 'the kept token is left as it was',
        );
      },
    );
  });

  group('no access token and no server', () {
    testWidgets(
      'with no access token in the keychain nothing is asked of the server and the row offers update token',
      (tester) async {
        final rig = await _pump(tester, tokens: const {});

        expect(rig.agentTokenGets(), 0, reason: 'no request without a token');
        expect(rig.server.requests, isEmpty);
        expect(inSheet(textShowing(_accessLabel)), findsOneWidget);
        expect(inSheet(textShowing(_agentLabel)), findsNothing);
        expect(inSheet(textShowing(_noToken)), findsOneWidget);
        expect(textShowing(_noticeTitle), findsNothing);
        expect(textShowing(_cantReach), findsNothing);
        expect(textShowing(_refused), findsNothing);
        expect(
          rig.harness.tokens.calls.where((c) => c.startsWith('write')),
          isEmpty,
        );
      },
    );

    testWidgets(
      'with no saved server for the vault the tab shows only its intro and sends no request',
      (tester) async {
        final rig = await _pump(tester, servers: const []);

        expect(inSheet(textShowing(_hostedIntro)), findsOneWidget);
        expect(rig.server.requests, isEmpty);
        expect(rig.agentTokenGets(), 0);
        expect(inSheet(textShowing('MCP address')), findsNothing);
        expect(textShowing(_agentLabel), findsNothing);
        expect(textShowing(_accessLabel), findsNothing);
        expect(textShowing(_noticeTitle), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('older server notice', () {
    testWidgets(
      'the docs link in the older server notice opens the hosted vault docs',
      (tester) async {
        final opener = _Opener();
        await pumpConnect(
          tester,
          vault: agentsSheetHostedVault,
          tokens: {agentsSheetServer.id: _access},
          overrides: [urlOpenerProvider.overrideWithValue(opener)],
        );

        expect(inSheet(textShowing(_noticeTitle)), findsOneWidget);
        await tester.tapOnText(
          find.textRange.ofSubstring(
            'docs/hosted-vault.md',
            descendentOf: find.byType(ConnectOlderServerNotice),
          ),
        );
        await tester.pump();
        expect(opener.opened, [agentsHostedDocsUrl]);
      },
    );

    testWidgets(
      'an agent token answer shows no older server notice and no access token label',
      (tester) async {
        await _pump(tester);

        expect(textShowing(_noticeTitle), findsNothing);
        expect(
          inSheet(textContaining('Until then these snippets')),
          findsNothing,
        );
        expect(textShowing(_accessLabel), findsNothing);
      },
    );
  });

  group('keychain write fails', () {
    testWidgets(
      'a fetched agent token that cannot be kept and none kept before shows no token and hands out no token',
      (tester) async {
        final store = _WriteFails({agentsSheetServer.id: _access});
        final rig = await _pump(
          tester,
          overrides: [tokenStoreProvider.overrideWithValue(store)],
        );

        expect(tester.takeException(), isNull);
        expect(store.calls, contains('write $_agentId'));
        expect(inSheet(textShowing(_agentLabel)), findsOneWidget);
        expect(
          textShowing(maskToken(fakeAgentToken)),
          findsNothing,
          reason: 'the row shows only a token a Copy can hand out',
        );
        expect(inSheet(textShowing('not fetched yet')), findsOneWidget);
        expect(textContaining(fakeAgentToken), findsNothing);
        expect(textContaining(_access), findsNothing);

        expect(copyButton(copyDesktopConfigLabel), findsNothing);
        expect(
          [
            ...rig.sensitive,
            ...rig.clipboard,
          ].where((c) => c.contains(fakeAgentToken) || c.contains(_access)),
          isEmpty,
          reason: 'nothing was kept to read back',
        );
      },
    );
  });

  group('Claude Desktop detection against the token', () {
    testWidgets(
      'a config holding a third token reads set up and not uses the access token',
      (tester) async {
        await _pump(
          tester,
          reader: FakeClaudeConfigReader.contents(
            _hostedConfig('om217c-some-other-token-0000'),
          ),
        );

        expect(inSheet(textShowing(_setUp)), findsOneWidget);
        expect(textContaining('uses the access token'), findsNothing);
      },
    );

    testWidgets(
      'a config with no token reads set up and not uses the access token',
      (tester) async {
        await _pump(
          tester,
          reader: FakeClaudeConfigReader.contents(
            '{"mcpServers":{"memex-studio":{"command":"$connectMemexPath",'
            '"args":["serve","--remote","$connectMcpAddress"]}}}',
          ),
        );

        expect(inSheet(textShowing(_setUp)), findsOneWidget);
      },
    );

    testWidgets(
      'a config read that finishes after the token is known compares with the access token and the open reads it once',
      (tester) async {
        final reader = _HeldReader(_hostedConfig(_access));
        final rig = await _pump(tester, reader: reader);

        expect(reader.reads, 1);
        expect(inSheet(textShowing(_agentLabel)), findsOneWidget);
        expect(textContaining('Claude Desktop is set up'), findsNothing);

        reader.release();
        await rig.settle();

        expect(inSheet(textShowing(_usesAccess)), findsOneWidget);
        expect(rig.tokenReads(), 1, reason: 'one read of the access token');
        expect(rig.agentTokenGets(), 1);
      },
    );

    testWidgets(
      'a config read that finishes before the token is known is compared once the token is and the open reads it once',
      (tester) async {
        final rig = await _pump(
          tester,
          server: _newServer()..hold(),
          reader: FakeClaudeConfigReader.contents(_hostedConfig(_access)),
        );

        expect(
          textContaining('Claude Desktop is set up'),
          findsNothing,
          reason: 'nothing is said until the token is known',
        );
        rig.server.release();
        await rig.settle();

        expect(inSheet(textShowing(_usesAccess)), findsOneWidget);
        expect(rig.tokenReads(), 1);
      },
    );

    testWidgets(
      'Check again in agent mode reads the access token once and follows the config',
      (tester) async {
        final reader = FakeClaudeConfigReader.contents(
          _hostedConfig(fakeAgentToken),
        );
        final rig = await _pump(tester, reader: reader);
        expect(inSheet(textShowing(_setUp)), findsOneWidget);
        final before = rig.tokenReads();

        reader.result = ClaudeConfigContents(_hostedConfig(_access));
        await rig.tap(inSheet(find.text('Check again')));

        expect(inSheet(textShowing(_usesAccess)), findsOneWidget);
        expect(rig.tokenReads(), before + 1, reason: 'one read per check');
        expect(rig.agentTokenGets(), 1, reason: 'no new request');
      },
    );

    testWidgets(
      'refocusing the app in agent mode reads the access token once and follows the config',
      (tester) async {
        final reader = FakeClaudeConfigReader.contents(
          _hostedConfig(fakeAgentToken),
        );
        final rig = await _pump(tester, reader: reader);
        final before = rig.tokenReads();

        reader.result = ClaudeConfigContents(_hostedConfig(_access));
        await rig.refocusApp();

        expect(inSheet(textShowing(_usesAccess)), findsOneWidget);
        expect(rig.tokenReads(), before + 1);
        expect(rig.agentTokenGets(), 1);
      },
    );

    testWidgets(
      'the warning dot is the warn colour only while the config uses the access token',
      (tester) async {
        final reader = FakeClaudeConfigReader.contents(
          _hostedConfig(fakeAgentToken),
        );
        final rig = await _pump(tester, reader: reader);
        expect(_dot(tester), OmColors.accent);

        reader.result = ClaudeConfigContents(_hostedConfig(_access));
        await rig.tap(inSheet(find.text('Check again')));
        expect(_dot(tester), OmColors.warn);

        reader.result = const ClaudeConfigMissing();
        await rig.tap(inSheet(find.text('Check again')));
        expect(_dot(tester), OmColors.fg2);
      },
    );
  });
}

/// The detection line's 7 px status dot colour.
Color? _dot(WidgetTester tester) {
  final dots =
      inSheet(
        find.byWidgetPredicate(
          (w) =>
              w is DecoratedBox &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).shape == BoxShape.circle,
        ),
      ).evaluate().where((e) {
        final box = e.renderObject;
        return box is RenderBox && box.hasSize && box.size == const Size(7, 7);
      }).toList();
  expect(dots, hasLength(1), reason: 'one 7 px status dot');
  return ((dots.single.widget as DecoratedBox).decoration as BoxDecoration)
      .color;
}
