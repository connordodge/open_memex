// WI #217 (U4, Spec #197 R63, R65-R67; ruling D17): `HostedClient
// .agentToken()`, the app's `GET /api/v1/agent-token` with the access token,
// through `serverRequest`. It never throws: Ok(token), TooOld (404
// `not_found`, R67), Unreachable or Unauthorized (401). Driven through the
// W0b fixtures (test/fixtures/api_v1/agent_token, compat/, errors/) on a
// FakeVaultServer; no network.
//
// API under test:
//   sealed class AgentTokenResult; AgentTokenOk(token), AgentTokenTooOld,
//       AgentTokenUnreachable, AgentTokenUnauthorized
//   Future<AgentTokenResult> HostedClient.agentToken()
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_client.dart';
import 'package:path/path.dart' as p;

import '../../support/api_fixtures.dart';
import '../../support/fake_clock.dart';
import '../../support/fake_vault_server.dart';

/// The fixture's agent token (agent_token/agent_token.json).
String _fixtureAgentToken() {
  final body = jsonDecode(
    File(p.join(apiV1FixturesDir, 'agent_token', 'agent_token.json'))
        .readAsStringSync(),
  ) as Map<String, Object?>;
  return body['agent_token']! as String;
}

/// The body of a W0b fixture file under `test/fixtures/api_v1/<path>`.
String _fixture(String path) =>
    File(p.join(apiV1FixturesDir, path)).readAsStringSync();

class _Wi217Env {
  _Wi217Env(this.container, this.clock, this.server);

  final ProviderContainer container;
  final FakeClock clock;
  final FakeVaultServer server;

  HostedClient client() => server.connect(container);

  HostedConnectionStatus? get status =>
      container.read(hostedConnectionStatusProvider(fakeServerId));

  /// The `GET /api/v1/agent-token` requests the client sent.
  List<String> get agentTokenGets => [
    for (final r in server.requests)
      if (r.url.path == '/api/v1/agent-token') '${r.method} ${r.url}',
  ];
}

_Wi217Env _env({bool newServer = true}) {
  final clock = FakeClock();
  final server = FakeVaultServer();
  if (newServer) server.serveDomain('agent_token');
  final container = ProviderContainer(
    overrides: [
      clockProvider.overrideWithValue(clock),
      utcOffsetProvider.overrideWithValue(() => const Duration(hours: 2)),
    ],
  );
  addTearDown(container.dispose);
  return _Wi217Env(container, clock, server);
}

