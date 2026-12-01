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
import 'package:open_memex_app/src/state/ios_links_channel.dart';
import 'package:open_memex_app/src/state/mobile/incoming_links.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_client.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_editor_rig.dart';
import '../../support/mobile_links_rig.dart';
import '../../support/mobile_pump.dart';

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
        await wi253Send(tester, wi253Link(token: wi253LinkToken));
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
      'a link with no note open creates no editor, on the confirm and after Cancel',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(tester, initialLink: wi253Link());
        robot.expectConfirm(wi253ConnectTitle());
        expect(rig.container.exists(editorControllerProvider), isFalse);

        await robot.tapCancel();

        robot.expectNoConfirm();
        expect(rig.container.exists(editorControllerProvider), isFalse);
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
}
