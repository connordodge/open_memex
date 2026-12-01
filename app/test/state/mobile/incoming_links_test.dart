// WI #253 (A4, Spec #248 Req 13, rulings D3, D3a, D7 (4), Q12): incoming
// connect links on the real Mobile app root. The app takes the cold-start
// link once, after the first frame, having subscribed to `links` first
// (D3a); a link while running shows the same confirm over the current
// screen; a link mid-edit flushes the open note's save before the confirm
// shows, and Cancel flushes first too. Nothing is written or sent before
// Connect, no provider keeps the parsed code after Cancel, no named route is
// pushed, and the token reaches no print, error or semantics node. A link
// that doesn't parse (or names another host) shows the invalid-link alert,
// which holds no part of the link.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/mobile_app.dart';
import 'package:open_memex_app/src/connect_code.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/ios_links_channel.dart';
import 'package:open_memex_app/src/state/mobile/incoming_links.dart';
import 'package:open_memex_app/src/state/mobile/unsent_store.dart'
    show unsentStoreProvider;

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_connect_rig.dart'
    show wi252CapturingDebugPrint, wi252DrawnTexts, wi252SemanticsStrings;
import '../../support/mobile_editor_rig.dart';
import '../../support/mobile_links_rig.dart';
import '../../support/mobile_unsent_rig.dart' show RecordingUnsentStore;
import '../../support/mobile_pump.dart';
import '../../support/token_store_fakes.dart';

/// Fails when any route on screen has a name other than the app's first
/// route ("/"), or settings arguments holding [token].
void _wi253ExpectNoNamedRoute(WidgetTester tester, String token) {
  final routes = wi253Routes(tester);
  expect(routes, isNotEmpty, reason: 'the route walk finds the app routes');
  for (final route in routes) {
    final name = route.settings.name;
    expect(
      name == null || name == '/',
      isTrue,
      reason: 'no route is named after the link (found a named route)',
    );
    expect(
      wi253Holds(route.settings.arguments, token),
      isFalse,
      reason: 'no route carries the link token',
    );
  }
}

/// Nothing written to settings or the token store, and no request sent.
Future<void> _wi253ExpectNothingWrittenOrSent(
  Wi253Rig rig,
  String token,
) async {
  expect(rig.holdings.settingsWrites, 0, reason: 'no settings write');
  expect(rig.tokenWrites, isEmpty, reason: 'no token store write');
  expect(rig.mobile.router.sent, isEmpty, reason: 'no request sent');
  expect(rig.settings.savedServers, isEmpty);
  expect(await prefsEntriesContaining(token), isEmpty);
}

