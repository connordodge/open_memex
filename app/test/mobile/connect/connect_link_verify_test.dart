// WI #253 verify round: contracts of the connect-link host and confirm that
// the red-mode tests left unpinned. The probe-failure copy for every outcome
// (A3's titles), the busy button and error semantics, the confirm keeping the
// server it named while a save lands, a dismissal by a tap outside flushing
// the open note, no editor being created by a link, and a take scheduled by
// an older build asking nothing.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/connect/connect_link_confirm.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/ios_links_channel.dart';
import 'package:open_memex_app/src/state/mobile/incoming_links.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_client.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_editor_rig.dart';
import '../../support/mobile_links_rig.dart';
import '../../support/mobile_pump.dart';

/// Another invented Tailscale address, and a status no probe of the fake
/// server writes for a saved server (so a write by a probe shows).
const _otherUrl = 'http://100.101.102.104:7878';
const _sentinel = HostedConnectionStatus.incompatible;

HostedConnectionStatus? _status(Wi253Rig rig) =>
    rig.read(hostedConnectionStatusProvider(fakeServerId));

void _setStatus(Wi253Rig rig, HostedConnectionStatus? status) =>
    rig.container
            .read(hostedConnectionStatusProvider(fakeServerId).notifier)
            .state =
        status;

/// Serves the vault list (A3.4) of [server].
void _serveVaults(FakeVaultServer server) => server.route(
  'GET',
  '/api/v1/vaults',
  json: {
    'vaults': [
      {'name': mobileVaultName, 'vault_id': '01M5DK9Z8CWPQGFA893JX9VRZ1'},
    ],
  },
);

final _vaultList = find.byKey(const Key('mobile-vault-list'));

/// The writes the token store saw.
List<String> _tokenWrites(MobileRig rig) => [
  for (final c in rig.tokens.calls)
    if (c.startsWith('write')) c,
];

