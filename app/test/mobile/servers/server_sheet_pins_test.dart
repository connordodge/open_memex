// WI #256 (A7, Spec #248 Req 23, 53, rulings C4, Q14, pack 256): the flags
// and colours of the chip and the sheet that the AC rows only imply: the
// chip's status dot for each connection status, the checked row's selected
// flag, the eyebrow header, the unreachable row's live region, the colours
// of the destructive row and the unsent line, and the spinner on the row a
// switch is opening while other rows do nothing.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_pump.dart' show settleMobile;
import '../../support/mobile_servers_rig.dart';

/// The colour of the first Text drawing [text] under the sheet.
Color? _textColor(WidgetTester tester, String text) =>
    tester.widget<Text>(find.text(text).first).style?.color;

void main() {
  holdFontFetches();

  group('the chip dot follows the connection status', () {
    for (final (name, status, unsent, color) in [
      (
        'the dot with the server token rejected is danger even with items unsent',
        HostedConnectionStatus.tokenRejected,
        1,
        OmColors.danger,
      ),
      (
        'the dot with the server token rejected with nothing unsent is danger',
        HostedConnectionStatus.tokenRejected,
        0,
        OmColors.danger,
      ),
      (
        'the dot with the server unreachable with nothing unsent is warn',
        HostedConnectionStatus.unreachable,
        0,
        OmColors.warn,
      ),
      (
        'the dot with the server unreachable with items unsent is warn',
        HostedConnectionStatus.unreachable,
        1,
        OmColors.warn,
      ),
      (
        'the dot with the server connected with nothing unsent is accent',
        HostedConnectionStatus.connected,
        0,
        OmColors.accent,
      ),
      (
        'the dot with the server incompatible with nothing unsent is accent',
        HostedConnectionStatus.incompatible,
        0,
        OmColors.accent,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await pumpWi256App(tester);
        await rig.queueUnsent(tester, wi256HomeRef, edits: unsent);
        rig.container
                .read(hostedConnectionStatusProvider(wi256NasId).notifier)
                .state =
            status;
        await settleMobile(tester);

        expect(wi256DotColor(tester), color);
      }, variant: wi256Ios);
    }
  });

  group('the sheet rows read as the board has them', () {
    testWidgets(
      'the open vault row is selected and the others are not and each eyebrow is a header',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpWi256App(tester);
        await wi256OpenSheet(tester);

        expect(
          tester.getSemantics(
            find.byKey(wi256VaultRowKey(wi256NasId, wi256Home)),
          ),
          isSemantics(
            label: wi256Home,
            isButton: true,
            isSelected: true,
            hasTapAction: true,
          ),
        );
        for (final (id, name) in [
          (wi256NasId, wi256Recipes),
          (wi256NasId, wi256Work),
          (wi256OfficeId, wi256Team),
        ]) {
          expect(
            tester.getSemantics(find.byKey(wi256VaultRowKey(id, name))),
            isSemantics(
              label: name,
              isButton: true,
              isSelected: false,
              hasTapAction: true,
            ),
            reason: '$name is not the open vault',
          );
        }
        for (final eyebrow in [
          'NAS · 100.101.102.103:7878',
          'OFFICE · 100.88.4.12:7878',
        ]) {
          expect(
            tester.getSemantics(find.text(eyebrow)),
            isSemantics(label: eyebrow, isHeader: true),
            reason: '$eyebrow is a header',
          );
        }
        semantics.dispose();
      },
      variant: wi256Ios,
    );

    testWidgets(
      'the unreachable message is a live region and the rows keep their colours',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpWi256App(tester);
        await rig.queueUnsent(tester, wi256HomeRef, edits: 1);
        rig.office.failure = FakeServerFailure.refused;
        await wi256OpenSheet(tester);

        expect(
          tester.getSemantics(find.text("Can't reach office")),
          isSemantics(label: "Can't reach office", isLiveRegion: true),
        );
        expect(_textColor(tester, 'Remove server…'), isNotNull);
        expect(
          tester
              .widgetList<Text>(find.text('Remove server…'))
              .map((t) => t.style?.color),
          everyElement(OmColors.danger),
        );
        expect(
          _textColor(tester, '1 edit not saved to nas yet · retrying'),
          OmColors.warn,
        );
        expect(_textColor(tester, 'recipes'), OmColors.fg0);
        semantics.dispose();
      },
      variant: wi256Ios,
    );
  });

  group('a switch in flight', () {
    testWidgets(
      'shows a spinner on the opening row and the other rows do nothing until it ends',
      (tester) async {
        final rig = await pumpWi256App(tester);
        await wi256OpenSheet(tester);
        final team = find.byKey(wi256VaultRowKey(wi256OfficeId, wi256Team));
        rig.office.hold();

        await tester.ensureVisible(team);
        await tester.pump();
        await tester.tap(team);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(
          find.descendant(
            of: team,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
          reason: 'the opening row shows progress',
        );
        final mark = rig.nas.requests.length;
        final recipes = find.byKey(wi256VaultRowKey(wi256NasId, wi256Recipes));
        await tester.ensureVisible(recipes);
        await tester.pump();
        await tester.tap(recipes);
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          rig.nas.requests.length,
          mark,
          reason: 'a second switch does not start',
        );
        expect(
          find.descendant(
            of: find.byKey(wi256VaultRowKey(wi256NasId, wi256Home)),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsNothing,
        );

        rig.office.release();
        await wi256Settle(tester);

        expect(rig.read(currentVaultProvider), wi256TeamRef);
        expect(find.byKey(wi256SheetKey), findsNothing);
      },
      variant: wi256Ios,
    );
  });
}