void main() {
  holdFontFetches();

  group('AC1 cold start', () {
    testWidgets(
      'a cold start link shows the connect confirm with the normalized url after the first frame and nothing connects',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(
          tester,
          initialLink: wi253Link(token: wi253LinkToken),
        );

        robot.expectConfirm(wi253ConnectTitle());
        expect(find.text(wi253ConnectTitle(url: wi253LooseUrl)), findsNothing);
        expect(robot.inConfirm(find.text('Connect')), findsOneWidget);
        expect(robot.inConfirm(find.text('Cancel')), findsOneWidget);
        expect(
          find.byKey(const Key('mobile-first-launch')),
          findsOneWidget,
          reason: 'the confirm shows over first launch',
        );
        expect(rig.infoProbes, 0);
        await _wi253ExpectNothingWrittenOrSent(rig, wi253LinkToken);
      },
      variant: wi253Ios,
    );

    testWidgets(
      'takeInitialLink is called once after the first frame and never during a build',
      (tester) async {
        final rig = await pumpWi253App(tester, initialLink: wi253Link());
        await settleMobile(tester);

        expect(rig.native.takes, 1);
        expect(rig.native.takeMounted, [isTrue]);
        for (final phase in rig.native.takePhases) {
          expect(phase, isNot(SchedulerPhase.persistentCallbacks));
          expect(phase, isNot(SchedulerPhase.midFrameMicrotasks));
        }

        // A link while running is not a second cold start.
        await Wi253LinkRobot(tester).tapCancel();
        await wi253Send(tester, wi253Link());
        expect(rig.native.takes, 1);
      },
      variant: wi253Ios,
    );

    testWidgets(
      'a cold start with no link shows no confirm and no invalid alert',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(tester);

        expect(rig.native.takes, 1);
        robot.expectNoConfirm();
        expect(robot.invalid, findsNothing);
        expect(find.byKey(const Key('mobile-first-launch')), findsOneWidget);
      },
      variant: wi253Ios,
    );
  });

  group('AC2 link while running', () {
    testWidgets(
      'a link while the app runs shows the same confirm over the current screen',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(tester);
        robot.expectNoConfirm();

        await wi253Send(tester, wi253Link(token: wi253LinkToken));

        robot.expectConfirm(wi253ConnectTitle());
        expect(find.byKey(const Key('mobile-first-launch')), findsOneWidget);
        await _wi253ExpectNothingWrittenOrSent(rig, wi253LinkToken);
      },
      variant: wi253Ios,
    );

    testWidgets('a link while Today is open shows the confirm over Today', (
      tester,
    ) async {
      final robot = Wi253LinkRobot(tester);
      final (rig, _, _) = await pumpWi253EditorApp(tester);
      final before = rig.requests.length;

      await wi253Send(tester, wi253Link(token: wi253LinkToken));

      robot.expectConfirm(wi253ReplaceTitle());
      expect(find.byKey(mobileTodayScreenKey), findsOneWidget);
      expect(
        rig.requests.skip(before).where((r) => r.url.path == '/api/v1/info'),
        isEmpty,
      );
    }, variant: wi253Ios);
  });

  group('D3a subscription order', () {
    testWidgets(
      'a link that arrives while takeInitialLink is pending still reaches the confirm',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final native = Wi253LinksNative()..held = Completer<String?>();
        var sent = false;
        native.onTake = () {
          if (sent) return;
          final app = find.byType(MobileApp).evaluate();
          if (app.isEmpty) return;
          // The handler is on (as native sees it once Dart read `links`);
          // only a listener already subscribed hears this link.
          ProviderScope.containerOf(
            app.first,
            listen: false,
          ).read(iosLinksChannelProvider).links;
          wi253SendNativeLink(wi253Link());
          sent = true;
        };
        await pumpWi253App(tester, native: native);
        expect(sent, isTrue, reason: 'takeInitialLink was asked');

        native.held!.complete(null);
        await settleMobile(tester);

        robot.expectConfirm(wi253ConnectTitle());
      },
      variant: wi253Ios,
    );

    testWidgets(
      'after the links channel is created again takeInitialLink is asked again and later links reach the confirm',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(tester);
        expect(rig.native.takes, 1);

        rig.container.invalidate(iosLinksChannelProvider);
        await settleMobile(tester);
        expect(rig.native.takes, 2);

        await wi253Send(tester, wi253Link());
        robot.expectConfirm(wi253ConnectTitle());
      },
      variant: wi253Ios,
    );
  });

  group('AC4 nothing before Connect', () {
    testWidgets(
      'while the confirm is up and after Cancel nothing is written or sent and no provider holds the code',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(
          tester,
          initialLink: wi253Link(token: wi253LinkToken),
        );
        robot.expectConfirm(wi253ConnectTitle());
        await _wi253ExpectNothingWrittenOrSent(rig, wi253LinkToken);
        // The host took the link at once: from here only the confirm holds it.
        expect(rig.read(incomingLinksProvider), isNull);
        expect(rig.holdings.holding(wi253LinkToken), isEmpty);

        await robot.tapCancel();

        robot.expectNoConfirm();
        await _wi253ExpectNothingWrittenOrSent(rig, wi253LinkToken);
        expect(rig.read(incomingLinksProvider), isNull);
        expect(rig.holdings.holding(wi253LinkToken), isEmpty);
        expect(rig.holdings.holding(wi253LooseUrl), isEmpty);
        expect(rig.holdings.holding(wi253Url), isEmpty);
        expect(find.byKey(const Key('mobile-first-launch')), findsOneWidget);
      },
      variant: wi253Ios,
    );

    test('the holdings check reports a provider that holds a parsed link', () {
      final holdings = Wi253Holdings();
      final container = ProviderContainer(observers: [holdings]);
      addTearDown(container.dispose);
      final held = Provider<IncomingLink?>(
        (ref) => IncomingConnectLink(
          ConnectCode(
            server: wi253LooseUrl,
            name: 'nas',
            token: wi253LinkToken,
          ),
        ),
        name: 'wi253HeldLink',
      );
      final empty = Provider<IncomingLink?>((ref) => null, name: 'wi253Empty');

      container
        ..read(held)
        ..read(empty);

      expect(holdings.holding(wi253LinkToken), ['wi253HeldLink']);
      expect(holdings.holding(wi253LooseUrl), ['wi253HeldLink']);
      expect(holdings.holding('another-token'), isEmpty);
      expect(wi253Holds(const IncomingInvalidLink(), wi253LinkToken), isFalse);
    });
  });

  group('AC7 mid edit', () {
    testWidgets(
      'mid edit a link flushes the pending save before the confirm shows',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final (rig, _, _) = await pumpWi253EditorApp(tester);
        final typed = '${wi261TodayPerson}Feed the starter\n';
        await rig.type(tester, typed);
        expect(rig.status, SaveStatus.dirty);
        expect(rig.savedBodies(wi261TodayNote), isEmpty);

        wi253SendNativeLink(wi253Link(token: wi253LinkToken));
        await robot.pumpUntilConfirm(() {
          expect(
            rig.savedBodies(wi261TodayNote),
            isNotEmpty,
            reason: 'the server has the save before the confirm is visible',
          );
          expect(rig.status, isNot(SaveStatus.dirty));
        });
        await settleMobile(tester);

        expect(
          rig.savedBodies(wi261TodayNote).single,
          contains('Feed the starter'),
        );
        robot.expectConfirm(wi253ReplaceTitle());
      },
      variant: wi253Ios,
    );

    testWidgets('Cancel flushes the pending save before the confirm closes', (
      tester,
    ) async {
      final robot = Wi253LinkRobot(tester);
      final (rig, _, _) = await pumpWi253EditorApp(tester);
      await rig.type(tester, '${wi261TodayPerson}Feed the starter\n');
      wi253SendNativeLink(wi253Link(token: wi253LinkToken));
      // The journal draft write and the queue flush land before the confirm
      // shows (gate g1 ruling): wait for it frame by frame.
      await robot.pumpUntilConfirm(() {});
      robot.expectConfirm(wi253ReplaceTitle());
      final saves = rig.savedBodies(wi261TodayNote).length;

      // An edit lands while the confirm is up (its debounce waits on the
      // FakeClock, which never moves here).
      final editor = rig.read(editorControllerProvider.notifier);
      editor.onContentChanged(
        '${rig.read(editorControllerProvider).contentMd}Marker 253\n',
      );
      expect(rig.status, SaveStatus.dirty);

      await robot.tapCancel();

      robot.expectNoConfirm();
      final bodies = rig.savedBodies(wi261TodayNote);
      expect(bodies.length, saves + 1);
      expect(bodies.last, contains('Marker 253'));
    }, variant: wi253Ios);

    testWidgets(
      'mid edit the confirm waits until the journal draft of the open note is durable',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final store = RecordingUnsentStore();
        Wi253LinksNative().install();
        final rig = await pumpEditorApp(
          tester,
          overrides: [unsentStoreProvider.overrideWithValue(store)],
        );
        await rig.type(tester, '${wi261TodayPerson}Feed the starter\n');
        // The device store is slow: every write waits on the gate.
        final gate = Completer<void>();
        store.gate = gate;

        wi253SendNativeLink(wi253Link(token: wi253LinkToken));
        for (var i = 0; i < 12; i++) {
          await tester.pump();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }

        expect(
          store.draftsWritten.map((d) => d.save.text),
          anyElement(contains('Feed the starter')),
          reason: 'the link flow asked for the draft write',
        );
        robot.expectNoConfirm();

        gate.complete();
        await robot.pumpUntilConfirm(() {});
        await settleMobile(tester);
        robot.expectConfirm(wi253ReplaceTitle());
      },
      variant: wi253Ios,
    );
  });

  group('AC8 no named route and no leak', () {
    testWidgets(
      'no named route is pushed and the token reaches no debugPrint FlutterError exception or semantics',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final robot = Wi253LinkRobot(tester);
        final errors = <FlutterErrorDetails>[];
        final previousOnError = FlutterError.onError;
        late Wi253Rig rig;
        final printed = await wi252CapturingDebugPrint(() async {
          FlutterError.onError = errors.add;
          try {
            rig = await pumpWi253App(
              tester,
              initialLink: wi253Link(token: wi253LinkToken),
            );
            robot.expectConfirm(wi253ConnectTitle());
            _wi253ExpectNoNamedRoute(tester, wi253LinkToken);
            expect(
              wi252SemanticsStrings(tester)
                  .where((s) => s.contains(wi253LinkToken)),
              isEmpty,
            );
            expect(
              wi252SemanticsStrings(tester).join(' '),
              contains(wi253ConnectTitle()),
            );

            await robot.tapConnect(); // 401: the token is rejected
            expect(robot.error, findsOneWidget);
            _wi253ExpectNoNamedRoute(tester, wi253LinkToken);
            await robot.tapRetry();
            expect(
              wi252SemanticsStrings(tester)
                  .where((s) => s.contains(wi253LinkToken)),
              isEmpty,
            );
            await robot.tapCancel();
            _wi253ExpectNoNamedRoute(tester, wi253LinkToken);
          } finally {
            FlutterError.onError = previousOnError;
          }
        });

        expect(rig.infoProbes, 2);
        expect(errors, isEmpty, reason: 'no FlutterError reported');
        expect(tester.takeException(), isNull);
        expect(printed.where((l) => l.contains(wi253LinkToken)), isEmpty);
        expect(
          wi252DrawnTexts(tester).where((t) => t.contains(wi253LinkToken)),
          isEmpty,
        );
        for (final r in rig.mobile.router.sent) {
          expect(r.url.toString(), isNot(contains(wi253LinkToken)));
        }
        semantics.dispose();
      },
      variant: wi253Ios,
    );
  });

  group('AC9 invalid link', () {
    final badLinks = [
      (
        'an openmemex link that names another host shows the invalid alert',
        'openmemex://evil?server=http%3A%2F%2F100.101.102.103%3A7878'
            '&name=nas&token=$wi253LinkToken',
      ),
      (
        'an openmemex link with a server that is not http shows the invalid alert',
        'openmemex://connect?server=ftp%3A%2F%2F100.101.102.103%3A7878'
            '&name=nas&token=$wi253LinkToken',
      ),
      (
        'an openmemex link without a token shows the invalid alert',
        'openmemex://connect?server=http%3A%2F%2F100.101.102.103%3A7878'
            '&name=nas',
      ),
      (
        'an openmemex link with a broken escape shows the invalid alert',
        'openmemex://connect?server=%ZZ100.101.102.103&token=$wi253LinkToken',
      ),
    ];
    for (final (name, link) in badLinks) {
      testWidgets(name, (tester) async {
        final semantics = tester.ensureSemantics();
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(tester);

        await wi253Send(tester, link);

        expect(robot.invalid, findsOneWidget);
        expect(
          find.descendant(
            of: robot.invalid,
            matching: find.text(wi253InvalidText),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: robot.invalidOk, matching: find.text('OK')),
          findsOneWidget,
        );
        robot.expectNoConfirm();
        for (final part in [
          'openmemex',
          '100.101.102.103',
          'evil',
          'ftp',
          '%ZZ',
          wi253LinkToken,
        ]) {
          expect(
            wi252DrawnTexts(tester).where((t) => t.contains(part)),
            isEmpty,
            reason: 'the alert shows no part of the link ($part)',
          );
          expect(
            wi252SemanticsStrings(tester).where((s) => s.contains(part)),
            isEmpty,
            reason: 'no semantics node holds part of the link ($part)',
          );
        }
        await _wi253ExpectNothingWrittenOrSent(rig, wi253LinkToken);

        await robot.tap(robot.invalidOk);

        expect(robot.invalid, findsNothing);
        expect(find.byKey(const Key('mobile-first-launch')), findsOneWidget);
        await _wi253ExpectNothingWrittenOrSent(rig, wi253LinkToken);
        expect(rig.holdings.holding(wi253LinkToken), isEmpty);
        semantics.dispose();
      }, variant: wi253Ios);
    }

    testWidgets(
      'a cold start link that does not parse shows the invalid alert after the first frame',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(
          tester,
          initialLink:
              'openmemex://evil?server=http%3A%2F%2F100.101.102.103%3A7878'
              '&token=$wi253LinkToken',
        );

        expect(robot.invalid, findsOneWidget);
        expect(find.text(wi253InvalidText), findsOneWidget);
        robot.expectNoConfirm();
        await _wi253ExpectNothingWrittenOrSent(rig, wi253LinkToken);
      },
      variant: wi253Ios,
    );
  });
}