void main() {
  holdFontFetches();

  group('AC6 failure copy for every probe outcome', () {
    const loose = 'HTTP://100.101.102.103:7878/';
    const normal = 'http://100.101.102.103:7878';

    for (final (name, probe, expected) in [
      (
        'unreachable',
        const ServerProbe(ServerProbeKind.unreachable),
        "Can't reach 100.101.102.103:7878",
      ),
      (
        'unauthorized',
        const ServerProbe(ServerProbeKind.unauthorized),
        "nas didn't accept this access token",
      ),
      (
        'the agent token',
        const ServerProbe(ServerProbeKind.agentToken),
        "That's the agent token — paste the access token from "
            '<vault root>/.memex/access-token',
      ),
      (
        'not a memex server',
        const ServerProbe(ServerProbeKind.notMemex),
        "$normal isn't a memex vault server",
      ),
      (
        'an api mismatch',
        const ServerProbe(ServerProbeKind.apiMismatch, serverVersion: '9.9.9'),
        "nas runs memex 9.9.9, which this app can't use. Update the app or "
            'memex on the server so both are the same release.',
      ),
      (
        'a connected probe',
        const ServerProbe(ServerProbeKind.connected),
        "Can't reach 100.101.102.103:7878",
      ),
    ]) {
      test('the error text for $name is the A3 title', () {
        expect(connectLinkErrorText(probe, url: loose, name: 'nas'), expected);
      });
    }
  });

  group('AC10 busy button and error semantics', () {
    testWidgets(
      'while probing Connect is a disabled button with no tap action',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(tester, initialLink: wi253Link());
        rig.server.hold();

        await robot.tapConnect();

        expect(
          tester.getSemantics(robot.connect),
          isSemantics(
            label: 'Connect',
            isButton: true,
            hasEnabledState: true,
            isEnabled: false,
          ),
        );
        expect(
          tester.getSemantics(robot.cancel),
          isSemantics(
            label: 'Cancel',
            isButton: true,
            hasEnabledState: true,
            isEnabled: true,
            hasTapAction: true,
          ),
        );
        rig.server.release();
        await settleMobile(tester);
        semantics.dispose();
      },
      variant: wi253Ios,
    );

    testWidgets('a probe error is announced as a live region', (tester) async {
      final semantics = tester.ensureSemantics();
      final robot = Wi253LinkRobot(tester);
      final rig = await pumpWi253App(tester, initialLink: wi253Link());
      rig.server.failure = FakeServerFailure.refused;

      await robot.tapConnect();

      expect(
        tester.getSemantics(robot.error),
        isSemantics(label: wi253UnreachableText, isLiveRegion: true),
      );
      semantics.dispose();
    }, variant: wi253Ios);

    testWidgets(
      'a retry that is probing is a disabled button and a second press asks nothing',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(tester, initialLink: wi253Link());
        rig.server.failure = FakeServerFailure.refused;
        await robot.tapConnect();
        rig.server.failure = null;
        rig.server.hold();

        await robot.tapRetry();
        await robot.tapRetry();

        expect(rig.infoProbes, 2);
        expect(
          tester.getSemantics(robot.retry),
          isSemantics(
            label: 'Retry',
            isButton: true,
            hasEnabledState: true,
            isEnabled: false,
          ),
        );
        rig.server.release();
        await settleMobile(tester);
        semantics.dispose();
      },
      variant: wi253Ios,
    );
  });

  group('AC5 the confirm keeps the server it named', () {
    testWidgets(
      'while the new server is saved the title does not flip to Replace',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(tester, initialLink: wi253Link());
        rig.server.hold();
        await robot.tapConnect();
        rig.server.release();

        var sawSavedWhileUp = false;
        for (var i = 0; i < 60; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump(const Duration(milliseconds: 4));
          if (robot.confirm.evaluate().isEmpty) break;
          if (rig.settings.savedServers.isNotEmpty) {
            sawSavedWhileUp = true;
            expect(
              find.textContaining('Replace the access token'),
              findsNothing,
            );
            expect(
              robot.inConfirm(find.text(wi253ConnectTitle())),
              findsOneWidget,
            );
          }
        }
        await settleMobile(tester);

        expect(
          sawSavedWhileUp,
          isTrue,
          reason: 'a frame shows the confirm after the server is saved',
        );
        expect(find.byKey(const Key('mobile-vault-list')), findsOneWidget);
      },
      variant: wi253Ios,
    );

    testWidgets(
      'while the replace probe runs the title keeps the saved name and url',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(
          tester,
          servers: [wi253SavedNas()],
          initialLink: wi253Link(name: 'evil'),
        );
        rig.server.hold();

        await robot.tapConnect();

        robot.expectConfirm(wi253ReplaceTitle());
        expect(robot.inConfirm(find.text(wi253Url)), findsOneWidget);
        rig.server.release();
        await settleMobile(tester);
      },
      variant: wi253Ios,
    );
  });

  group('AC6 a tap outside while mid edit', () {
    testWidgets(
      'a tap outside the confirm flushes the pending save and closes it',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final (rig, _, _) = await pumpWi253EditorApp(tester);
        await rig.type(tester, '${wi261TodayPerson}Feed the starter\n');
        wi253SendNativeLink(wi253Link(token: wi253LinkToken));
        // The journal draft write and the queue flush land before the confirm
        // shows (gate g1 ruling): wait for it frame by frame.
        await robot.pumpUntilConfirm(() {});
        robot.expectConfirm(wi253ReplaceTitle());
        final saves = rig.savedBodies(wi261TodayNote).length;
        rig
            .read(editorControllerProvider.notifier)
            .onContentChanged(
              '${rig.read(editorControllerProvider).contentMd}Marker 253\n',
            );
        expect(rig.status, SaveStatus.dirty);

        await tester.tapAt(const Offset(20, 120));
        await settleMobile(tester);

        robot.expectNoConfirm();
        final bodies = rig.savedBodies(wi261TodayNote);
        expect(bodies.length, saves + 1);
        expect(bodies.last, contains('Marker 253'));
      },
      variant: wi253Ios,
    );
  });

  group('AC1 no editor and the stale take', () {
    testWidgets(
      'a link with no note open sends no request and leaves the editor state alone, on the confirm and after Cancel',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(tester, initialLink: wi253Link());
        robot.expectConfirm(wi253ConnectTitle());
        // The Mobile app root keeps the editor provider alive from launch
        // (#254's unsent journal listens to it), so the link no longer
        // decides whether it exists; it must neither send nor change it.
        final editor = rig.read(editorControllerProvider);
        expect(rig.mobile.router.sent, isEmpty);

        await robot.tapCancel();

        robot.expectNoConfirm();
        expect(identical(rig.read(editorControllerProvider), editor), isTrue);
        expect(rig.mobile.router.sent, isEmpty);
      },
      variant: wi253Ios,
    );

    testWidgets(
      'a take scheduled by an older build asks nothing when the channel is created twice in one frame',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(tester);
        expect(rig.native.takes, 1);

        rig.container.invalidate(iosLinksChannelProvider);
        rig.container.read(incomingLinksProvider);
        rig.container.invalidate(iosLinksChannelProvider);
        rig.container.read(incomingLinksProvider);
        await settleMobile(tester);

        expect(
          rig.native.takes,
          2,
          reason: 'the older build asked nothing, the newest asked once',
        );
        await wi253Send(tester, wi253Link());
        robot.expectConfirm(wi253ConnectTitle());
      },
      variant: wi253Ios,
    );
  });

  group('AC6 a link probe leaves the saved server status alone', () {
    testWidgets(
      'a 401 link probe leaves the saved server status and token as they were',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(
          tester,
          servers: [wi253SavedNas()],
          initialLink: wi253Link(token: wi253LinkToken),
        );
        _setStatus(rig, _sentinel);

        await robot.tapConnect();

        expect(robot.inConfirm(find.text(wi253RejectedText())), findsOneWidget);
        expect(_status(rig), _sentinel);
        expect(rig.mobile.tokens.tokens[fakeServerId], wi253OldToken);
      },
      variant: wi253Ios,
    );

    testWidgets(
      'an unreachable link probe leaves the saved server status as it was',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(
          tester,
          servers: [wi253SavedNas()],
          initialLink: wi253Link(),
        );
        _setStatus(rig, _sentinel);
        rig.server.failure = FakeServerFailure.refused;

        await robot.tapConnect();

        expect(
          robot.inConfirm(find.text(wi253UnreachableText)),
          findsOneWidget,
        );
        expect(_status(rig), _sentinel);
      },
      variant: wi253Ios,
    );

    testWidgets(
      'Cancel during a link probe leaves the saved server status and token as they were',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(
          tester,
          servers: [wi253SavedNas()],
          initialLink: wi253Link(),
        );
        _setStatus(rig, _sentinel);
        rig.server.hold();
        await robot.tapConnect();

        await robot.tapCancel();
        rig.server.release();
        await settleMobile(tester);

        robot.expectNoConfirm();
        expect(_status(rig), _sentinel);
        expect(rig.mobile.tokens.tokens[fakeServerId], wi253OldToken);
        expect(rig.tokenWrites, isEmpty);
      },
      variant: wi253Ios,
    );
  });

  group('AC10 Cancel waits while the connected answer is saved', () {
    testWidgets(
      'Cancel and a tap outside do nothing while the replaced token is applied and the vault list follows',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final robot = Wi253LinkRobot(tester);
        final (rig, _, _) = await pumpWi253EditorApp(tester);
        _serveVaults(rig.server);
        // The second probe after the gate is the open vault's check of the
        // replaced token (serverTokenChanged).
        final gate = Wi253InfoGate(rig.server, holdNth: 2).install(rig.mobile);
        await wi253Send(tester, wi253Link());
        robot.expectConfirm(wi253ReplaceTitle());

        await robot.tapConnect();

        expect(gate.reached, isTrue, reason: 'the save is in its second probe');
        expect(_tokenWrites(rig.mobile), ['write $fakeServerId']);
        expect(
          tester.getSemantics(robot.cancel),
          isSemantics(
            label: 'Cancel',
            isButton: true,
            hasEnabledState: true,
            isEnabled: false,
          ),
        );
        await tester.tap(robot.cancel);
        await settleMobile(tester);
        robot.expectConfirm(wi253ReplaceTitle());
        await tester.tapAt(const Offset(20, 120));
        await settleMobile(tester);
        robot.expectConfirm(wi253ReplaceTitle());
        expect(_vaultList, findsNothing);

        gate.release();
        await settleMobile(tester);

        robot.expectNoConfirm();
        expect(_vaultList, findsOneWidget);
        expect(_tokenWrites(rig.mobile), ['write $fakeServerId']);
        semantics.dispose();
      },
      variant: wi253Ios,
    );
  });

  group('ruling a a newer link replaces the confirm that is up', () {
    testWidgets(
      'a second link while the first confirm is idle shows only the newest and drops the first code',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(
          tester,
          initialLink: wi253Link(name: 'first', token: wi253LinkToken),
        );
        robot.expectConfirm(wi253ConnectTitle(name: 'first'));

        await wi253Send(tester, wi253Link(name: 'second'));

        expect(robot.confirm, findsOneWidget);
        robot.expectConfirm(wi253ConnectTitle(name: 'second'));
        expect(find.textContaining('first'), findsNothing);
        expect(rig.holdings.holding(wi253LinkToken), isEmpty);
        expect(rig.read(incomingLinksProvider), isNull);

        await robot.tapCancel();

        robot.expectNoConfirm();
        expect(find.byKey(const Key('mobile-first-launch')), findsOneWidget);
        expect(rig.infoProbes, 0);
        expect(rig.settings.savedServers, isEmpty);
      },
      variant: wi253Ios,
    );

    testWidgets(
      'a second link during the first probe ignores its late connected answer',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(
          tester,
          initialLink: wi253Link(name: 'first'),
        );
        rig.server.hold();
        await robot.tapConnect();
        expect(rig.infoProbes, 1);

        await wi253Send(tester, wi253Link(name: 'second'));

        robot.expectConfirm(wi253ConnectTitle(name: 'second'));
        expect(
          find.descendant(of: robot.connect, matching: find.text('Connect')),
          findsOneWidget,
          reason: 'the newest confirm is idle, not probing',
        );
        rig.server.release();
        await settleMobile(tester);

        expect(rig.settings.savedServers, isEmpty);
        expect(rig.tokenWrites, isEmpty);
        expect(_vaultList, findsNothing);
        robot.expectConfirm(wi253ConnectTitle(name: 'second'));

        await robot.tapConnect();

        expect(rig.infoProbes, 2);
        expect(rig.settings.savedServers.single.name, 'second');
        expect(_vaultList, findsOneWidget);
      },
      variant: wi253Ios,
    );

    testWidgets(
      'a second link while the first is being saved shows over the vault list after the save',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final (rig, _, _) = await pumpWi253EditorApp(tester);
        _serveVaults(rig.server);
        final gate = Wi253InfoGate(rig.server, holdNth: 2).install(rig.mobile);
        await wi253Send(tester, wi253Link());
        await robot.tapConnect();
        expect(gate.reached, isTrue);

        await wi253Send(
          tester,
          wi253Link(server: _otherUrl, name: 'other', token: wi253LinkToken),
        );

        robot.expectConfirm(wi253ReplaceTitle());
        expect(find.textContaining('other'), findsNothing);
        expect(_vaultList, findsNothing);

        gate.release();
        await settleMobile(tester);

        expect(_vaultList, findsOneWidget);
        expect(robot.confirm, findsOneWidget);
        robot.expectConfirm(wi253ConnectTitle(name: 'other', url: _otherUrl));
        expect(_tokenWrites(rig.mobile), ['write $fakeServerId']);

        await robot.tapCancel();

        robot.expectNoConfirm();
        expect(_vaultList, findsOneWidget);
        expect(rig.mobile.settings.savedServers, hasLength(1));
      },
      variant: wi253Ios,
    );

    testWidgets('a link superseded while the first is being saved is dropped', (
      tester,
    ) async {
      final robot = Wi253LinkRobot(tester);
      final (rig, _, _) = await pumpWi253EditorApp(tester);
      _serveVaults(rig.server);
      final gate = Wi253InfoGate(rig.server, holdNth: 2).install(rig.mobile);
      await wi253Send(tester, wi253Link());
      await robot.tapConnect();
      expect(gate.reached, isTrue);

      await wi253Send(
        tester,
        wi253Link(server: _otherUrl, name: 'second', token: wi253LinkToken),
      );
      await wi253Send(
        tester,
        wi253Link(server: _otherUrl, name: 'third', token: wi253LinkToken),
      );
      gate.release();
      await settleMobile(tester);

      expect(_vaultList, findsOneWidget);
      expect(robot.confirm, findsOneWidget);
      robot.expectConfirm(wi253ConnectTitle(name: 'third', url: _otherUrl));
      expect(find.textContaining('second'), findsNothing);

      await robot.tapCancel();

      robot.expectNoConfirm();
    }, variant: wi253Ios);
  });

  group('ruling b an invalid link mid edit', () {
    testWidgets(
      'an invalid link mid edit flushes the pending save before the alert shows',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final (rig, _, _) = await pumpWi253EditorApp(tester);
        final typed = '${wi261TodayPerson}Feed the starter\n';
        await rig.type(tester, typed);
        expect(rig.savedBodies(wi261TodayNote), isEmpty);

        wi253SendNativeLink('openmemex://evil?token=$wi253LinkToken');
        await robot.pumpUntilShown(robot.invalid, () {
          expect(
            rig.savedBodies(wi261TodayNote).join(),
            contains('Feed the starter'),
            reason: 'the server has the save before the alert is visible',
          );
        });
        await settleMobile(tester);

        expect(rig.savedBodies(wi261TodayNote), hasLength(1));
        await robot.tap(robot.invalidOk);
        expect(robot.invalid, findsNothing);
        expect(rig.fieldText(tester), typed);
      },
      variant: wi253Ios,
    );
  });
}
