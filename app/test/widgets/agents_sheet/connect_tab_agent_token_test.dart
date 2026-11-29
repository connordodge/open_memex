// WI #217 (U4, Spec #197 R65-R67, TD11, P2; ruling D17, D29; design pack
// 217, boards A4 · 4 and A6 · 2a-2d): the hosted Connect tab hands agents
// the vault server's agent token.
//
// - Each open sends one `GET /api/v1/agent-token` with the access token and
//   keeps the answer in the token store under `agentTokenStoreId(serverId)`
//   (`srv-nas#agent`). Label "Agent token · from <server>", masked.
// - Every token-bearing Copy (the token row, the Claude Desktop entry, which
//   is also Raycast's stdio config, and the Claude Code command) carries the
//   agent token, read from the keychain once per press, with no request.
// - Offline with a kept token, Copy still works; with none, Copy and Reveal
//   do nothing and "can’t reach <server> to get the agent token" shows.
// - 401: "<server> refused this computer’s access token — reconnect the
//   vault server".
// - A Claude Desktop config still holding the access token reads "uses the
//   access token — copy again to give it the agent token".
// - An older server (404 `not_found`): the access token, labelled "Access
//   token · from this computer’s keychain", and the update notice.
//
// The server is a FakeVaultServer behind `hostedHttpClientProvider`
// (`ConnectRig.server`), the keychain a FakeTokenStore; the agent token is
// W0b's fixture (test/fixtures/api_v1/agent_token/agent_token.json, equal to
// `fakeAgentToken`).
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:open_memex_app/src/agents_sheet/connect/claude_config_reader.dart';
import 'package:open_memex_app/src/agents_sheet/connect/snippets.dart';
import 'package:open_memex_app/src/agents_sheet/connect/token_text.dart';
import 'package:open_memex_app/src/state/settings.dart';
import 'package:open_memex_app/src/state/token_store.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/connect_tab_rig.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/token_store_fakes.dart';

const _access = 'om217-access-token-Hq4Z-Lp8Vw3N-c91e';
const _agentLabel = 'Agent token · from nas';
const _accessLabel = 'Access token · from this computer’s keychain';
const _notFetched = 'not fetched yet';
const _cantReach = 'can’t reach nas to get the agent token';
const _refused =
    'nas refused this computer’s access token — reconnect the vault server';
const _noticeTitle = 'Update the vault server to give agents their own token.';
const _noticeBody = 'Until then these snippets carry your access token.';

final _agentId = agentTokenStoreId(agentsSheetServer.id);

String _entry(TokenText token) => hostedClaudeDesktopEntry(
  memexPath: connectMemexPath,
  vaultName: 'studio',
  mcpAddress: connectMcpAddress,
  token: token,
);

String _code(TokenText token) => hostedClaudeCodeCommand(
  vaultName: 'studio',
  mcpAddress: connectMcpAddress,
  token: token,
  utcOffset: connectUtcOffset,
);

/// A server with the agent-token route (R63) that knows [accessToken].
FakeVaultServer _newServer({String accessToken = _access}) =>
    FakeVaultServer(token: accessToken, url: 'http://nas.local:7878')
      ..serveDomain('agent_token');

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

/// The token store calls since [from].
List<String> _callsSince(ConnectRig rig, int from) =>
    rig.harness.tokens.calls.sublist(from);

/// The text widgets showing exactly [label] on the token row (the row that
/// holds `Reveal`).
Finder _onTokenRow(WidgetTester tester, String label) {
  final reveal = inSheet(find.text('Reveal'));
  expect(reveal, findsOneWidget, reason: 'the token row shows Reveal');
  final y = tester.getCenter(reveal).dy;
  final hits = inSheet(find.text(label)).evaluate().where((e) {
    final box = e.renderObject;
    if (box is! RenderBox || !box.hasSize) return false;
    final c = box.localToGlobal(box.size.center(Offset.zero));
    return (c.dy - y).abs() < 8;
  }).toSet();
  return find.byElementPredicate(
    hits.contains,
    description: '"$label" on the token row',
  );
}

/// Presses the token row's Copy and lets any copy land.
Future<void> _copyTokenRow(WidgetTester tester, ConnectRig rig) async {
  final copy = _onTokenRow(tester, 'Copy');
  expect(copy, findsOneWidget, reason: 'the token row shows Copy');
  await tester.tap(copy, warnIfMissed: false);
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
  await rig.settle();
}

/// The colour of the first run of the text widget [f].
Color? _textColor(WidgetTester tester, Finder f) {
  final rich = tester.widget<RichText>(
    find
        .descendant(of: f, matching: find.byType(RichText), matchRoot: true)
        .first,
  );
  return styledRuns(rich.text).first.style.color;
}

