// WI #252 (A3, Spec #248 Req 7, board A3.1): with no saved server, launch
// shows first launch with "Scan connect code" and "Enter manually", 44 pt
// targets with VoiceOver labels, and no overflow at text scale 2.0.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_connect_rig.dart';
import '../../support/mobile_pump.dart';

const _footer =
    'On your Mac, open the vault picker and choose '
    '“connect a phone or iPad…” on your server\'s row.';

void main() {
  holdFontFetches();

  testWidgets(
    'first launch shows Open Memex with Scan connect code, Enter manually and the footer',
    (tester) async {
      await pumpWi252App(tester);

      expect(find.byKey(const Key('mobile-first-launch')), findsOneWidget);
      expect(find.text('Open Memex'), findsOneWidget);
      expect(
        find.text('Open a hosted vault from your vault server.'),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('mobile-first-scan')),
          matching: find.text('Scan connect code'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('mobile-first-manual')),
          matching: find.text('Enter manually'),
        ),
        findsOneWidget,
      );
      expect(find.text(_footer, findRichText: true), findsOneWidget);
    },
    variant: wi252Ios,
  );

  testWidgets(
    'first launch places the scan button above Enter manually and the footer below both',
    (tester) async {
      await pumpWi252App(tester);

      final scan = tester.getRect(find.byKey(const Key('mobile-first-scan')));
      final manual = tester.getRect(
        find.byKey(const Key('mobile-first-manual')),
      );
      final footer = tester.getRect(find.text(_footer, findRichText: true));
      final title = tester.getRect(find.text('Open Memex'));
      expect(title.bottom, lessThan(scan.top));
      expect(scan.bottom, lessThanOrEqualTo(manual.top));
      expect(manual.bottom, lessThanOrEqualTo(footer.top));
      // Pack 252: buttons 52 high, 334 wide at 390 points.
      expect(scan.height, closeTo(52, 0.5));
      expect(manual.height, closeTo(52, 0.5));
      expect(scan.width, closeTo(334, 0.5));
    },
    variant: wi252Ios,
  );

  testWidgets(
    'first launch Scan connect code opens the scan screen and Cancel returns',
    (tester) async {
      final rig = await pumpWi252App(tester);

      await wi252OpenScan(tester);
      expect(find.byKey(const Key('mobile-scan-screen')), findsOneWidget);
      expect(rig.scanner.starts, 1);

      await wi252Tap(tester, find.byKey(const Key('mobile-scan-cancel')));
      expect(find.byKey(const Key('mobile-scan-screen')), findsNothing);
      expect(find.byKey(const Key('mobile-first-launch')), findsOneWidget);
      expect(find.text('Open Memex'), findsOneWidget);
      expect(rig.scanner.active, isFalse, reason: 'Cancel stops the camera');
    },
    variant: wi252Ios,
  );

  testWidgets(
    'first launch Enter manually opens Enter manually and Cancel returns',
    (tester) async {
      await pumpWi252App(tester);

      await wi252OpenManual(tester);
      expect(find.byKey(const Key('mobile-manual-url')), findsOneWidget);

      await wi252Tap(tester, find.byKey(const Key('mobile-manual-cancel')));
      expect(find.byKey(const Key('mobile-manual-url')), findsNothing);
      expect(find.text('Open Memex'), findsOneWidget);
    },
    variant: wi252Ios,
  );

  testWidgets(
    'first launch buttons are at least 44 points with VoiceOver button labels',
    (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpWi252App(tester);

      for (final (key, label) in [
        ('mobile-first-scan', 'Scan connect code'),
        ('mobile-first-manual', 'Enter manually'),
      ]) {
        final finder = find.byKey(Key(key));
        final size = tester.getSize(finder);
        expect(size.width, greaterThanOrEqualTo(44), reason: key);
        expect(size.height, greaterThanOrEqualTo(44), reason: key);
        expect(
          tester.getSemantics(finder),
          isSemantics(label: label, isButton: true, hasTapAction: true),
          reason: key,
        );
      }
      semantics.dispose();
    },
    variant: wi252Ios,
  );

  testWidgets('first launch lays out at text scale 2 with no overflow', (
    tester,
  ) async {
    await pumpWi252App(tester, textScale: 2.0);

    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('mobile-first-launch')), findsOneWidget);
    expect(find.text('Open Memex'), findsOneWidget);
    // Both buttons can be reached (scrolled to when the column is taller
    // than the screen).
    for (final key in ['mobile-first-scan', 'mobile-first-manual']) {
      final finder = find.byKey(Key(key));
      expect(finder, findsOneWidget);
      await tester.ensureVisible(finder);
      await tester.pump();
      final rect = tester.getRect(finder);
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(MobileSize.iPhone.window.width));
      expect(tester.getSize(finder).height, greaterThanOrEqualTo(44));
    }
    expect(tester.takeException(), isNull);
  }, variant: wi252Ios);

  testWidgets(
    'first launch footer is drawn in two colours with the quoted menu item in fg0',
    (tester) async {
      await pumpWi252App(tester);

      final rich = tester.widget<RichText>(
        find.text(_footer, findRichText: true),
      );
      final quoted = <Color?>{};
      final other = <Color?>{};
      void walk(InlineSpan span, Color? inherited) {
        if (span is! TextSpan) return;
        final color = span.style?.color ?? inherited;
        final text = span.text;
        if (text != null && text.trim().isNotEmpty) {
          (text.contains('connect a phone or iPad') ? quoted : other).add(
            color,
          );
        }
        for (final child in span.children ?? const <InlineSpan>[]) {
          walk(child, color);
        }
      }

      walk(rich.text, null);
      // Pack 252: the quoted menu item in fg0, the rest in fg2.
      expect(quoted, {OmColors.fg0});
      expect(other, {OmColors.fg2});
    },
    variant: wi252Ios,
  );
}
