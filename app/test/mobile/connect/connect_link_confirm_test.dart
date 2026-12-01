// WI #253 (A4, Spec #248 Req 13, rulings D7 (4), D14, Q12; pack 253 and
// common.md "iOS alert"): the connect-link confirm. It is an iOS alert, 300
// wide at y=290 on the iPhone, over a black scrim: "Connect to <name> at
// <normalized url>?", or "Replace the access token for <saved name>?" with
// the saved URL under it, then Cancel (left) and Connect (right). Connect
// probes once (two presses in one frame start one probe); a connected probe
// saves the server, or replaces the saved server's token keeping its id and
// name, and shows the vault list (A3.4). A failed probe saves nothing and
// shows A3's outcome title inline under the URL, the buttons becoming Cancel
// and Retry. Cancel (also during a probe) and a tap outside drop the code.
// The invalid-link alert is 280 wide at y=300 with one full-width OK.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/mobile/incoming_links.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_links_rig.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_shell_rig.dart' show textStyleOf;

/// The colours filling [finder] or any widget under it.
List<int> _wi253Fills(WidgetTester tester, Finder finder) {
  final out = <int>[];
  for (final el in finder.evaluate()) {
    void visit(Element e) {
      out.addAll(_wi253ColorsOf(e.widget));
      e.visitChildren(visit);
    }

    visit(el);
  }
  return out;
}

/// The fill colours and corner radii a widget paints with.
List<int> _wi253ColorsOf(Widget w) => [
  if (w case DecoratedBox(decoration: BoxDecoration(color: final c?)))
    c.toARGB32(),
  if (w case Container(decoration: BoxDecoration(color: final c?)))
    c.toARGB32(),
  if (w case Container(color: final c?)) c.toARGB32(),
  if (w case ColoredBox(color: final c)) c.toARGB32(),
  if (w case Material(color: final c?)) c.toARGB32(),
  if (w case ModalBarrier(color: final c?)) c.toARGB32(),
];

/// Every fill colour in the tree.
List<int> _wi253AllFills(WidgetTester tester) => [
  for (final w in tester.allWidgets) ..._wi253ColorsOf(w),
];

/// Every corner radius used by a widget under [finder].
List<double> _wi253Radii(WidgetTester tester, Finder finder) {
  final out = <double>[];
  for (final el in finder.evaluate()) {
    void visit(Element e) {
      final w = e.widget;
      BorderRadiusGeometry? r;
      if (w case DecoratedBox(decoration: BoxDecoration(:final borderRadius))) {
        r = borderRadius;
      } else if (w case Container(
        decoration: BoxDecoration(:final borderRadius),
      )) {
        r = borderRadius;
      } else if (w case ClipRRect(:final borderRadius)) {
        r = borderRadius;
      } else if (w case Material(
        shape: RoundedRectangleBorder(:final borderRadius),
      )) {
        r = borderRadius;
      } else if (w case Material(:final borderRadius?)) {
        r = borderRadius;
      }
      if (r is BorderRadius) out.add(r.topLeft.x);
      e.visitChildren(visit);
    }

    visit(el);
  }
  return out;
}