/// An [icon] drawn in [color] inside the sheet.
Finder _icon(IconData icon, Color color) => inSheet(
  find.byWidgetPredicate(
    (w) => w is Icon && w.icon == icon && w.color == color,
    description: 'Icon $icon in $color',
  ),
);

/// The detection line's 7 px status dot colour.
Color? _dotColor(WidgetTester tester) {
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

String _hostedConfig(String token) =>
    '{"mcpServers":{"memex-studio":{"command":"$connectMemexPath",'
    '"args":["serve","--remote","$connectMcpAddress"],'
    '"env":{"MEMEX_ACCESS_TOKEN":"$token"}}}}';

void main() {
  holdFontFetches();

  group('fetch on open (AC 1)', () {
    testWidgets(
      'opening the hosted Connect tab sends one agent token request keeps the token under the agent entry and shows it masked',
      (tester) async {
        final rig = await _pump(tester);

        expect(rig.agentTokenGets(), 1, reason: 'one GET per open');
        final get = rig.server.requests.singleWhere(
          (r) => r.url.path == '/api/v1/agent-token',
        );
        expect(get.headers['authorization'], 'Bearer $_access');
        expect(rig.harness.tokens.tokens[_agentId], fakeAgentToken);
        expect(rig.harness.tokens.calls, contains('write $_agentId'));
        expect(
          rig.harness.tokens.tokens[agentsSheetServer.id],
          _access,
          reason: 'the access token entry is untouched',
        );
        expect(
          rig.harness.tokens.calls.where(
            (c) => c == 'write ${agentsSheetServer.id}',
          ),
          isEmpty,
        );

        expect(inSheet(textShowing(_agentLabel)), findsOneWidget);
        expect(inSheet(textShowing(maskToken(fakeAgentToken))), findsOneWidget);
        expect(
          codeBlockText(tester, copyDesktopConfigLabel),
          _entry(MaskedTokenText(fakeAgentToken)),
        );

        // Not the older-server state, and no message.
        expect(textShowing(_accessLabel), findsNothing);
        expect(textContaining('Mac'), findsNothing);
        expect(textShowing(_noticeTitle), findsNothing);
        expect(textShowing(_cantReach), findsNothing);
        expect(textShowing(_refused), findsNothing);
        expect(textShowing(_notFetched), findsNothing);
        expect(textShowing(maskToken(_access)), findsNothing);

        // Never a real token on screen.
        expect(textContaining(fakeAgentToken), findsNothing);
        expect(textContaining(_access), findsNothing);
      },
    );

    testWidgets(
      'the agent token label and the hosted Claude Code command carry the masked agent token',
      (tester) async {
        final rig = await _pump(tester);
        await rig.chooseClient('Claude Code');

        expect(inSheet(textShowing(_agentLabel)), findsOneWidget);
        expect(
          codeBlockText(tester, copyCodeCommandLabel),
          _code(MaskedTokenText(fakeAgentToken)),
        );
        expect(rig.agentTokenGets(), 1, reason: 'switching client sends none');
      },
    );

    testWidgets(
      'the agent token label names the saved server and so does the offline message',
      (tester) async {
        const attic = SavedServer(
          id: 'srv-nas',
          name: 'attic',
          url: 'http://nas.local:7878/',
        );
        final rig = await _pump(tester, servers: const [attic]);
        expect(rig.agentTokenGets(), 1);
        expect(
          inSheet(textShowing('Agent token · from attic')),
          findsOneWidget,
        );
        expect(textShowing(_agentLabel), findsNothing);

        final offline = _newServer()..failure = FakeServerFailure.refused;
        await rig.closeSheet();
        await _pump(tester, servers: const [attic], server: offline);
        expect(
          inSheet(textShowing('can’t reach attic to get the agent token')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'each open of the tab fetches the agent token again and keeps the newest one',
      (tester) async {
        final rig = await _pump(
          tester,
          tokens: {agentsSheetServer.id: _access, _agentId: 'old-${'9' * 40}'},
        );
        expect(rig.agentTokenGets(), 1);
        expect(rig.harness.tokens.tokens[_agentId], fakeAgentToken);
        expect(inSheet(textShowing(maskToken(fakeAgentToken))), findsOneWidget);

        // The server's agent token changed (rotated) before the next open.
        final rotated = List.filled(8, 'feed').join();
        rig.server.route(
          'GET',
          '/api/v1/agent-token',
          json: {'agent_token': rotated},
        );
        await rig.closeSheet();
        await rig.reopen();

        expect(rig.agentTokenGets(), 2, reason: 'one more GET for this open');
        expect(rig.harness.tokens.tokens[_agentId], rotated);
        expect(inSheet(textShowing(maskToken(rotated))), findsOneWidget);
        expect(textShowing(maskToken(fakeAgentToken)), findsNothing);
      },
    );

    testWidgets(
      'showing another tab and Connect again fetches once more for the new open',
      (tester) async {
        final rig = await _pump(tester);
        expect(rig.agentTokenGets(), 1);

        await rig.showTab('tools');
        expect(rig.agentTokenGets(), 1, reason: 'no fetch off Connect');
        await rig.showTab('connect');

        expect(rig.agentTokenGets(), 2);
        expect(inSheet(textShowing(maskToken(fakeAgentToken))), findsOneWidget);
      },
    );
  });

  group('copy and reveal (AC 2)', () {
    testWidgets(
      'every token bearing Copy carries the agent token read from the keychain once per press with no request',
      (tester) async {
        final rig = await _pump(tester);

        Future<void> expectOneKeychainReadNoRequest(
          Future<void> Function() press,
          String expected,
        ) async {
          final calls = rig.harness.tokens.calls.length;
          final requests = rig.server.requests.length;
          await press();
          expect(rig.sensitive.last, expected);
          expect(_callsSince(rig, calls), [
            'read $_agentId',
          ], reason: 'one keychain read of the agent token per Copy');
          expect(
            rig.server.requests.length,
            requests,
            reason: 'Copy sends no request',
          );
        }

        await expectOneKeychainReadNoRequest(
          () => _copyTokenRow(tester, rig),
          fakeAgentToken,
        );
        await expectOneKeychainReadNoRequest(
          () => rig.copy(copyDesktopConfigLabel),
          _entry(RealTokenText(fakeAgentToken)),
        );
        await rig.chooseClient('Claude Code');
        await expectOneKeychainReadNoRequest(
          () => rig.copy(copyCodeCommandLabel),
          _code(RealTokenText(fakeAgentToken)),
        );
        // A second press reads again.
        await expectOneKeychainReadNoRequest(
          () => rig.copy(copyCodeCommandLabel),
          _code(RealTokenText(fakeAgentToken)),
        );

        expect(rig.sensitive, hasLength(4));
        expect(rig.sensitive.where((s) => s.contains(_access)), isEmpty);
        expect(rig.clipboard, isEmpty, reason: 'never the plain clipboard');
      },
    );

    testWidgets(
      'a Copy reads the kept agent token at press time not the one shown',
      (tester) async {
        final rig = await _pump(tester);
        // The keychain entry changes after the tab opened.
        final later = List.filled(8, 'abba').join();
        rig.harness.tokens.tokens[_agentId] = later;

        await rig.copy(copyDesktopConfigLabel);

        expect(rig.sensitive, [_entry(RealTokenText(later))]);
      },
    );

    testWidgets(
      'Reveal shows the agent token from one keychain read and Hide masks it with none',
      (tester) async {
        final rig = await _pump(tester);
        final calls = rig.harness.tokens.calls.length;
        final requests = rig.server.requests.length;

        await rig.tap(inSheet(find.text('Reveal')));

        expect(_callsSince(rig, calls), ['read $_agentId']);
        expect(rig.server.requests.length, requests);
        expect(inSheet(textShowing(fakeAgentToken)), findsOneWidget);
        expect(
          codeBlockText(tester, copyDesktopConfigLabel),
          _entry(RealTokenText(fakeAgentToken)),
        );
        expect(textContaining(_access), findsNothing);

        final revealed = rig.harness.tokens.calls.length;
        await rig.tap(inSheet(find.text('Hide')));
        expect(rig.harness.tokens.calls.length, revealed);
        expect(inSheet(textShowing(maskToken(fakeAgentToken))), findsOneWidget);
        expect(textContaining(fakeAgentToken), findsNothing);
      },
    );
  });

  group('offline (AC 3)', () {
    testWidgets(
      'reopening while nas does not answer with a kept token still copies it with no request',
      (tester) async {
        final rig = await _pump(tester);
        expect(rig.harness.tokens.tokens[_agentId], fakeAgentToken);
        await rig.closeSheet();

        rig.server.failure = FakeServerFailure.refused;
        await rig.reopen();

        expect(rig.agentTokenGets(), 2, reason: 'the reopen tried once');
        expect(inSheet(textShowing(_agentLabel)), findsOneWidget);
        expect(inSheet(textShowing(maskToken(fakeAgentToken))), findsOneWidget);
        expect(
          textShowing(_cantReach),
          findsNothing,
          reason: 'a kept token shows no message',
        );
        expect(textShowing(_notFetched), findsNothing);

        final requests = rig.server.requests.length;
        final calls = rig.harness.tokens.calls.length;
        await rig.copy(copyDesktopConfigLabel);
        expect(rig.sensitive, [_entry(RealTokenText(fakeAgentToken))]);
        expect(rig.server.requests.length, requests, reason: '0 requests');
        expect(_callsSince(rig, calls), ['read $_agentId']);

        await _copyTokenRow(tester, rig);
        expect(rig.sensitive.last, fakeAgentToken);
        expect(rig.server.requests.length, requests, reason: '0 requests');
        expect(
          rig.harness.tokens.tokens[_agentId],
          fakeAgentToken,
          reason: 'a failed fetch keeps the kept token',
        );
      },
    );

    testWidgets(
      'opening offline with a token kept by an earlier session uses it for every Copy',
      (tester) async {
        final kept = List.filled(8, 'd00d').join();
        final rig = await _pump(
          tester,
          tokens: {agentsSheetServer.id: _access, _agentId: kept},
          server: _newServer()..failure = FakeServerFailure.refused,
        );

        expect(inSheet(textShowing(_agentLabel)), findsOneWidget);
        expect(inSheet(textShowing(maskToken(kept))), findsOneWidget);
        expect(textShowing(_cantReach), findsNothing);

        final requests = rig.server.requests.length;
        await rig.chooseClient('Claude Code');
        await rig.copy(copyCodeCommandLabel);
        expect(rig.sensitive, [_code(RealTokenText(kept))]);
        expect(rig.server.requests.length, requests);
      },
    );

    testWidgets(
      'with no kept token and nas not answering Copy and Reveal do nothing and the cant reach message shows',
      (tester) async {
        final rig = await _pump(
          tester,
          server: _newServer()..failure = FakeServerFailure.refused,
        );

        expect(rig.agentTokenGets(), 1);
        expect(inSheet(textShowing(_agentLabel)), findsOneWidget);
        final message = inSheet(textShowing(_cantReach));
        expect(message, findsOneWidget);
        expect(_textColor(tester, message), OmColors.warn);
        expect(_icon(LucideIcons.wifiOff, OmColors.warn), findsOneWidget);
        final notFetched = inSheet(textShowing(_notFetched));
        expect(notFetched, findsOneWidget);
        expect(_textColor(tester, notFetched), OmColors.fg2);
        expect(
          tester.getTopLeft(message).dy,
          greaterThan(tester.getTopLeft(notFetched).dy),
          reason: 'the message sits under the token row',
        );

        // Reveal shows nothing.
        await tester.tap(_onTokenRow(tester, 'Reveal'), warnIfMissed: false);
        await rig.settle();
        expect(find.text('Hide'), findsNothing);
        expect(textContaining(_access), findsNothing);

        // The token row's Copy copies nothing.
        await _copyTokenRow(tester, rig);
        expect(rig.sensitive, isEmpty);
        expect(rig.clipboard.where((c) => c.contains(_access)), isEmpty);

        // No snippet Copy hands out the access token instead.
        for (final label in [copyDesktopConfigLabel, copyCodeCommandLabel]) {
          if (copyButton(label).evaluate().isEmpty) continue;
          await rig.copy(label);
        }
        expect(
          [
            ...rig.sensitive,
            ...rig.clipboard,
          ].where((c) => c.contains(_access)),
          isEmpty,
        );
        expect(rig.harness.tokens.tokens.containsKey(_agentId), isFalse);
        expect(textShowing(_accessLabel), findsNothing);
        expect(textShowing(_noticeTitle), findsNothing);
      },
    );
  });

  group('access token refused (AC 4)', () {
    testWidgets(
      'a 401 on the agent token request shows nas refused this computers access token',
      (tester) async {
        const stale = 'om217-stale-access-token-0000-1111';
        final rig = await _pump(
          tester,
          tokens: {agentsSheetServer.id: stale},
          server: _newServer(),
        );

        expect(rig.agentTokenGets(), 1);
        final message = inSheet(textShowing(_refused));
        expect(message, findsOneWidget);
        expect(_textColor(tester, message), OmColors.danger);
        expect(
          _icon(LucideIcons.triangleAlert, OmColors.danger),
          findsOneWidget,
        );
        expect(inSheet(textShowing(_notFetched)), findsOneWidget);
        expect(textShowing(_cantReach), findsNothing);
        expect(rig.harness.tokens.tokens.containsKey(_agentId), isFalse);

        await _copyTokenRow(tester, rig);
        expect(rig.sensitive.where((s) => s.contains(stale)), isEmpty);
        expect(textContaining(stale), findsNothing);
      },
    );
  });

  group('Claude Desktop config (AC 5)', () {
    testWidgets(
      'a Claude Desktop config holding the access token reads uses the access token and one holding the agent token reads set up',
      (tester) async {
        final reader = FakeClaudeConfigReader.contents(_hostedConfig(_access));
        final rig = await _pump(tester, reader: reader);
        await rig.settle();

        const stale =
            'Claude Desktop is set up for this vault as "memex-studio" · uses '
            'the access token — copy again to give it the agent token';
        final line = inSheet(textShowing(stale));
        expect(line, findsOneWidget);
        expect(_textColor(tester, line), OmColors.fg1);
        expect(_dotColor(tester), OmColors.warn);

        // The user pastes the copied entry and checks again.
        reader.result = ClaudeConfigContents(_hostedConfig(fakeAgentToken));
        await rig.tap(inSheet(find.text('Check again')));

        expect(
          inSheet(
            textShowing(
              'Claude Desktop is set up for this vault as "memex-studio"',
            ),
          ),
          findsOneWidget,
        );
        expect(textShowing(stale), findsNothing);
        expect(_dotColor(tester), OmColors.accent);
        expect(textContaining(fakeAgentToken), findsNothing);
        expect(textContaining(_access), findsNothing);
      },
    );

    testWidgets(
      'a config holding the access token while the agent token is kept offline still reads uses the access token',
      (tester) async {
        final kept = List.filled(8, 'cafe').join();
        await _pump(
          tester,
          tokens: {agentsSheetServer.id: _access, _agentId: kept},
          server: _newServer()..failure = FakeServerFailure.refused,
          reader: FakeClaudeConfigReader.contents(_hostedConfig(_access)),
        );

        expect(
          inSheet(textContaining('uses the access token — copy again')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'neither the access token nor the agent token reaches a provider a log or prefs across open detect reveal copy and close',
      (tester) async {
        final sentinelAgent =
            'SENTINEL217-agent-${List.filled(5, 'q7').join()}';
        const sentinelAccess = 'SENTINEL217-access-Vb7Lw2Np9Rt-c0de';
        final server = _newServer(accessToken: sentinelAccess)
          ..agentToken = sentinelAgent
          ..route(
            'GET',
            '/api/v1/agent-token',
            json: {'agent_token': sentinelAgent},
          );
        final secrets = [
          sentinelAgent.substring(0, sentinelAgent.length - 4),
          sentinelAccess.substring(0, sentinelAccess.length - 4),
        ];
        bool leaks(Object? v, [int depth = 0]) {
          if (v == null || depth > 6) return false;
          if (v is String) return secrets.any(v.contains);
          if (v is Iterable) return v.any((e) => leaks(e, depth + 1));
          if (v is Map) {
            return v.entries.any(
              (e) => leaks(e.key, depth + 1) || leaks(e.value, depth + 1),
            );
          }
          if (v is AsyncValue) {
            return leaks(v.valueOrNull, depth + 1) ||
                leaks(v.error, depth + 1) ||
                leaks('$v');
          }
          return leaks('$v');
        }

        final found = <String>[];
        final logs = <String>[];
        final oldDebugPrint = debugPrint;
        debugPrint = (String? m, {int? wrapWidth}) => logs.add(m ?? '');
        try {
          await runZoned(
            () async {
              final rig = await _pump(
                tester,
                tokens: {agentsSheetServer.id: sentinelAccess},
                server: server,
                reader: FakeClaudeConfigReader.contents(
                  _hostedConfig(sentinelAccess),
                ),
              );
              void check(String step) {
                for (final e in rig.container.getAllProviderElements()) {
                  Object? state;
                  try {
                    state = e.readSelf();
                  } catch (err) {
                    state = err;
                  }
                  if (leaks('${e.origin}') ||
                      leaks(e.origin.argument) ||
                      leaks(state)) {
                    found.add('$step: ${e.origin}');
                  }
                }
                for (final n
                    in find.semantics.byPredicate((_) => true).evaluate()) {
                  final d = n.getSemanticsData();
                  if (leaks(d.label) || leaks(d.value) || leaks(d.hint)) {
                    found.add('$step: semantics ${n.id}');
                  }
                }
              }

              expect(
                inSheet(textShowing(maskToken(sentinelAgent))),
                findsOneWidget,
                reason: 'the agent token was fetched and masked',
              );
              expect(
                inSheet(textContaining('uses the access token')),
                findsOneWidget,
              );
              check('open');
              await rig.tap(inSheet(find.text('Reveal')));
              expect(inSheet(textShowing(sentinelAgent)), findsOneWidget);
              check('revealed');
              await rig.tap(inSheet(find.text('Hide')));
              await rig.copy(copyDesktopConfigLabel);
              expect(rig.sensitive.single, contains(sentinelAgent));
              check('copied');
              await rig.closeSheet();
              check('closed');
              expect(
                await prefsEntriesContaining(secrets.first),
                isEmpty,
                reason: 'no prefs entry holds the agent token',
              );
              expect(await prefsEntriesContaining(secrets.last), isEmpty);
              expect(
                rig.harness.tokens.calls.where((c) => secrets.any(c.contains)),
                isEmpty,
              );
            },
            zoneSpecification: ZoneSpecification(
              print: (self, parent, zone, line) => logs.add(line),
            ),
          );
        } finally {
          debugPrint = oldDebugPrint;
        }
        expect(found, isEmpty);
        expect(logs.where((l) => secrets.any(l.contains)), isEmpty);
      },
    );
  });

  group('older server (AC 6)', () {
    testWidgets(
      'a 404 not_found on the agent token route keeps the access token labelled from this computers keychain with the update notice',
      (tester) async {
        // The rig's default server has no agent-token route: 404 not_found.
        final rig = await pumpConnect(
          tester,
          vault: agentsSheetHostedVault,
          tokens: {agentsSheetServer.id: _access},
          reader: FakeClaudeConfigReader.contents(_hostedConfig(_access)),
        );

        expect(rig.agentTokenGets(), 1);
        final label = inSheet(textShowing(_accessLabel));
        expect(label, findsOneWidget);
        expect(textShowing(_agentLabel), findsNothing);
        final title = inSheet(textShowing(_noticeTitle));
        expect(title, findsOneWidget);
        expect(inSheet(textContaining(_noticeBody)), findsOneWidget);
        expect(
          inSheet(
            textContaining(
              'After the update, copy them again and rotate the access token',
            ),
          ),
          findsOneWidget,
        );
        expect(_icon(LucideIcons.triangleAlert, OmColors.warn), findsOneWidget);
        expect(
          tester.getTopLeft(title).dy,
          lessThan(tester.getTopLeft(label).dy),
          reason: 'the notice sits above the token label',
        );

        expect(inSheet(textShowing(maskToken(_access))), findsOneWidget);
        expect(
          codeBlockText(tester, copyDesktopConfigLabel),
          _entry(MaskedTokenText(_access)),
        );
        expect(rig.harness.tokens.tokens.containsKey(_agentId), isFalse);
        expect(
          rig.harness.tokens.calls.where((c) => c.startsWith('write')),
          isEmpty,
        );

        // The access token is the right one here: no "uses the access token".
        expect(
          inSheet(
            textShowing(
              'Claude Desktop is set up for this vault as "memex-studio"',
            ),
          ),
          findsOneWidget,
        );
        expect(textContaining('uses the access token'), findsNothing);

        await rig.copy(copyDesktopConfigLabel);
        expect(rig.sensitive.last, _entry(RealTokenText(_access)));
        await rig.chooseClient('Claude Code');
        await rig.copy(copyCodeCommandLabel);
        expect(rig.sensitive.last, _code(RealTokenText(_access)));
        expect(rig.agentTokenGets(), 1, reason: 'copies send nothing');
      },
    );

    testWidgets(
      'an older server keeps the access token in the snippets even with an agent token kept from before',
      (tester) async {
        final rig = await pumpConnect(
          tester,
          vault: agentsSheetHostedVault,
          tokens: {
            agentsSheetServer.id: _access,
            _agentId: List.filled(8, '0ff1').join(),
          },
        );

        expect(inSheet(textShowing(_accessLabel)), findsOneWidget);
        expect(inSheet(textShowing(_noticeTitle)), findsOneWidget);
        await rig.copy(copyDesktopConfigLabel);
        expect(rig.sensitive, [_entry(RealTokenText(_access))]);
      },
    );

    testWidgets(
      'the older server notice and label fit a 520 px sheet without overflow',
      (tester) async {
        await pumpConnect(
          tester,
          vault: agentsSheetHostedVault,
          tokens: {agentsSheetServer.id: _access},
          size: const Size(552, 900),
        );
        expect(tester.takeException(), isNull);
        expect(inSheet(textShowing(_noticeTitle)), findsOneWidget);
        expect(inSheet(textShowing(_accessLabel)), findsOneWidget);
      },
    );
  });

  group('layout', () {
    testWidgets(
      'the agent token states do not overflow at narrow widths and large text',
      (tester) async {
        for (final (size, scale) in const <(Size, double)>[
          (Size(1000, 900), 1.5),
          (Size(480, 900), 1.0),
          (Size(480, 900), 1.5),
        ]) {
          for (final failure in [null, FakeServerFailure.refused]) {
            await pumpConnect(
              tester,
              vault: agentsSheetHostedVault,
              tokens: {agentsSheetServer.id: _access},
              server: _newServer()..failure = failure,
              size: size,
              textScale: scale,
            );
            final at = '$size at ${scale}x, failure $failure';
            expect(tester.takeException(), isNull, reason: at);
            expect(
              inSheet(textShowing(_agentLabel)),
              findsOneWidget,
              reason: at,
            );
          }
        }
      },
    );
  });

  group('answers other than the agent token (review r1)', () {
    testWidgets(
      'a 500 on the agent token request never turns the tab into the older server state',
      (tester) async {
        final server = _newServer()
          ..route(
            'GET',
            '/api/v1/agent-token',
            status: 500,
            body: '{"error":{"code":"internal","message":"boom"}}',
          );
        final rig = await _pump(tester, server: server);

        expect(rig.agentTokenGets(), 1);
        expect(inSheet(textShowing(_cantReach)), findsOneWidget);
        expect(textShowing(_accessLabel), findsNothing);
        expect(textShowing(_noticeTitle), findsNothing);
        expect(textShowing(_refused), findsNothing);
        for (final label in [copyDesktopConfigLabel, copyCodeCommandLabel]) {
          if (copyButton(label).evaluate().isEmpty) continue;
          await rig.copy(label);
        }
        await _copyTokenRow(tester, rig);
        expect(
          [
            ...rig.sensitive,
            ...rig.clipboard,
          ].where((c) => c.contains(_access)),
          isEmpty,
          reason: 'no Copy hands out the access token',
        );
        expect(rig.harness.tokens.tokens.containsKey(_agentId), isFalse);
      },
    );

    testWidgets(
      'a 500 on the agent token request with an agent token kept keeps handing out the kept one',
      (tester) async {
        final kept = List.filled(8, 'beef').join();
        final server = _newServer()
          ..route(
            'GET',
            '/api/v1/agent-token',
            status: 500,
            body: '{"error":{"code":"internal","message":"boom"}}',
          );
        final rig = await _pump(
          tester,
          tokens: {agentsSheetServer.id: _access, _agentId: kept},
          server: server,
        );

        expect(inSheet(textShowing(_agentLabel)), findsOneWidget);
        expect(inSheet(textShowing(maskToken(kept))), findsOneWidget);
        expect(textShowing(_cantReach), findsNothing);
        expect(textShowing(_accessLabel), findsNothing);
        expect(textShowing(_noticeTitle), findsNothing);
        await rig.copy(copyDesktopConfigLabel);
        expect(rig.sensitive, [_entry(RealTokenText(kept))]);
      },
    );

    testWidgets(
      'a 403 agent_token_not_allowed on the agent token request shows the refused message not the cant reach one',
      (tester) async {
        final server = _newServer()
          ..route(
            'GET',
            '/api/v1/agent-token',
            status: 403,
            body:
                '{"error":{"code":"agent_token_not_allowed",'
                '"message":"the agent token cannot be used here"}}',
          );
        final rig = await _pump(tester, server: server);

        expect(inSheet(textShowing(_refused)), findsOneWidget);
        expect(textShowing(_cantReach), findsNothing);
        expect(textShowing(_accessLabel), findsNothing);
        expect(textShowing(_noticeTitle), findsNothing);
        await _copyTokenRow(tester, rig);
        expect(rig.sensitive, isEmpty);
      },
    );
  });

  group('no access token at the open (review r1)', () {
    testWidgets(
      'with no access token at the open a Copy never carries the access token saved later',
      (tester) async {
        final rig = await _pump(tester, tokens: {});
        expect(inSheet(textShowing(_accessLabel)), findsOneWidget);
        expect(rig.agentTokenGets(), 0, reason: 'no access token to ask with');

        // The access token lands in the keychain with no event for the tab.
        rig.harness.tokens.tokens[agentsSheetServer.id] = _access;
        final calls = rig.harness.tokens.calls.length;
        for (final label in [copyDesktopConfigLabel, copyCodeCommandLabel]) {
          if (copyButton(label).evaluate().isEmpty) {
            await rig.chooseClient(
              label == copyDesktopConfigLabel
                  ? 'Claude Desktop'
                  : 'Claude Code',
            );
          }
          await rig.copy(label);
        }

        expect(rig.sensitive, isNotEmpty);
        expect(
          [
            ...rig.sensitive,
            ...rig.clipboard,
          ].where((c) => c.contains(_access)),
          isEmpty,
          reason: 'never the access token in an agent token place',
        );
        expect(
          _callsSince(rig, calls),
          isNot(contains('read ${agentsSheetServer.id}')),
          reason: 'the access entry is not read for a Copy',
        );
      },
    );

    testWidgets(
      'saving the access token through the Update token path opens the tab flow again and hands out the agent token',
      (tester) async {
        final rig = await _pump(tester, tokens: {});
        expect(rig.agentTokenGets(), 0);
        expect(inSheet(textShowing(_accessLabel)), findsOneWidget);

        await rig.container
            .read(settingsProvider.notifier)
            .updateServer(agentsSheetServer.id, token: _access);
        await rig.settle();

        expect(rig.agentTokenGets(), 1, reason: 'one GET after the update');
        expect(rig.harness.tokens.tokens[_agentId], fakeAgentToken);
        expect(inSheet(textShowing(_agentLabel)), findsOneWidget);
        expect(inSheet(textShowing(maskToken(fakeAgentToken))), findsOneWidget);
        expect(textShowing(_accessLabel), findsNothing);

        await rig.copy(copyDesktopConfigLabel);
        expect(rig.sensitive, [_entry(RealTokenText(fakeAgentToken))]);
      },
    );

    testWidgets(
      'editing the saved server without a new url while the access token is kept does not fetch again',
      (tester) async {
        final rig = await _pump(tester);
        expect(rig.agentTokenGets(), 1);

        await rig.container
            .read(settingsProvider.notifier)
            .updateServer(agentsSheetServer.id, name: 'renamed');
        await rig.settle();

        expect(rig.agentTokenGets(), 1, reason: 'the open flow ran once');
      },
    );

    testWidgets(
      'changing the saved server url while the tab is open fetches the agent token again',
      (tester) async {
        final rig = await _pump(tester);
        expect(rig.agentTokenGets(), 1);

        await rig.container
            .read(settingsProvider.notifier)
            .updateServer(agentsSheetServer.id, url: 'http://nas2.local:7878');
        await rig.settle();

        expect(rig.agentTokenGets(), 2, reason: 'a new url, a new ask');
        expect(rig.harness.tokens.tokens[_agentId], fakeAgentToken);
      },
    );

    testWidgets(
      'an agent token answer that lands after the server was removed is not kept',
      (tester) async {
        final server = _newServer()..hold();
        final rig = await _pump(tester, server: server);
        expect(rig.agentTokenGets(), 1, reason: 'the ask is in flight');

        await rig.container
            .read(settingsProvider.notifier)
            .removeServer(agentsSheetServer.id);
        server.release();
        await rig.settle();

        expect(
          rig.harness.tokens.tokens.containsKey(_agentId),
          isFalse,
          reason:
              'removing the server deleted its agent entry (P8); a late '
              'answer must not bring it back',
        );
        expect(
          rig.harness.tokens.calls.where((c) => c == 'write $_agentId'),
          isEmpty,
        );
      },
    );

    testWidgets(
      'a keychain write that fails for a new agent token shows and hands out the kept one',
      (tester) async {
        final kept = List.filled(8, 'f00d').join();
        final store = _AgentWriteFailsStore({
          agentsSheetServer.id: _access,
          _agentId: kept,
        });
        final rig = await _pump(
          tester,
          tokens: {agentsSheetServer.id: _access, _agentId: kept},
          overrides: [tokenStoreProvider.overrideWithValue(store)],
        );

        expect(rig.agentTokenGets(), 1);
        expect(inSheet(textShowing(maskToken(kept))), findsOneWidget);
        expect(textShowing(maskToken(fakeAgentToken)), findsNothing);
        await rig.copy(copyDesktopConfigLabel);
        expect(rig.sensitive, [_entry(RealTokenText(kept))]);
      },
    );
  });
}

/// A keychain whose write of an agent token entry always throws.
class _AgentWriteFailsStore extends FakeTokenStore {
  _AgentWriteFailsStore(super.initial);

  @override
  Future<void> write(String serverId, String token) async {
    if (serverId.endsWith('#agent')) throw StateError('keychain locked');
    return super.write(serverId, token);
  }
}
