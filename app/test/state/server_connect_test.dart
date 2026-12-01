// WI #252 (A3, ruling D14, Spec #248 Req 11, 14): the shared connect logic in
// state/server_connect.dart. `httpServerHost` and `savedServerMatching` are
// the desktop connect dialog's rules, extracted; the dialog delegates to
// them. `probeAndSave` probes first and saves only on a connected probe: a
// URL already saved (after normalizeServerUrl) gets its token replaced
// through updateServer and keeps its id and name (never saveServer, which
// renames); a new URL is added once. Its URL-edit variant
// (`probeAndUpdateUrl`, for #256) keeps the id, name and token.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/hosted_identity.dart';
import 'package:open_memex_app/src/state/server_connect.dart';
import 'package:open_memex_app/src/state/settings.dart';
import 'package:open_memex_app/src/state/token_store.dart';
import 'package:open_memex_app/src/state/vault_open_controller.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_client.dart';
import 'package:path/path.dart' as p;

import '../support/fake_vault_server.dart';
import '../support/mobile_pump.dart';
import '../support/token_store_fakes.dart';

/// Another invented Tailscale address.
const _otherUrl = 'http://100.101.102.104:7878';

const _rotated = 'rotated-access-token-252';

/// A first-launch container with an unsaved fake server at [url].
Future<(MobileRig, FakeVaultServer)> _firstLaunch({
  String url = mobileServerUrl,
}) async {
  final rig = await mobileContainer();
  final server = mobileServer(url: url).server;
  rig.router.servers.add(server);
  return (rig, server);
}

int _infoProbes(FakeVaultServer s) => s.requests
    .where((r) => r.method == 'GET' && r.url.path == '/api/v1/info')
    .length;

List<String> _writes(MobileRig rig) =>
    rig.tokens.calls.where((c) => c.startsWith('write')).toList();

ServerConnect _connect(MobileRig rig) => rig.read(serverConnectProvider);

/// A token store whose reads fail (a locked keychain).
class _Wi252FailingReadTokenStore extends FakeTokenStore {
  _Wi252FailingReadTokenStore(super.initial);

  @override
  Future<String?> read(String serverId) async => throw StateError('locked');
}