void main() {
  test('agentToken sends one GET to /api/v1/agent-token with the access token and returns the agent token', () async {
    final env = _env();
    final result = await env.client().agentToken();

    expect(
      result,
      isA<AgentTokenOk>().having((r) => r.token, 'token', _fixtureAgentToken()),
    );
    expect(env.agentTokenGets, ['GET $fakeServerUrl/api/v1/agent-token']);
    final request = env.server.requests.single;
    expect(request.headers['authorization'], 'Bearer $fakeServerToken');
    expect(request.headers['x-memex-utc-offset'], '+02:00');
    expect(env.status, HostedConnectionStatus.connected);
  });

  test('agentToken returns whatever agent token the server answers', () async {
    // Built at run time, so the result is never a const the stub could hold.
    final rotated = List.filled(8, 'beef').join();
    final env = _env(newServer: false);
    env.server.route(
      'GET',
      '/api/v1/agent-token',
      json: {'agent_token': rotated},
    );

    final result = await env.client().agentToken();

    expect(
      result,
      isA<AgentTokenOk>().having((r) => r.token, 'token', rotated),
    );
    expect(env.agentTokenGets, hasLength(1));
  });

  test(
    'agentToken keeps the saved url path prefix and drops its trailing slashes',
    () async {
      final container = ProviderContainer(
        overrides: [
          clockProvider.overrideWithValue(FakeClock()),
          utcOffsetProvider.overrideWithValue(() => Duration.zero),
        ],
      );
      addTearDown(container.dispose);
      final server = FakeVaultServer(url: 'http://nas.local:7878/memex')
        ..serveDomain('agent_token');
      final client = server.connect(
        container,
        serverUrl: 'http://nas.local:7878/memex//',
      );

      final result = await client.agentToken();

      expect(result, isA<AgentTokenOk>());
      expect(
        server.requests.single.url.toString(),
        'http://nas.local:7878/memex/api/v1/agent-token',
      );
    },
  );

  test(
    'agentToken on an older server without the route returns too old',
    () async {
      // No agent_token rows: the fake answers the route with the no-route
      // 404 `not_found`, the body W0b's compat fixture pins.
      final env = _env(newServer: false);

      final result = await env.client().agentToken();

      expect(result, isA<AgentTokenTooOld>());
      expect(env.agentTokenGets, ['GET $fakeServerUrl/api/v1/agent-token']);
      expect(
        env.status,
        HostedConnectionStatus.connected,
        reason: 'an older server still answered',
      );
    },
  );

  test(
    'agentToken given the compat agent_token_not_found body returns too old',
    () async {
      final env = _env(newServer: false);
      env.server.route(
        'GET',
        '/api/v1/agent-token',
        status: 404,
        body: _fixture(p.join('compat', 'agent_token_not_found.json')),
      );

      final result = await env.client().agentToken();

      expect(result, isA<AgentTokenTooOld>());
      expect(env.agentTokenGets, hasLength(1));
    },
  );

  test(
    'agentToken with an access token the server refuses returns unauthorized',
    () async {
      final env = _env();
      final client = env.client();
      env.server.token = 'rotated-on-the-server';

      final result = await client.agentToken();

      expect(result, isA<AgentTokenUnauthorized>());
      expect(env.agentTokenGets, hasLength(1));
      expect(env.status, HostedConnectionStatus.tokenRejected);
    },
  );

  for (final (name, failure) in [
    (
      'agentToken on a refused connection returns unreachable',
      FakeServerFailure.refused,
    ),
    (
      'agentToken whose host lookup fails returns unreachable',
      FakeServerFailure.hostLookup,
    ),
    (
      'agentToken on a dropped connection returns unreachable',
      FakeServerFailure.drop,
    ),
  ]) {
    test(name, () async {
      final env = _env();
      env.server.failure = failure;

      final result = await env.client().agentToken();

      expect(result, isA<AgentTokenUnreachable>());
      expect(env.agentTokenGets, [
        'GET $fakeServerUrl/api/v1/agent-token',
      ], reason: 'the request was tried');
      expect(env.status, HostedConnectionStatus.unreachable);
    });
  }

  test('agentToken with no answer within 10 s returns unreachable', () async {
    final env = _env();
    env.server.failure = FakeServerFailure.timeout;
    AgentTokenResult? result;
    unawaited(env.client().agentToken().then((r) => result = r));
    await pumpEventQueue();
    expect(env.agentTokenGets, hasLength(1));
    env.clock.advance(const Duration(seconds: 9));
    await pumpEventQueue();
    expect(result, isNull, reason: 'still waiting at 9 s');
    env.clock.advance(const Duration(seconds: 1));
    await pumpEventQueue();
    expect(result, isA<AgentTokenUnreachable>());
    expect(env.status, HostedConnectionStatus.unreachable);
  });

  // Answers that carry no usable agent token are never Ok, and never throw.
  // Only a 401 and a 403 agent_token_not_allowed are answers that refuse the
  // saved token; every other one is unreachable, never too old (which would
  // hand agents the access token).
  for (final (name, status, body) in [
    (
      'agentToken given a 500 never returns a token',
      500,
      '{"error":{"code":"internal","message":"boom"}}',
    ),
    (
      'agentToken given a 200 body without agent_token never returns a token',
      200,
      '{"token":"0123456789abcdef"}',
    ),
    (
      'agentToken given a non string agent_token never returns a token',
      200,
      '{"agent_token":12345}',
    ),
    (
      'agentToken given an empty agent_token never returns a token',
      200,
      '{"agent_token":""}',
    ),
    (
      'agentToken given a non JSON body never returns a token',
      200,
      '<html>router</html>',
    ),
    (
      'agentToken refused with agent_token_not_allowed never returns a token',
      403,
      _fixture(p.join('errors', 'agent_token_not_allowed.json')),
    ),
  ]) {
    test(name, () async {
      final env = _env(newServer: false);
      env.server.route(
        'GET',
        '/api/v1/agent-token',
        status: status,
        body: body,
      );

      final result = await env.client().agentToken();

      expect(result, isNot(isA<AgentTokenOk>()), reason: body);
      if (status == 403) {
        expect(
          result,
          isA<AgentTokenUnauthorized>(),
          reason:
              'the saved token is itself the agent token: the server '
              'answered and refused it',
        );
      } else {
        expect(result, isA<AgentTokenUnreachable>(), reason: body);
      }
      expect(env.agentTokenGets, [
        'GET $fakeServerUrl/api/v1/agent-token',
      ], reason: 'the request was sent');
    });
  }

  test(
    'a fetched agent token never appears in a print or a debug line',
    () async {
      final logs = <String>[];
      final sentinel = 'SENTINEL217-${List.filled(6, 'a1b2').join()}';
      await runZoned(
        () async {
          final env = _env(newServer: false);
          env.server.route(
            'GET',
            '/api/v1/agent-token',
            json: {'agent_token': sentinel},
          );
          final result = await env.client().agentToken();
          expect(
            result,
            isA<AgentTokenOk>().having((r) => r.token, 'token', sentinel),
          );
          expect('$result', isNot(contains(sentinel)));
        },
        zoneSpecification: ZoneSpecification(
          print: (self, parent, zone, line) => logs.add(line),
        ),
      );
      expect(logs.where((l) => l.contains(sentinel)), isEmpty);
    },
  );
}
