// WI #365 (B3, Spec #349 D6, lead ruling Q1): the open hosted vault's server
// features stay current. An offline open starts with none (no probe
// answered); each later probeServer of the SESSION's client that connects
// replaces them (hostedSessionFeaturesProvider -> serverFeaturesProvider ->
// mindMapSupportProvider); a probe that does not connect leaves them; a probe
// of any other client, or of an earlier session's client, changes nothing; a
// new open starts again from its own features. The session object itself is
// never replaced (the vault's composite access stays the same).
// Real open paths against FakeVaultServers (test/support/hosted_harness.dart).
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:open_memex_app/src/state/mind_map_support.dart';
import 'package:open_memex_app/src/state/vault_access_state.dart';
import 'package:open_memex_app/src/state/vault_open_controller.dart';
import 'package:open_memex_app/src/state/vault_open_hosted.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_client.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_vault_access.dart';

import '../support/api_fixtures.dart';
import '../support/fake_vault_server.dart';
import '../support/hosted_harness.dart';

final _wi365RefProvider = Provider<Ref>((ref) => ref);

/// A saved server `nas` serving [features] on its info.
HostedServerFixture _wi365Nas(List<String>? features) =>
    HostedServerFixture()..server.features = features;

/// A harness with `nas` opened offline: its server refuses every connection
/// and lists its features, which the offline open must not learn.
Future<HostedHarness> _wi365Offline(HostedServerFixture nas) async {
  nas.server.failure = FakeServerFailure.refused;
  final h = await hostedContainer(servers: [nas]);
  final outcome = await openHostedVaultOffline(
    h.read(_wi365RefProvider),
    seedHostedRef,
  );
  expect(outcome, isA<VaultOpened>());
  return h;
}

HostedClient _wi365SessionClient(HostedHarness h) =>
    h.read(hostedSessionProvider)!.client;

/// The `GET /api/v1/info` probes [nas] has received (the vault info route,
/// `/vaults/<name>/api/v1/info`, is not one).
int _wi365Probes(HostedServerFixture nas) => nas.server.requests
    .where(
      (r) =>
          r.method == 'GET' &&
          r.url.path.endsWith('/api/v1/info') &&
          !r.url.path.contains('/vaults/'),
    )
    .length;

/// A vault read through the session client, whose answer or failure the test
/// ignores: the request the server answers (or refuses) after an offline open.
Future<void> _wi365Read(HostedHarness h) async {
  try {
    await _wi365SessionClient(h)
        .vaultRequest('GET', seedVaultName, '/info', operation: 'read vault');
  } on Object {
    // Only the client's reaction to the answer matters.
  }
}

http.Response _wi365Info(http.Request request, List<String> features) =>
    fakeJsonResponse(request, 200, {
      'api_version': kApiVersion,
      'server_version': '0.11.0',
      'features': features,
    });