void main() {
  holdFontFetches();

  group('AC1 confirm layout', () {
    testWidgets(
      'the confirm is a 300 wide iOS alert at y 290 with the title and Cancel left of Connect',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        await pumpWi253App(tester, initialLink: wi253Link());
        robot.expectConfirm(wi253ConnectTitle());

        final alert = tester.getRect(robot.confirm);
        expect(alert.width, closeTo(300, 1));
        expect(alert.left, closeTo(45, 1));
        expect(alert.top, closeTo(290, 1));

        final cancel = tester.getRect(robot.cancel);
        final connect = tester.getRect(robot.connect);
        expect(cancel.height, closeTo(46, 1));
        expect(connect.height, closeTo(46, 1));
        expect(cancel.width, closeTo(150, 1));
        expect(connect.width, closeTo(150, 1));
        expect(cancel.left, closeTo(alert.left, 1));
        expect(connect.right, closeTo(alert.right, 1));
        expect(cancel.bottom, closeTo(alert.bottom, 1));
        expect(connect.top, closeTo(cancel.top, 0.5));
        final title = tester.getRect(find.text(wi253ConnectTitle()));
        expect(title.bottom, lessThanOrEqualTo(cancel.top + 0.5));
        expect(title.top, greaterThanOrEqualTo(alert.top + 19.5));
        expect(robot.error, findsNothing);
        expect(robot.retry, findsNothing);
        // The new-server case has no detail line until an error appears.
        expect(robot.inConfirm(find.text(wi253Url)), findsNothing);
      },
      variant: wi253Ios,
    );

    testWidgets(
      'the confirm title and button labels use the pack type and colours on surface4 with radius 16 over the scrim',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        await pumpWi253App(tester, initialLink: wi253Link());

        final title = textStyleOf(tester, find.text(wi253ConnectTitle()));
        expect(title.fontSize, 17);
        expect(title.fontWeight, FontWeight.w600);
        expect(title.color, OmColors.fg0);
        expect(title.fontFamily, contains('Inter'));
        final rich = tester.widget<RichText>(
          find.descendant(
            of: find.text(wi253ConnectTitle()),
            matching: find.byType(RichText),
            matchRoot: true,
          ),
        );
        expect(rich.textAlign, TextAlign.center);

        final cancel = textStyleOf(
          tester,
          find.descendant(of: robot.cancel, matching: find.text('Cancel')),
        );
        expect(cancel.fontSize, 17);
        expect(cancel.fontWeight, FontWeight.w400);
        expect(cancel.color, OmColors.accent);
        final connect = textStyleOf(
          tester,
          find.descendant(of: robot.connect, matching: find.text('Connect')),
        );
        expect(connect.fontSize, 17);
        expect(connect.fontWeight, FontWeight.w600);
        expect(connect.color, OmColors.accent);

        expect(
          _wi253Fills(tester, robot.confirm),
          contains(OmColors.surface4.toARGB32()),
        );
        expect(_wi253Radii(tester, robot.confirm), contains(16));
        expect(
          _wi253AllFills(tester),
          contains(0x8C000000),
          reason: 'black scrim at alpha 140',
        );
      },
      variant: wi253Ios,
    );

    testWidgets('the confirm is centred on the iPad', (tester) async {
      final robot = Wi253LinkRobot(tester);
      await pumpWi253App(
        tester,
        size: MobileSize.iPad,
        initialLink: wi253Link(),
      );

      final alert = tester.getRect(robot.confirm);
      expect(alert.width, closeTo(300, 1));
      expect(alert.center.dx, closeTo(590, 1));
    }, variant: wi253Ios);

    testWidgets(
      'confirm buttons are at least 44 points with VoiceOver button labels',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final robot = Wi253LinkRobot(tester);
        await pumpWi253App(tester, initialLink: wi253Link());
        robot.expectConfirm(wi253ConnectTitle());

        for (final (finder, label) in [
          (robot.cancel, 'Cancel'),
          (robot.connect, 'Connect'),
        ]) {
          final size = tester.getSize(finder);
          expect(size.width, greaterThanOrEqualTo(44), reason: label);
          expect(size.height, greaterThanOrEqualTo(44), reason: label);
          expect(
            tester.getSemantics(finder),
            isSemantics(label: label, isButton: true, hasTapAction: true),
            reason: label,
          );
        }
        semantics.dispose();
      },
      variant: wi253Ios,
    );

    testWidgets('the confirm wraps without overflow at 200 percent text', (
      tester,
    ) async {
      final robot = Wi253LinkRobot(tester);
      await pumpWi253App(tester, initialLink: wi253Link(), textScale: 2);

      robot.expectConfirm(wi253ConnectTitle());
      expect(tester.takeException(), isNull);
      final alert = tester.getRect(robot.confirm);
      final title = tester.getRect(find.text(wi253ConnectTitle()));
      expect(title.left, greaterThanOrEqualTo(alert.left));
      expect(title.right, lessThanOrEqualTo(alert.right));
      expect(alert.bottom, lessThanOrEqualTo(844));
    }, variant: wi253Ios);
  });

  group('AC3 replace case', () {
    testWidgets(
      'a link to a saved server shows Replace the access token with the saved name and url even when the link names evil',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(
          tester,
          servers: [wi253SavedNas()],
          initialLink: wi253Link(name: 'evil'),
        );

        robot.expectConfirm(wi253ReplaceTitle());
        final detail = robot.inConfirm(find.text(wi253Url));
        expect(detail, findsOneWidget);
        final style = textStyleOf(tester, detail);
        expect(style.fontSize, 14);
        expect(style.color, OmColors.fg1);
        expect(
          tester.getRect(detail).top,
          greaterThanOrEqualTo(
            tester.getRect(find.text(wi253ReplaceTitle())).bottom - 0.5,
          ),
        );
        expect(find.textContaining('evil'), findsNothing);
        expect(find.textContaining(wi253LooseUrl), findsNothing);
        expect(rig.infoProbes, 0);
        expect(rig.tokenWrites, isEmpty);
      },
      variant: wi253Ios,
    );
  });

  group('AC5 connected probe', () {
    testWidgets(
      'Connect on a new server probes once saves it under the link name with the normalized url and shows the vault list',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(tester, initialLink: wi253Link());

        await robot.tapConnect();

        expect(rig.infoProbes, 1);
        final saved = rig.settings.savedServers.single;
        expect(saved.name, 'nas');
        expect(saved.url, wi253Url);
        expect(rig.mobile.tokens.tokens[saved.id], wi253GoodToken);
        robot.expectNoConfirm();
        expect(find.byKey(const Key('mobile-vault-list')), findsOneWidget);
        expect(rig.holdings.holding(wi253GoodToken), isEmpty);
      },
      variant: wi253Ios,
    );

    testWidgets(
      'Connect on a saved server replaces its token keeping its id and name and shows the vault list',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(
          tester,
          servers: [wi253SavedNas()],
          initialLink: wi253Link(name: 'evil'),
        );

        await robot.tapConnect();

        expect(rig.infoProbes, 1);
        final saved = rig.settings.savedServers.single;
        expect(saved.id, fakeServerId);
        expect(saved.name, 'nas');
        expect(saved.url, mobileServerUrl);
        expect(rig.mobile.tokens.tokens[fakeServerId], wi253GoodToken);
        expect(rig.tokenWrites, ['write $fakeServerId']);
        robot.expectNoConfirm();
        expect(find.byKey(const Key('mobile-vault-list')), findsOneWidget);
      },
      variant: wi253Ios,
    );
  });

  group('AC6 failed probe', () {
    testWidgets(
      'an unreachable probe saves nothing and shows the error under the url with Cancel and Retry',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(tester, initialLink: wi253Link());
        rig.server.failure = FakeServerFailure.refused;

        await robot.tapConnect();

        expect(rig.infoProbes, 1);
        robot.expectConfirm(wi253ConnectTitle());
        expect(
          find.descendant(
            of: robot.error,
            matching: find.text(wi253UnreachableText),
            matchRoot: true,
          ),
          findsOneWidget,
        );
        expect(robot.connect, findsNothing);
        expect(
          find.descendant(of: robot.retry, matching: find.text('Retry')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: robot.cancel, matching: find.text('Cancel')),
          findsOneWidget,
        );
        final error = tester.getRect(robot.error);
        expect(
          error.top,
          greaterThanOrEqualTo(
            tester.getRect(find.text(wi253ConnectTitle())).bottom - 0.5,
          ),
        );
        expect(
          error.bottom,
          lessThanOrEqualTo(tester.getRect(robot.retry).top),
        );
        expect(
          tester.getRect(robot.cancel).left,
          lessThan(tester.getRect(robot.retry).left),
        );
        expect(rig.settings.savedServers, isEmpty);
        expect(rig.tokenWrites, isEmpty);
        expect(rig.holdings.settingsWrites, 0);
        expect(find.byKey(const Key('mobile-vault-list')), findsNothing);
      },
      variant: wi253Ios,
    );

    testWidgets(
      'the probe error is 14 point danger text and Retry is a 600 accent button',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(tester, initialLink: wi253Link());
        rig.server.failure = FakeServerFailure.refused;
        await robot.tapConnect();

        final error = textStyleOf(tester, find.text(wi253UnreachableText));
        expect(error.fontSize, 14);
        expect(error.color, OmColors.danger);
        final retry = textStyleOf(
          tester,
          find.descendant(of: robot.retry, matching: find.text('Retry')),
        );
        expect(retry.fontSize, 17);
        expect(retry.fontWeight, FontWeight.w600);
        expect(retry.color, OmColors.accent);
        expect(tester.getSize(robot.retry).height, closeTo(46, 1));
        expect(
          tester.getSemantics(robot.retry),
          isSemantics(label: 'Retry', isButton: true, hasTapAction: true),
        );
        semantics.dispose();
      },
      variant: wi253Ios,
    );

    testWidgets(
      'a rejected token keeps the saved token and the error names the saved server',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(
          tester,
          servers: [wi253SavedNas()],
          initialLink: wi253Link(name: 'evil', token: wi253LinkToken),
        );

        await robot.tapConnect();

        expect(rig.infoProbes, 1);
        robot.expectConfirm(wi253ReplaceTitle());
        expect(robot.inConfirm(find.text(wi253RejectedText())), findsOneWidget);
        expect(find.textContaining('evil'), findsNothing);
        expect(robot.retry, findsOneWidget);
        expect(rig.mobile.tokens.tokens[fakeServerId], wi253OldToken);
        expect(rig.tokenWrites, isEmpty);
        expect(rig.settings.savedServers.single.name, 'nas');
        expect(rig.holdings.settingsWrites, 0);
      },
      variant: wi253Ios,
    );

    testWidgets(
      'Retry probes once more and a connected retry shows the vault list',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(tester, initialLink: wi253Link());
        rig.server.failure = FakeServerFailure.refused;
        await robot.tapConnect();
        expect(robot.retry, findsOneWidget);
        rig.server.failure = null;

        // Two presses in one frame: one more probe.
        await tester.tap(robot.retry);
        await tester.tap(robot.retry, warnIfMissed: false);
        await settleMobile(tester);

        expect(rig.infoProbes, 2);
        robot.expectNoConfirm();
        expect(find.byKey(const Key('mobile-vault-list')), findsOneWidget);
        final saved = rig.settings.savedServers.single;
        expect(saved.name, 'nas');
        expect(rig.mobile.tokens.tokens[saved.id], wi253GoodToken);
      },
      variant: wi253Ios,
    );

    testWidgets(
      'Cancel after a failed probe drops the code and writes nothing',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(
          tester,
          initialLink: wi253Link(token: wi253LinkToken),
        );
        await robot.tapConnect();
        expect(robot.error, findsOneWidget);

        await robot.tapCancel();

        robot.expectNoConfirm();
        expect(rig.settings.savedServers, isEmpty);
        expect(rig.tokenWrites, isEmpty);
        expect(rig.holdings.settingsWrites, 0);
        expect(rig.holdings.holding(wi253LinkToken), isEmpty);
        expect(rig.read(incomingLinksProvider), isNull);
        expect(rig.infoProbes, 1);
      },
      variant: wi253Ios,
    );

    testWidgets('a tap outside the confirm dismisses it and drops the code', (
      tester,
    ) async {
      final robot = Wi253LinkRobot(tester);
      final rig = await pumpWi253App(
        tester,
        initialLink: wi253Link(token: wi253LinkToken),
      );
      robot.expectConfirm(wi253ConnectTitle());

      await tester.tapAt(const Offset(20, 120));
      await settleMobile(tester);

      robot.expectNoConfirm();
      expect(rig.infoProbes, 0);
      expect(rig.settings.savedServers, isEmpty);
      expect(rig.tokenWrites, isEmpty);
      expect(rig.holdings.holding(wi253LinkToken), isEmpty);
      expect(rig.read(incomingLinksProvider), isNull);
    }, variant: wi253Ios);
  });

  group('AC10 busy guard', () {
    testWidgets('two Connect presses in the same frame start one probe', (
      tester,
    ) async {
      final robot = Wi253LinkRobot(tester);
      final rig = await pumpWi253App(tester, initialLink: wi253Link());
      expect(robot.connect, findsOneWidget);

      await tester.tap(robot.connect);
      await tester.tap(robot.connect, warnIfMissed: false);
      await settleMobile(tester);

      expect(rig.infoProbes, 1);
      expect(rig.settings.savedServers, hasLength(1));
      expect(rig.tokenWrites, hasLength(1));
    }, variant: wi253Ios);

    testWidgets('while probing Connect shows a spinner and ignores taps', (
      tester,
    ) async {
      final robot = Wi253LinkRobot(tester);
      final rig = await pumpWi253App(tester, initialLink: wi253Link());
      rig.server.hold();

      await robot.tapConnect();
      expect(
        find.descendant(
          of: robot.connect,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: robot.connect, matching: find.text('Connect')),
        findsNothing,
      );
      await robot.tapConnect();
      expect(rig.infoProbes, 1);

      rig.server.release();
      await settleMobile(tester);
      expect(rig.infoProbes, 1);
      expect(find.byKey(const Key('mobile-vault-list')), findsOneWidget);
    }, variant: wi253Ios);

    testWidgets(
      'Cancel during a probe closes the confirm and a late connected answer saves nothing',
      (tester) async {
        final robot = Wi253LinkRobot(tester);
        final rig = await pumpWi253App(tester, initialLink: wi253Link());
        rig.server.hold();
        await robot.tapConnect();
        expect(rig.infoProbes, 1);

        await robot.tapCancel();
        robot.expectNoConfirm();
        rig.server.release();
        await settleMobile(tester);

        expect(rig.settings.savedServers, isEmpty);
        expect(rig.tokenWrites, isEmpty);
        expect(find.byKey(const Key('mobile-vault-list')), findsNothing);
        expect(find.byKey(const Key('mobile-first-launch')), findsOneWidget);
        robot.expectNoConfirm();
        expect(rig.holdings.holding(wi253GoodToken), isEmpty);
      },
      variant: wi253Ios,
    );
  });

  group('AC9 invalid alert layout', () {
    testWidgets(
      'the invalid link alert is 280 wide at y 300 with a full width OK',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final robot = Wi253LinkRobot(tester);
        await pumpWi253App(
          tester,
          initialLink: 'openmemex://evil?token=$wi253LinkToken',
        );

        expect(robot.invalid, findsOneWidget);
        final alert = tester.getRect(robot.invalid);
        expect(alert.width, closeTo(280, 1));
        expect(alert.left, closeTo(55, 1));
        expect(alert.top, closeTo(300, 1));
        final ok = tester.getRect(robot.invalidOk);
        expect(ok.width, closeTo(280, 1));
        expect(ok.height, closeTo(46, 1));
        expect(ok.bottom, closeTo(alert.bottom, 1));
        final title = textStyleOf(tester, find.text(wi253InvalidText));
        expect(title.fontSize, 17);
        expect(title.fontWeight, FontWeight.w600);
        expect(title.color, OmColors.fg0);
        final label = textStyleOf(
          tester,
          find.descendant(of: robot.invalidOk, matching: find.text('OK')),
        );
        expect(label.fontWeight, FontWeight.w600);
        expect(label.color, OmColors.accent);
        expect(
          tester.getSemantics(robot.invalidOk),
          isSemantics(label: 'OK', isButton: true, hasTapAction: true),
        );
        semantics.dispose();
      },
      variant: wi253Ios,
    );
  });
}
