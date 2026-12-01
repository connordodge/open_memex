// WI #253 (A4, review F1, ruling Q1 r1): `probeAndSave(unacceptedToken: true)`,
// what an incoming connect link's Connect passes. The link's token is not
// accepted until it is saved, so a probe with it reports under a temporary
// key and never writes the saved server's connection status: a 401, an
// unreachable answer or a cancelled probe leaves that status as it was. The
// saved server reads as connected only once the token is saved (a replaced
// token, or a new server under its new id), and nothing stays under the
// temporary key. With the flag off (the default) a probe for a saved URL
// reports under that server, as the desktop dialog and A3 rely on.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/server_connect.dart';

import '../support/fake_vault_server.dart';
import '../support/mobile_pump.dart';

/// A status no probe of the fake server writes for a saved server, so a
/// write by the probe shows.
const _sentinel = HostedConnectionStatus.incompatible;

const _wrongToken = 'wrong253-Vd3kJ9pQe7Rs2Ny5';

HostedConnectionStatus? _status(MobileRig rig, String id) =>
    rig.read(hostedConnectionStatusProvider(id));

void _setStatus(MobileRig rig, String id, HostedConnectionStatus? status) =>
    rig.container.read(hostedConnectionStatusProvider(id).notifier).state =
        status;

Future<(MobileRig, FakeVaultServer)> _firstLaunch() async {
  final rig = await mobileContainer();
  final server = mobileServer().server;
  rig.router.servers.add(server);
  return (rig, server);
}

void main() {
  group('AC6 an unaccepted token leaves the saved server status alone', () {
    test('a 401 probe of a saved URL leaves its status as it was', () async {
      final rig = await mobileContainer(servers: [mobileServer()]);
      _setStatus(rig, fakeServerId, _sentinel);

      final outcome = await rig
          .read(serverConnectProvider)
          .probeAndSave(
            url: mobileServerUrl,
            token: _wrongToken,
            name: 'nas',
            unacceptedToken: true,
          );

      expect(outcome, isA<ConnectProbeFailed>());
      expect(_status(rig, fakeServerId), _sentinel);
      expect(_status(rig, 'server-connect'), isNull);
    });

    test(
      'an unreachable probe of a saved URL leaves its status as it was',
      () async {
        final fixture = mobileServer();
        final rig = await mobileContainer(servers: [fixture]);
        _setStatus(rig, fakeServerId, _sentinel);
        fixture.server.failure = FakeServerFailure.refused;

        final outcome = await rig
            .read(serverConnectProvider)
            .probeAndSave(
              url: mobileServerUrl,
              token: fakeServerToken,
              name: 'nas',
              unacceptedToken: true,
            );

        expect(outcome, isA<ConnectProbeFailed>());
        expect(_status(rig, fakeServerId), _sentinel);
        expect(_status(rig, 'server-connect'), isNull);
      },
    );

    test('a cancelled probe of a saved URL leaves its status and token as they were', () async {
      final rig = await mobileContainer(servers: [mobileServer()]);
      _setStatus(rig, fakeServerId, _sentinel);

      final outcome = await rig
          .read(serverConnectProvider)
          .probeAndSave(
            url: mobileServerUrl,
            token: fakeServerToken,
            name: 'nas',
            cancelled: () => true,
            unacceptedToken: true,
          );

      expect(outcome, isA<ConnectCancelled>());
      expect(_status(rig, fakeServerId), _sentinel);
      expect(_status(rig, 'server-connect'), isNull);
      expect(rig.tokens.calls.where((c) => c.startsWith('write')), isEmpty);
    });

    test(
      'a connected replace reads connected once its token is saved',
      () async {
        final rig = await mobileContainer(servers: [mobileServer()]);
        _setStatus(rig, fakeServerId, _sentinel);

        final outcome = await rig
            .read(serverConnectProvider)
            .probeAndSave(
              url: mobileServerUrl,
              token: fakeServerToken,
              name: 'nas',
              unacceptedToken: true,
            );

        expect(outcome, isA<ConnectSaved>());
        expect(rig.tokens.calls.where((c) => c.startsWith('write')), [
          'write $fakeServerId',
        ]);
        expect(_status(rig, fakeServerId), HostedConnectionStatus.connected);
        expect(_status(rig, 'server-connect'), isNull);
      },
    );

    test('a connected new server reads connected under its new id', () async {
      final (rig, _) = await _firstLaunch();

      final outcome = await rig
          .read(serverConnectProvider)
          .probeAndSave(
            url: mobileServerUrl,
            token: fakeServerToken,
            name: 'nas',
            unacceptedToken: true,
          );

      expect(outcome, isA<ConnectSaved>());
      final id = rig.settings.savedServers.single.id;
      expect(_status(rig, id), HostedConnectionStatus.connected);
      expect(_status(rig, 'server-connect'), isNull);
    });

    test(
      'a probe with the flag off still reports under the saved server',
      () async {
        final rig = await mobileContainer(servers: [mobileServer()]);
        _setStatus(rig, fakeServerId, _sentinel);

        await rig
            .read(serverConnectProvider)
            .probeAndSave(
              url: mobileServerUrl,
              token: _wrongToken,
              name: 'nas',
            );

        expect(
          _status(rig, fakeServerId),
          HostedConnectionStatus.tokenRejected,
        );
      },
    );
  });
}