void main() {
  group('offline open then a later probe (Q1)', () {
    test('an offline open has no server features and a later connected probe of its client supplies them without replacing the session', () async {
      final nas = _wi365Nas(['mind_maps', 'canvas_edits']);
      final h = await _wi365Offline(nas);
      final session = h.read(hostedSessionProvider);
      final access = h.read(vaultAccessProvider);

      expect(h.read(serverFeaturesProvider), isEmpty);
      expect(h.read(mindMapSupportProvider), isFalse);

      nas.server.failure = null;
      final probe = await _wi365SessionClient(h).probeServer();

      expect(probe.features, ['mind_maps', 'canvas_edits']);
      expect(h.read(serverFeaturesProvider), {'mind_maps', 'canvas_edits'});
      expect(h.read(mindMapSupportProvider), isTrue);
      expect(identical(h.read(hostedSessionProvider), session), isTrue);
      expect(identical(h.read(vaultAccessProvider), access), isTrue);
    });

    test('a later refused probe keeps the features an earlier connected probe supplied', () async {
      final nas = _wi365Nas(['mind_maps']);
      final h = await _wi365Offline(nas);
      nas.server.failure = null;
      await _wi365SessionClient(h).probeServer();
      expect(h.read(mindMapSupportProvider), isTrue);

      nas.server.failure = FakeServerFailure.refused;
      final probe = await _wi365SessionClient(h).probeServer();

      expect(probe.kind, ServerProbeKind.unreachable);
      expect(h.read(serverFeaturesProvider), {'mind_maps'});
      expect(h.read(mindMapSupportProvider), isTrue);
    });

    test(
      'a later probe answered by a non-memex page keeps the features',
      () async {
        final nas = _wi365Nas(['mind_maps']);
        final h = await _wi365Offline(nas);
        nas.server.failure = null;
        await _wi365SessionClient(h).probeServer();

        nas.server.servesHtml = true;
        final probe = await _wi365SessionClient(h).probeServer();

        expect(probe.kind, ServerProbeKind.notMemex);
        expect(h.read(serverFeaturesProvider), {'mind_maps'});
        expect(h.read(mindMapSupportProvider), isTrue);
      },
    );

    test(
      'a later connected probe whose info lists no features clears them',
      () async {
        final nas = _wi365Nas(['mind_maps']);
        final h = await _wi365Offline(nas);
        nas.server.failure = null;
        await _wi365SessionClient(h).probeServer();
        expect(h.read(mindMapSupportProvider), isTrue);

        nas.server.features = null;
        final probe = await _wi365SessionClient(h).probeServer();

        expect(probe.kind, ServerProbeKind.connected);
        expect(h.read(serverFeaturesProvider), isEmpty);
        expect(h.read(mindMapSupportProvider), isFalse);
      },
    );

    test('a connected probe of a client that is not the session client changes nothing', () async {
      final nas = _wi365Nas(['mind_maps']);
      final h = await _wi365Offline(nas);
      nas.server.failure = null;
      final stranger = HostedClient(
        h.read(_wi365RefProvider),
        serverId: nas.id,
        serverName: nas.name,
        serverUrl: nas.saved.url,
        accessToken: nas.server.token,
        httpClient: h.read(hostedHttpClientProvider),
      );

      final probe = await stranger.probeServer();

      expect(probe.kind, ServerProbeKind.connected);
      expect(h.read(serverFeaturesProvider), isEmpty);
      expect(h.read(mindMapSupportProvider), isFalse);
    });
  });

  group('a new session starts from its own features (Q1)', () {
    test('a probe of an earlier sessions client is ignored once a new open replaced the session', () async {
      final nas = _wi365Nas(['mind_maps']);
      final h = await _wi365Offline(nas);
      final earlier = _wi365SessionClient(h);

      // A second offline open builds a new session and client.
      final again = await openHostedVaultOffline(
        h.read(_wi365RefProvider),
        seedHostedRef,
      );
      expect(again, isA<VaultOpened>());
      expect(identical(_wi365SessionClient(h), earlier), isFalse);

      nas.server.failure = null;
      await earlier.probeServer();

      expect(h.read(serverFeaturesProvider), isEmpty);
      expect(h.read(mindMapSupportProvider), isFalse);
    });

    test('a connected open after an offline one replaces the refreshed features with its own', () async {
      final nas = _wi365Nas(['mind_maps']);
      final h = await _wi365Offline(nas);
      nas.server.failure = null;
      await _wi365SessionClient(h).probeServer();
      expect(h.read(mindMapSupportProvider), isTrue);

      nas.server.features = ['canvas_edits'];
      expect(await h.controller.openVault(seedHostedRef), isA<VaultOpened>());

      expect(h.read(serverFeaturesProvider), {'canvas_edits'});
      expect(h.read(mindMapSupportProvider), isFalse);
    });

    test('a connected open then a later probe whose server dropped mind_maps updates the features', () async {
      final nas = _wi365Nas(['mind_maps']);
      final h = await hostedContainer(servers: [nas]);
      expect(await h.controller.openVault(seedHostedRef), isA<VaultOpened>());
      expect(h.read(mindMapSupportProvider), isTrue);

      nas.server.features = ['canvas_edits'];
      await _wi365SessionClient(h).probeServer();

      expect(h.read(serverFeaturesProvider), {'canvas_edits'});
      expect(h.read(mindMapSupportProvider), isFalse);
    });
  });

  group('an offline open probes by itself once its server answers (Q1)', () {
    test('an offline open whose server then answers a read probes once and supports mind maps', () async {
      final nas = _wi365Nas(['mind_maps']);
      final h = await _wi365Offline(nas);
      final before = _wi365Probes(nas);
      expect(h.read(mindMapSupportProvider), isFalse);

      nas.server.failure = null;
      await _wi365Read(h);
      await pumpEventQueue();

      expect(_wi365Probes(nas), before + 1);
      expect(h.read(serverFeaturesProvider), {'mind_maps'});
      expect(h.read(mindMapSupportProvider), isTrue);

      // The probe was answered: later answered reads do not probe again.
      await _wi365Read(h);
      await _wi365Read(h);
      await pumpEventQueue();
      expect(_wi365Probes(nas), before + 1);
    });

    test('a read while the server still refuses sends no probe and a later answered read does', () async {
      final nas = _wi365Nas(['mind_maps']);
      final h = await _wi365Offline(nas);
      final before = _wi365Probes(nas);

      await _wi365Read(h);
      await _wi365Read(h);
      await pumpEventQueue();

      expect(_wi365Probes(nas), before);
      expect(h.read(mindMapSupportProvider), isFalse);

      nas.server.failure = null;
      await _wi365Read(h);
      await pumpEventQueue();

      expect(_wi365Probes(nas), before + 1);
      expect(h.read(mindMapSupportProvider), isTrue);
    });

    test(
      'an apiMismatch answer to the automatic probe stops further probes',
      () async {
        final nas = _wi365Nas(['mind_maps']);
        final h = await _wi365Offline(nas);
        final before = _wi365Probes(nas);
        nas.server.route(
          'GET',
          '/api/v1/info',
          json: {'api_version': kApiVersion + 1, 'server_version': '9.0.0'},
        );
        nas.server.failure = null;

        await _wi365Read(h);
        await pumpEventQueue();
        expect(_wi365Probes(nas), before + 1);

        await _wi365Read(h);
        await _wi365Read(h);
        await pumpEventQueue();

        expect(_wi365Probes(nas), before + 1);
        expect(h.read(serverFeaturesProvider), isEmpty);
        expect(h.read(mindMapSupportProvider), isFalse);
      },
    );

    test(
      'a probe that got no answer is retried by the next answered read',
      () async {
        final nas = _wi365Nas(['mind_maps']);
        final h = await _wi365Offline(nas);
        final before = _wi365Probes(nas);
        nas.server.failure = null;
        var infoAnswers = 0;
        nas.server.onRequest = (request) {
          final isProbe =
              request.url.path.endsWith('/api/v1/info') &&
              !request.url.path.contains('/vaults/');
          if (!isProbe || infoAnswers++ > 0) return null;
          return Future.error(
            fakeTransportException(FakeServerFailure.drop, request.url)!,
          );
        };

        await _wi365Read(h);
        await pumpEventQueue();
        expect(_wi365Probes(nas), before + 1);
        expect(h.read(mindMapSupportProvider), isFalse);

        await _wi365Read(h);
        await pumpEventQueue();

        expect(_wi365Probes(nas), before + 2);
        expect(h.read(mindMapSupportProvider), isTrue);
      },
    );

    test('reads answered while the automatic probe is still waiting start no second probe', () async {
      final nas = _wi365Nas(['mind_maps']);
      final h = await _wi365Offline(nas);
      final before = _wi365Probes(nas);
      nas.server.failure = null;
      final held = Completer<http.Response>();
      late http.Request heldRequest;
      nas.server.onRequest = (request) {
        final isProbe =
            request.url.path.endsWith('/api/v1/info') &&
            !request.url.path.contains('/vaults/');
        if (!isProbe) return null;
        heldRequest = request;
        return held.future;
      };

      await _wi365Read(h);
      await pumpEventQueue();
      await _wi365Read(h);
      await _wi365Read(h);
      await pumpEventQueue();

      expect(_wi365Probes(nas), before + 1);
      expect(h.read(mindMapSupportProvider), isFalse);

      held.complete(_wi365Info(heldRequest, ['mind_maps']));
      await pumpEventQueue();

      expect(_wi365Probes(nas), before + 1);
      expect(h.read(mindMapSupportProvider), isTrue);
    });

    test(
      'an offline open whose server then answers a raw download probes once',
      () async {
        final nas = _wi365Nas(['mind_maps']);
        final h = await _wi365Offline(nas);
        final before = _wi365Probes(nas);
        nas.server.failure = null;

        try {
          await _wi365SessionClient(h).downloadBytes(
            seedVaultName,
            '/info',
            operation: 'download',
            expectedBytes: 10,
          );
        } on Object {
          // Only the client's reaction to the answer matters.
        }
        await pumpEventQueue();

        expect(_wi365Probes(nas), before + 1);
        expect(h.read(mindMapSupportProvider), isTrue);
      },
    );

    test('reads after a connected open never probe', () async {
      final nas = _wi365Nas(['mind_maps']);
      final h = await hostedContainer(servers: [nas]);
      expect(await h.controller.openVault(seedHostedRef), isA<VaultOpened>());
      final before = _wi365Probes(nas);

      await _wi365Read(h);
      await _wi365Read(h);
      await pumpEventQueue();

      expect(_wi365Probes(nas), before);
      expect(h.read(mindMapSupportProvider), isTrue);
    });
  });

  group('an offline open after a probe of its URL (edit-URL Save, Q1)', () {
    test('an offline open whose URL newest probe connected supports mind maps at once and sends no probe on an answered read', () async {
      final nas = _wi365Nas(['mind_maps']);
      final h = await hostedContainer(servers: [nas]);
      // A connected open probes the URL, as the edit-URL Save's probe does.
      expect(await h.controller.openVault(seedHostedRef), isA<VaultOpened>());
      await _wi365SessionClient(h).probeServer();
      final before = _wi365Probes(nas);

      final outcome = await openHostedVaultOffline(
        h.read(_wi365RefProvider),
        seedHostedRef,
      );

      expect(outcome, isA<VaultOpened>());
      expect(h.read(serverFeaturesProvider), {'mind_maps'});
      expect(h.read(mindMapSupportProvider), isTrue);
      await _wi365Read(h);
      await _wi365Read(h);
      await pumpEventQueue();
      expect(_wi365Probes(nas), before);
    });

    test('an offline open whose URL newest probe was unreachable has no features and probes on the first answered read', () async {
      final nas = _wi365Nas(['mind_maps']);
      final h = await hostedContainer(servers: [nas]);
      expect(await h.controller.openVault(seedHostedRef), isA<VaultOpened>());
      final probing = _wi365SessionClient(h);
      expect((await probing.probeServer()).kind, ServerProbeKind.connected);
      nas.server.failure = FakeServerFailure.refused;
      expect((await probing.probeServer()).kind, ServerProbeKind.unreachable);

      final outcome = await openHostedVaultOffline(
        h.read(_wi365RefProvider),
        seedHostedRef,
      );
      expect(outcome, isA<VaultOpened>());
      expect(h.read(serverFeaturesProvider), isEmpty);
      expect(h.read(mindMapSupportProvider), isFalse);

      nas.server.failure = null;
      final before = _wi365Probes(nas);
      await _wi365Read(h);
      await pumpEventQueue();

      expect(_wi365Probes(nas), before + 1);
      expect(h.read(mindMapSupportProvider), isTrue);
    });
  });
}
