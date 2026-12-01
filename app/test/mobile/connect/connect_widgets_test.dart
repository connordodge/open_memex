// WI #252 (A3, pack common.md, Spec #248 Req 20): the shared connect-screen
// controls. Each button reads as a labelled button of at least 44 points,
// a busy nav button shows a spinner in place of its label and ignores taps,
// a button with no handler ignores taps, and the error box and banner carry
// their copy and live region.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/connect/connect_widgets.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(body: Center(child: child)),
);

TextStyle _styleOf(WidgetTester tester, String text) =>
    tester.widget<Text>(find.text(text)).style!;

void main() {
  holdFontFetches();

  group('AC20 ConnectNavButton', () {
    testWidgets('a nav button taps once and reads as a labelled button', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      var taps = 0;
      await tester.pumpWidget(
        _host(ConnectNavButton(label: 'Cancel', onTap: () => taps++)),
      );

      await tester.tap(find.byType(ConnectNavButton));
      expect(taps, 1);
      expect(
        tester.getSemantics(find.byType(ConnectNavButton)),
        isSemantics(label: 'Cancel', isButton: true, hasTapAction: true),
      );
      expect(
        tester.getSize(find.byType(ConnectNavButton)).height,
        greaterThanOrEqualTo(44),
      );
      semantics.dispose();
    });

    testWidgets(
      'a busy nav button shows a spinner not its label and ignores taps',
      (tester) async {
        final semantics = tester.ensureSemantics();
        var taps = 0;
        await tester.pumpWidget(
          _host(
            ConnectNavButton(label: 'Connect', busy: true, onTap: () => taps++),
          ),
        );

        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(find.text('Connect'), findsNothing);
        await tester.tap(find.byType(ConnectNavButton));
        expect(taps, 0);
        expect(
          tester.getSemantics(find.byType(ConnectNavButton)),
          isSemantics(label: 'Connect', isButton: true),
        );
        expect(
          tester.getSemantics(find.byType(ConnectNavButton)),
          isNot(isSemantics(hasTapAction: true)),
        );
        semantics.dispose();
      },
    );

    testWidgets(
      'a nav button that is not busy shows its label and no spinner',
      (tester) async {
        await tester.pumpWidget(
          _host(ConnectNavButton(label: 'Connect', onTap: () {})),
        );

        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.text('Connect'), findsOneWidget);
      },
    );

    testWidgets(
      'a nav button with no handler ignores taps and offers no tap action',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await tester.pumpWidget(
          _host(const ConnectNavButton(label: 'Back', onTap: null)),
        );

        await tester.tap(find.byType(ConnectNavButton));
        expect(
          tester.getSemantics(find.byType(ConnectNavButton)),
          isNot(isSemantics(hasTapAction: true)),
        );
        semantics.dispose();
      },
    );

    testWidgets(
      'a nav button is accent and regular by default and bold in its own colour on request',
      (tester) async {
        await tester.pumpWidget(
          _host(ConnectNavButton(label: 'Plain', onTap: () {})),
        );
        expect(_styleOf(tester, 'Plain').color, OmColors.accent);
        expect(_styleOf(tester, 'Plain').fontWeight, FontWeight.w400);

        await tester.pumpWidget(
          _host(
            ConnectNavButton(
              label: 'Strong',
              bold: true,
              color: OmColors.fg0,
              onTap: () {},
            ),
          ),
        );
        expect(_styleOf(tester, 'Strong').color, OmColors.fg0);
        expect(_styleOf(tester, 'Strong').fontWeight, FontWeight.w600);
      },
    );

    testWidgets('an icon only nav button draws its child and reads its label', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        _host(
          ConnectNavButton(
            label: 'Show token',
            onTap: () {},
            child: const SizedBox(key: Key('wi252-eye'), width: 22, height: 22),
          ),
        ),
      );

      expect(find.byKey(const Key('wi252-eye')), findsOneWidget);
      expect(find.text('Show token'), findsNothing);
      expect(
        tester.getSemantics(find.byType(ConnectNavButton)),
        isSemantics(label: 'Show token', isButton: true, hasTapAction: true),
      );
      semantics.dispose();
    });
  });

  group('AC20 ConnectButton', () {
    testWidgets(
      'a button taps once, is 52 high and reads as a labelled button',
      (tester) async {
        final semantics = tester.ensureSemantics();
        var taps = 0;
        await tester.pumpWidget(
          _host(ConnectButton(label: 'Connect', onTap: () => taps++)),
        );

        await tester.tap(find.byType(ConnectButton));
        expect(taps, 1);
        expect(
          tester.getSemantics(find.byType(ConnectButton)),
          isSemantics(label: 'Connect', isButton: true, hasTapAction: true),
        );
        expect(
          tester.getSize(find.byType(ConnectButton)).height,
          closeTo(52, 0.5),
        );
        semantics.dispose();
      },
    );

    testWidgets(
      'a secondary button is surface3 with the ring and fg0 text and a primary one is accent',
      (tester) async {
        await tester.pumpWidget(
          _host(ConnectButton(label: 'Second', onTap: () {})),
        );
        var box = tester.widget<Container>(
          find.descendant(
            of: find.byType(ConnectButton),
            matching: find.byType(Container),
          ),
        );
        var decoration = box.decoration! as BoxDecoration;
        expect(decoration.color, OmColors.surface3);
        expect(decoration.border, isNotNull);
        expect(_styleOf(tester, 'Second').color, OmColors.fg0);
        expect(_styleOf(tester, 'Second').fontWeight, FontWeight.w500);

        await tester.pumpWidget(
          _host(ConnectButton(label: 'First', primary: true, onTap: () {})),
        );
        box = tester.widget<Container>(
          find.descendant(
            of: find.byType(ConnectButton),
            matching: find.byType(Container),
          ),
        );
        decoration = box.decoration! as BoxDecoration;
        expect(decoration.color, OmColors.accent);
        expect(decoration.border, isNull);
        expect(_styleOf(tester, 'First').color, OmColors.accentFg);
        expect(_styleOf(tester, 'First').fontWeight, FontWeight.w600);
      },
    );

    testWidgets(
      'a secondary button fill alpha defaults to opaque and follows fillAlpha',
      (tester) async {
        Color? fill() =>
            (tester
                        .widget<Container>(
                          find.descendant(
                            of: find.byType(ConnectButton),
                            matching: find.byType(Container),
                          ),
                        )
                        .decoration!
                    as BoxDecoration)
                .color;

        await tester.pumpWidget(_host(ConnectButton(label: 'A', onTap: () {})));
        expect(fill(), OmColors.surface3.withAlpha(255));

        await tester.pumpWidget(
          _host(ConnectButton(label: 'A', fillAlpha: 230, onTap: () {})),
        );
        expect(fill(), OmColors.surface3.withAlpha(230));
      },
    );

    testWidgets(
      'a button is one leaf semantics node holding only its own label',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await tester.pumpWidget(
          _host(ConnectButton(label: 'Connect', icon: Icons.add, onTap: () {})),
        );

        final node = tester.getSemantics(find.byType(ConnectButton));
        expect(node.label, 'Connect');
        // excludeSemantics: the label Text and the icon are not nodes of
        // their own.
        expect(node.childrenCount, 0);
        semantics.dispose();
      },
    );

    testWidgets(
      'a button with no handler ignores taps and offers no tap action',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await tester.pumpWidget(
          _host(const ConnectButton(label: 'Wait', onTap: null)),
        );

        await tester.tap(find.byType(ConnectButton));
        expect(
          tester.getSemantics(find.byType(ConnectButton)),
          isNot(isSemantics(hasTapAction: true)),
        );
        semantics.dispose();
      },
    );
  });

  group('AC20 error box and banner', () {
    testWidgets(
      'the error box shows its title in danger and each line under it',
      (tester) async {
        await tester.pumpWidget(
          _host(const ConnectErrorBox(title: 'Nope', lines: ['One', 'Two'])),
        );

        expect(_styleOf(tester, 'Nope').color, OmColors.danger);
        expect(_styleOf(tester, 'Nope').fontWeight, FontWeight.w600);
        final nope = tester.getRect(find.text('Nope'));
        final one = tester.getRect(find.text('One'));
        final two = tester.getRect(find.text('Two'));
        expect(one.top, greaterThanOrEqualTo(nope.bottom));
        expect(two.top, greaterThanOrEqualTo(one.bottom));
        // 2 px under the title, 6 px between lines (pack 252).
        expect(one.top - nope.bottom, closeTo(2, 3));
        expect(two.top - one.bottom, closeTo(6, 3));
      },
    );

    testWidgets('the error box with no lines shows only its title', (
      tester,
    ) async {
      await tester.pumpWidget(_host(const ConnectErrorBox(title: 'Alone')));

      expect(find.text('Alone'), findsOneWidget);
      expect(find.byType(Text), findsOneWidget);
      expect(
        tester.getSize(find.byType(ConnectErrorBox)).height,
        greaterThanOrEqualTo(51),
      );
    });

    testWidgets(
      'the banner reads its text as a live region and is at least 56 high',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await tester.pumpWidget(_host(const ConnectBanner(text: 'Heads up')));

        expect(
          tester.getSemantics(find.text('Heads up')),
          isSemantics(label: 'Heads up', isLiveRegion: true),
        );
        expect(
          tester.getSize(find.byType(ConnectBanner)).height,
          greaterThanOrEqualTo(56),
        );
        semantics.dispose();
      },
    );
  });

  group('AC20 nav bar', () {
    testWidgets('the nav bar is 44 high with a centred header title', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        _host(
          const SizedBox(
            width: 390,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ConnectNavBar(
                  leading: SizedBox(width: 60, height: 44),
                  title: 'Scan connect code',
                  trailing: SizedBox(width: 44, height: 44),
                ),
              ],
            ),
          ),
        ),
      );

      expect(
        tester.getSize(find.byType(ConnectNavBar)).height,
        closeTo(44, 0.5),
      );
      expect(
        tester.getSemantics(find.text('Scan connect code')),
        isSemantics(label: 'Scan connect code', isHeader: true),
      );
      final title = tester.getRect(find.text('Scan connect code'));
      expect(
        title.center.dx,
        closeTo(tester.getRect(find.byType(ConnectNavBar)).center.dx, 30),
      );
      semantics.dispose();
    });

    testWidgets('the nav bar with no title shows only its leading control', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          const SizedBox(
            width: 390,
            child: ConnectNavBar(leading: Text('Back')),
          ),
        ),
      );

      expect(find.text('Back'), findsOneWidget);
      expect(find.byType(Semantics), findsWidgets);
    });
  });
}