void main() {
  group('AC17 httpServerHost', () {
    for (final (url, host) in [
      ('http://100.101.102.103:7878', '100.101.102.103'),
      ('https://nas.local', 'nas.local'),
      ('  http://nas.local:7878/  ', 'nas.local'),
      ('HTTPS://nas.local:7878', 'nas.local'),
      ('ftp://nas.local', null),
      ('nas.local:7878', null),
      ('100.101.102.103:7878', null),
      ('http://', null),
      ('', null),
      ('openmemex://connect?server=x', null),
    ]) {
      test('httpServerHost of "$url" is $host', () {
        // Built from a run-time value so the call is not folded away.
        final input = [url].single;
        expect(httpServerHost(input), host);
      });
    }

    test('httpServerHost returns the host of an http or https URL', () {
      expect(httpServerHost(mobileServerUrl), '100.101.102.103');
      expect(httpServerHost('https://nas.local/'), 'nas.local');
    });
  });

  group('AC17 savedServerMatching', () {
    const nas = SavedServer(id: 'srv-nas', name: 'nas', url: mobileServerUrl);
    const office = SavedServer(
      id: 'srv-office',
      name: 'office',
      url: 'http://office.local:7878',
    );

    test('savedServerMatching finds the saved server whose URL matches after normalizeServerUrl', () {
      final servers = [office, nas];
      expect(savedServerMatching(servers, mobileServerUrl), same(nas));
      expect(savedServerMatching(servers, '$mobileServerUrl/'), same(nas));
      expect(
        savedServerMatching(servers, 'HTTP://Office.Local:7878'),
        same(office),
      );
      expect(
        savedServerMatching(servers, '  http://office.local:7878/  '),
        same(office),
      );
    });

    test('savedServerMatching returns null when no saved URL matches', () {
      final servers = [office, nas];
      expect(
        savedServerMatching(servers, 'http://100.101.102.103:7879'),
        isNull,
      );
      expect(
        savedServerMatching(servers, 'https://100.101.102.103:7878'),
        isNull,
      );
      expect(savedServerMatching(const [], mobileServerUrl), isNull);
    });

    test('savedServerMatching picks the last of two matching servers', () {
      final twin = SavedServer(
        id: 'srv-twin',
        name: 'twin',
        url: '${[mobileServerUrl].single}/',
      );
      expect(savedServerMatching([nas, twin], mobileServerUrl), same(twin));
      expect(savedServerMatching([twin, nas], mobileServerUrl), same(nas));
    });

    test('the desktop connect dialog delegates to httpServerHost and savedServerMatching', () {
      final source = File(
        p.join('lib', 'src', 'widgets', 'hosted', 'connect_server_dialog.dart'),
      ).readAsStringSync();
      final code = source
          .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
          .replaceAll(RegExp(r'//[^\n]*'), '');
      expect(code, contains('state/server_connect.dart'));
      expect(code, contains('httpServerHost('));
      expect(code, contains('savedServerMatching('));
      expect(
        code,
        isNot(contains('_httpHost(')),
        reason: 'the private copy of the host rule is gone',
      );
      expect(
        code,
        isNot(contains('normalizeServerUrl(s.url)')),
        reason: 'the saved-URL loop is gone',
      );
    });
  });

  group('AC14 probeAndSave saves', () {
    test('probeAndSave for a saved URL replaces its token through updateServer and keeps its id and name', () async {
      final rig = await mobileContainer(servers: [mobileServer()]);
      final server = rig.servers.single.server..token = _rotated;

      final outcome = await _connect(rig).probeAndSave(
        url: 'HTTP://100.101.102.103:7878/',
        token: _rotated,
        name: 'office',
      );

      expect(outcome, isA<ConnectSaved>());
      final saved = (outcome as ConnectSaved).server;
      expect(saved.id, fakeServerId);
      expect(saved.name, 'nas', reason: 'the saved name is kept');
      final servers = rig.settings.savedServers;
      expect(servers, hasLength(1));
      expect(servers.single.id, fakeServerId);
      expect(servers.single.name, 'nas');
      expect(servers.single.url, mobileServerUrl);
      expect(rig.tokens.tokens[fakeServerId], _rotated);
      expect(_writes(rig), ['write $fakeServerId']);
      expect(_infoProbes(server), 1);
      expect(
        server.requests.single.headers['authorization'],
        'Bearer $_rotated',
      );
    });

    test('probeAndSave for a new URL adds exactly one server under the given name with its token', () async {
      final (rig, server) = await _firstLaunch();

      final outcome = await _connect(
        rig,
      ).probeAndSave(url: mobileServerUrl, token: fakeServerToken, name: 'nas');

      expect(outcome, isA<ConnectSaved>());
      final servers = rig.settings.savedServers;
      expect(servers, hasLength(1));
      final saved = servers.single;
      expect((outcome as ConnectSaved).server.id, saved.id);
      expect(saved.name, 'nas');
      expect(normalizeServerUrl(saved.url), mobileServerUrl);
      expect(rig.tokens.tokens[saved.id], fakeServerToken);
      expect(_infoProbes(server), 1);
      expect(await prefsEntriesContaining(fakeServerToken), isEmpty);
    });

    test(
      'probeAndSave with no name names a new server after its host',
      () async {
        final (rig, _) = await _firstLaunch();

        await _connect(rig)
            .probeAndSave(url: mobileServerUrl, token: fakeServerToken);

        expect(rig.settings.savedServers.single.name, '100.101.102.103');
      },
    );

    test(
      'probeAndSave with a blank name names a new server after its host',
      () async {
        final (rig, _) = await _firstLaunch();

        await _connect(rig).probeAndSave(
          url: mobileServerUrl,
          token: fakeServerToken,
          name: '  ',
        );

        expect(rig.settings.savedServers.single.name, '100.101.102.103');
      },
    );

    test('probeAndSave twice for the same new URL keeps one server and its first name', () async {
      final (rig, server) = await _firstLaunch();
      final connect = _connect(rig);

      await connect.probeAndSave(
        url: mobileServerUrl,
        token: fakeServerToken,
        name: 'nas',
      );
      final id = rig.settings.savedServers.single.id;
      server.token = _rotated;
      final again = await connect.probeAndSave(
        url: '$mobileServerUrl/',
        token: _rotated,
        name: 'other',
      );

      expect((again as ConnectSaved).server.id, id);
      expect(rig.settings.savedServers, hasLength(1));
      expect(rig.settings.savedServers.single.name, 'nas');
      expect(rig.tokens.tokens[id], _rotated);
      expect(_infoProbes(server), 2);
    });
  });

  group('AC14 probeAndSave contracts (verify round 2)', () {
    test(
      'probeAndSave replacing a saved token hands it to the open vault session',
      () async {
        final rig = await mobileContainer(servers: [mobileServer()]);
        final server = rig.servers.single.server;
        await rig.read(vaultOpenControllerProvider).openVault(mobileHomeRef);
        final client = rig.read(hostedClientForServerProvider(fakeServerId))!;
        server.token = _rotated;

        final outcome = await _connect(rig)
            .probeAndSave(url: mobileServerUrl, token: _rotated, name: 'nas');

        expect(outcome, isA<ConnectSaved>());
        final before = server.requests.length;
        await client.probeServer();
        expect(
          [
            for (final r in server.requests.skip(before))
              r.headers['authorization'],
          ],
          ['Bearer $_rotated'],
          reason: 'the open session sends the new token, not the old one',
        );
        expect(
          rig.read(hostedConnectionStatusProvider(fakeServerId)),
          HostedConnectionStatus.connected,
        );
      },
    );

    test('probeAndSave for a new URL leaves the open vault session on its own token', () async {
      final rig = await mobileContainer(servers: [mobileServer()]);
      final server = rig.servers.single.server;
      await rig.read(vaultOpenControllerProvider).openVault(mobileHomeRef);
      final other = mobileServer(url: _otherUrl).server;
      rig.router.servers.add(other);
      final before = server.requests.length;

      await _connect(rig)
          .probeAndSave(url: _otherUrl, token: fakeServerToken, name: 'second');

      expect(rig.settings.savedServers, hasLength(2));
      expect(server.requests, hasLength(before), reason: 'nas was not touched');
    });

    test('probeAndSave never calls saveServer for a saved URL, even when it was saved while the probe ran', () async {
      final (rig, server) = await _firstLaunch();
      server.hold();

      final pending = _connect(
        rig,
      ).probeAndSave(url: mobileServerUrl, token: fakeServerToken, name: 'nas');
      await Future<void>.delayed(Duration.zero);
      // Meanwhile another path (an incoming link, say) saved this URL.
      final office = await rig
          .read(settingsProvider.notifier)
          .saveServer(
            name: 'office',
            url: mobileServerUrl,
            token: 'older-access-token-252',
          );
      server.release();
      final outcome = await pending;

      expect(outcome, isA<ConnectSaved>());
      final servers = rig.settings.savedServers;
      expect(servers, hasLength(1), reason: 'no duplicate');
      expect(servers.single.id, office.id);
      expect(
        servers.single.name,
        'office',
        reason: 'updateServer keeps the name; saveServer would rename it',
      );
      expect((outcome as ConnectSaved).server.name, 'office');
      expect(rig.tokens.tokens[office.id], fakeServerToken);
    });
  });

  group('AC15 probe before save', () {
    for (final (name, arrange, kind, token) in [
      (
        'probeAndSave with a rejected token writes nothing',
        (FakeVaultServer s) {},
        ServerProbeKind.unauthorized,
        'wrong-access-token-252',
      ),
      (
        'probeAndSave with an unreachable server writes nothing',
        (FakeVaultServer s) => s.failure = FakeServerFailure.refused,
        ServerProbeKind.unreachable,
        fakeServerToken,
      ),
      (
        'probeAndSave with a server that is not memex writes nothing',
        (FakeVaultServer s) => s.servesHtml = true,
        ServerProbeKind.notMemex,
        fakeServerToken,
      ),
      (
        'probeAndSave with an incompatible API version writes nothing',
        (FakeVaultServer s) => s.route(
          'GET',
          '/api/v1/info',
          json: {'api_version': kApiVersion + 1, 'server_version': '9.0.0'},
        ),
        ServerProbeKind.apiMismatch,
        fakeServerToken,
      ),
      (
        'probeAndSave with the agent token writes nothing',
        (FakeVaultServer s) {},
        ServerProbeKind.agentToken,
        fakeAgentToken,
      ),
    ]) {
      test(name, () async {
        final (rig, server) = await _firstLaunch();
        arrange(server);

        final outcome = await _connect(rig)
            .probeAndSave(url: mobileServerUrl, token: token, name: 'nas');

        expect(outcome, isA<ConnectProbeFailed>());
        expect((outcome as ConnectProbeFailed).probe.kind, kind);
        expect(_infoProbes(server), 1, reason: 'it probed first');
        expect(rig.settings.savedServers, isEmpty);
        expect(_writes(rig), isEmpty);
        expect(rig.tokens.tokens, isEmpty);
        expect(await prefsEntriesContaining(token), isEmpty);
      });
    }

    test(
      'probeAndSave with a failed probe on a saved URL keeps its old token',
      () async {
        final rig = await mobileContainer(servers: [mobileServer()]);
        final server = rig.servers.single.server;

        final outcome = await _connect(rig).probeAndSave(
          url: mobileServerUrl,
          token: 'wrong-access-token-252',
          name: 'nas',
        );

        expect(
          (outcome as ConnectProbeFailed).probe.kind,
          ServerProbeKind.unauthorized,
        );
        expect(_infoProbes(server), 1);
        expect(rig.tokens.tokens[fakeServerId], fakeServerToken);
        expect(_writes(rig), isEmpty);
        expect(rig.settings.savedServers.single.name, 'nas');
        expect(rig.settings.savedServers.single.url, mobileServerUrl);
      },
    );

    for (final url in [
      'ftp://100.101.102.103:7878',
      '100.101.102.103:7878',
      'http://',
      '',
    ]) {
      test(
        'probeAndSave with the URL "$url" sends nothing and saves nothing',
        () async {
          final (rig, server) = await _firstLaunch();

          final outcome = await _connect(rig)
              .probeAndSave(url: url, token: fakeServerToken, name: 'nas');

          expect(outcome, isA<ConnectBadUrl>());
          expect(rig.router.sent, isEmpty);
          expect(server.requests, isEmpty);
          expect(rig.settings.savedServers, isEmpty);
          expect(_writes(rig), isEmpty);
        },
      );
    }
  });

  group('AC14 probeAndUpdateUrl, the URL-edit variant', () {
    test('probeAndUpdateUrl probes the new URL with the stored token and saves only the URL', () async {
      final rig = await mobileContainer(servers: [mobileServer()]);
      final old = rig.servers.single.server;
      final moved = mobileServer(url: _otherUrl).server;
      rig.router.servers.add(moved);

      final outcome = await _connect(rig)
          .probeAndUpdateUrl(fakeServerId, url: _otherUrl);

      expect(outcome, isA<ConnectSaved>());
      expect((outcome as ConnectSaved).server.id, fakeServerId);
      final saved = rig.settings.savedServers.single;
      expect(saved.id, fakeServerId);
      expect(saved.name, 'nas');
      expect(normalizeServerUrl(saved.url), _otherUrl);
      expect(rig.tokens.tokens[fakeServerId], fakeServerToken);
      expect(_writes(rig), isEmpty, reason: 'the token is unchanged');
      expect(_infoProbes(moved), 1);
      expect(
        moved.requests.single.headers['authorization'],
        'Bearer $fakeServerToken',
      );
      expect(old.requests, isEmpty);
    });

    test('probeAndUpdateUrl with a failed probe keeps the old URL', () async {
      final rig = await mobileContainer(servers: [mobileServer()]);
      final moved = mobileServer(url: _otherUrl).server..token = _rotated;
      rig.router.servers.add(moved);

      final outcome = await _connect(rig)
          .probeAndUpdateUrl(fakeServerId, url: _otherUrl);

      expect(
        (outcome as ConnectProbeFailed).probe.kind,
        ServerProbeKind.unauthorized,
      );
      expect(_infoProbes(moved), 1);
      expect(rig.settings.savedServers.single.url, mobileServerUrl);
      expect(rig.tokens.tokens[fakeServerId], fakeServerToken);
      expect(_writes(rig), isEmpty);
    });

    test('probeAndUpdateUrl to a URL saved as another server sends nothing and names it', () async {
      final rig = await mobileContainer(
        servers: [
          mobileServer(),
          mobileServer(id: 'srv-office', name: 'office', url: _otherUrl),
        ],
      );

      final outcome = await _connect(rig)
          .probeAndUpdateUrl(fakeServerId, url: '$_otherUrl/');

      expect(outcome, isA<ConnectUrlTaken>());
      expect((outcome as ConnectUrlTaken).other.id, 'srv-office');
      expect(rig.router.sent, isEmpty);
      expect(rig.settings.savedServers.first.url, mobileServerUrl);
    });

    test(
      'probeAndUpdateUrl with a URL that is not http or https sends nothing',
      () async {
        final rig = await mobileContainer(servers: [mobileServer()]);

        final outcome = await _connect(rig)
            .probeAndUpdateUrl(fakeServerId, url: 'ftp://100.101.102.104');

        expect(outcome, isA<ConnectBadUrl>());
        expect(rig.router.sent, isEmpty);
        expect(rig.settings.savedServers.single.url, mobileServerUrl);
      },
    );
  });

  group('AC15 cancelled and status contracts (verify round)', () {
    test('probeAndSave cancelled while the probe connects saves nothing and answers cancelled', () async {
      final (rig, server) = await _firstLaunch();

      final outcome = await _connect(rig).probeAndSave(
        url: mobileServerUrl,
        token: fakeServerToken,
        name: 'nas',
        cancelled: () => true,
      );

      expect(outcome, isA<ConnectCancelled>());
      expect(_infoProbes(server), 1, reason: 'the probe was already sent');
      expect(rig.settings.savedServers, isEmpty);
      expect(_writes(rig), isEmpty);
    });

    test('probeAndSave cancelled while the probe fails answers cancelled not failed', () async {
      final (rig, server) = await _firstLaunch();
      server.failure = FakeServerFailure.refused;

      final outcome = await _connect(rig).probeAndSave(
        url: mobileServerUrl,
        token: fakeServerToken,
        name: 'nas',
        cancelled: () => true,
      );

      expect(outcome, isA<ConnectCancelled>());
      expect(rig.settings.savedServers, isEmpty);
    });

    test('probeAndSave that is not cancelled saves when the callback answers false', () async {
      final (rig, _) = await _firstLaunch();
      var asked = 0;

      final outcome = await _connect(rig).probeAndSave(
        url: mobileServerUrl,
        token: fakeServerToken,
        name: 'nas',
        cancelled: () {
          asked++;
          return false;
        },
      );

      expect(outcome, isA<ConnectSaved>());
      expect(asked, greaterThan(0));
      expect(rig.settings.savedServers, hasLength(1));
    });

    test(
      'probeAndSave for a saved URL reports the probe under that server',
      () async {
        final rig = await mobileContainer(servers: [mobileServer()]);

        await _connect(rig)
            .probeAndSave(url: mobileServerUrl, token: _rotated, name: 'nas');

        expect(
          rig.read(hostedConnectionStatusProvider(fakeServerId)),
          HostedConnectionStatus.tokenRejected,
        );
      },
    );

    test(
      'probeAndSave for a new URL leaves no status under the temporary key',
      () async {
        final (rig, _) = await _firstLaunch();

        await _connect(rig).probeAndSave(
          url: mobileServerUrl,
          token: fakeServerToken,
          name: 'nas',
        );
        final id = rig.settings.savedServers.single.id;

        expect(rig.read(hostedConnectionStatusProvider(id)), isNull);
        expect(
          rig.read(hostedConnectionStatusProvider('server-connect')),
          isNull,
        );
      },
    );

    test(
      'probeAndUpdateUrl for an id that is not saved throws and sends nothing',
      () async {
        final rig = await mobileContainer(servers: [mobileServer()]);

        await expectLater(
          _connect(rig).probeAndUpdateUrl('srv-missing', url: _otherUrl),
          throwsStateError,
        );
        expect(rig.router.sent, isEmpty);
        expect(rig.settings.savedServers.single.url, mobileServerUrl);
      },
    );

    test('probeAndUpdateUrl leaves the saved server status alone', () async {
      final rig = await mobileContainer(servers: [mobileServer()]);
      rig.router.servers.add(mobileServer(url: _otherUrl).server);

      await _connect(rig).probeAndUpdateUrl(fakeServerId, url: _otherUrl);

      expect(rig.read(hostedConnectionStatusProvider(fakeServerId)), isNull);
    });

    test('probeAndUpdateUrl to the server own URL with a trailing slash probes and saves', () async {
      final rig = await mobileContainer(servers: [mobileServer()]);
      final server = rig.servers.single.server;

      final outcome = await _connect(rig)
          .probeAndUpdateUrl(fakeServerId, url: '$mobileServerUrl/');

      expect(outcome, isA<ConnectSaved>());
      expect(_infoProbes(server), 1);
      expect(rig.settings.savedServers, hasLength(1));
    });

    test('probeAndUpdateUrl with a token store that fails to read probes with an empty token and writes nothing', () async {
      final rig = await mobileContainer(
        servers: [mobileServer()],
        overrides: [
          tokenStoreProvider.overrideWithValue(
            _Wi252FailingReadTokenStore({fakeServerId: fakeServerToken}),
          ),
        ],
      );
      final moved = mobileServer(url: _otherUrl).server;
      rig.router.servers.add(moved);

      final outcome = await _connect(rig)
          .probeAndUpdateUrl(fakeServerId, url: _otherUrl);

      expect(
        (outcome as ConnectProbeFailed).probe.kind,
        ServerProbeKind.unauthorized,
      );
      expect(rig.settings.savedServers.single.url, mobileServerUrl);
      expect(_writes(rig), isEmpty);
    });
  });
}
