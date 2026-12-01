// WI #256 (A7, Spec #248 Req 23, ruling C4, pack 256 "Vault chip"): the
// vault chip in B1's nav-bar slot. It shows the open vault's name, a
// chevron and the server's status dot; its badge counts every unsent item
// on the open vault's server (edits plus photos, across its vaults). Its
// VoiceOver label names the vault, the server and the count.
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/theme/colors.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_servers_rig.dart';

void main() {
  holdFontFetches();

  group(
    'AC1 the chip shows the vault, the dot and the server unsent count',
    () {
      testWidgets(
        'the nav bar chip shows home with a chevron and an accent dot and no badge when nothing is unsent',
        (tester) async {
          await pumpWi256App(tester);

          expect(wi256Chip(), findsOneWidget);
          expect(
            find.descendant(
              of: find.byKey(const Key('mobile-vault-chip-slot')),
              matching: find.byKey(wi256ChipKey),
            ),
            findsOneWidget,
            reason: 'the chip fills the nav bar slot B1 owns',
          );
          expect(
            find.descendant(of: wi256Chip(), matching: find.text(wi256Home)),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: wi256Chip(),
              matching: find.byIcon(LucideIcons.chevronDown),
            ),
            findsOneWidget,
          );
          expect(wi256DotColor(tester), OmColors.accent);
          expect(find.byKey(wi256BadgeKey), findsNothing);
        },
        variant: wi256Ios,
      );

      testWidgets('one edit in home reads 1 and turns the dot warn', (
        tester,
      ) async {
        final rig = await pumpWi256App(tester);
        await rig.queueUnsent(tester, wi256HomeRef, edits: 1);

        expect(
          find.descendant(
            of: find.byKey(wi256BadgeKey),
            matching: find.text('1'),
          ),
          findsOneWidget,
        );
        expect(wi256DotColor(tester), OmColors.warn);
      }, variant: wi256Ios);

      testWidgets('one edit in home plus one photo in recipes reads 2', (
        tester,
      ) async {
        final rig = await pumpWi256App(tester);
        await rig.queueUnsent(tester, wi256HomeRef, edits: 1);
        await rig.queueUnsent(tester, wi256RecipesRef, photos: 1);

        expect(
          find.descendant(
            of: find.byKey(wi256BadgeKey),
            matching: find.text('2'),
          ),
          findsOneWidget,
        );
      }, variant: wi256Ios);

      testWidgets(
        'items queued on another server are not counted on the chip',
        (tester) async {
          final rig = await pumpWi256App(tester);
          await rig.queueUnsent(tester, wi256TeamRef, edits: 2, photos: 1);
          await rig.queueUnsent(tester, wi256WorkRef, edits: 1);

          expect(
            find.descendant(
              of: find.byKey(wi256BadgeKey),
              matching: find.text('1'),
            ),
            findsOneWidget,
            reason: 'only the open vault server items count',
          );
        },
        variant: wi256Ios,
      );

      testWidgets('the badge drops once the last unsent item is gone', (
        tester,
      ) async {
        final rig = await pumpWi256App(tester);
        await rig.queueUnsent(tester, wi256HomeRef, edits: 1);
        expect(find.byKey(wi256BadgeKey), findsOneWidget);

        rig.queue.remove(wi256HomeRef, 'wi256-home-edit-0');
        await settleMobile(tester);

        expect(find.byKey(wi256BadgeKey), findsNothing);
        expect(wi256DotColor(tester), OmColors.accent);
      }, variant: wi256Ios);

      testWidgets('a count above 99 reads 99+ on a 20 high warn pill', (
        tester,
      ) async {
        final rig = await pumpWi256App(tester);
        await rig.queueUnsent(tester, wi256WorkRef, edits: 100);

        expect(
          find.descendant(
            of: find.byKey(wi256BadgeKey),
            matching: find.text('99+'),
          ),
          findsOneWidget,
        );
        expect(
          tester.getSize(find.byKey(wi256BadgeKey)).height,
          closeTo(20, 0.5),
        );
      }, variant: wi256Ios);

      testWidgets('a count of exactly 99 reads 99', (tester) async {
        final rig = await pumpWi256App(tester);
        await rig.queueUnsent(tester, wi256WorkRef, edits: 99);

        expect(
          find.descendant(
            of: find.byKey(wi256BadgeKey),
            matching: find.text('99'),
          ),
          findsOneWidget,
        );
      }, variant: wi256Ios);

      testWidgets('the iPad top bar shows the chip with its count', (
        tester,
      ) async {
        final rig = await pumpWi256App(tester, size: MobileSize.iPad);
        await rig.queueUnsent(tester, wi256HomeRef, edits: 1, photos: 1);

        expect(wi256Chip(), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(wi256BadgeKey),
            matching: find.text('2'),
          ),
          findsOneWidget,
        );
      }, variant: wi256Ios);
    },
  );

  group('AC17 the chip label and target size', () {
    testWidgets(
      'the chip reads Vault home on nas with the unsent count as one 44 by 44 button',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpWi256App(tester);
        await rig.queueUnsent(tester, wi256HomeRef, edits: 1, photos: 1);

        final label = find.bySemanticsLabel('Vault home on nas, 2 not saved');
        expect(label, findsOneWidget);
        final node = tester.getSemantics(label);
        expect(
          node,
          isSemantics(
            label: 'Vault home on nas, 2 not saved',
            isButton: true,
            hasTapAction: true,
          ),
        );
        expect(node.rect.width, greaterThanOrEqualTo(44));
        expect(node.rect.height, greaterThanOrEqualTo(44));
        semantics.dispose();
      },
      variant: wi256Ios,
    );

    testWidgets(
      'with nothing unsent the chip label names the vault and no count',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpWi256App(tester);

        final labels = wi256SemanticsLabels(tester)
            .where((l) => l.startsWith('Vault home on nas'))
            .toList();
        expect(labels, hasLength(1));
        expect(labels.single, isNot(contains('not saved')));
        semantics.dispose();
      },
      variant: wi256Ios,
    );

    testWidgets('a tap at the edge of the 44 high target opens the sheet', (
      tester,
    ) async {
      await pumpWi256App(tester);
      final chip = tester.getRect(wi256Chip());
      // The drawn chip is 32 high; the target reaches 44 around it.
      final edge = Offset(chip.center.dx, chip.center.dy + 21);

      await tester.tapAt(edge);
      await wi256Settle(tester);

      expect(find.byKey(wi256SheetKey), findsOneWidget);
    }, variant: wi256Ios);

    testWidgets('two chip taps in one frame open one sheet', (tester) async {
      await pumpWi256App(tester);

      await tester.tap(wi256Chip());
      await tester.tap(wi256Chip());
      await wi256Settle(tester);

      expect(find.byKey(wi256SheetKey), findsOneWidget);
    }, variant: wi256Ios);

    testWidgets(
      'a long vault name with a 99+ badge fits the narrowest phone bar with the name cut at 160 and no overflow',
      (tester) async {
        const long = HostedVaultRef(wi256NasId, 'a-longer-vault-name');
        final rig = await pumpWi256App(
          tester,
          servers: [
            wi256Nas(vaults: [wi256Home, long.vaultName]),
            wi256Office(),
          ],
          recents: const [long],
          lastVault: long,
        );
        await rig.queueUnsent(tester, long, edits: 100);

        expect(tester.takeException(), isNull);
        expect(find.byKey(wi256BadgeKey), findsOneWidget);
        final name = find.descendant(
          of: wi256Chip(),
          matching: find.text(long.vaultName),
        );
        expect(name, findsOneWidget);
        expect(tester.getSize(name).width, lessThanOrEqualTo(160.5));
        final chip = tester.getRect(wi256Chip());
        expect(chip.height, closeTo(44, 0.5));
        expect(chip.left, greaterThanOrEqualTo(0));
        expect(
          chip.right,
          lessThanOrEqualTo(390),
          reason: 'the chip stays inside the 390 wide bar',
        );
      },
      variant: wi256Ios,
    );

    for (final (name, edits, hasBadge) in [
      (
        'a vault name longer than 160 on a 390 bar keeps the chip at half the window with the name cut below 160',
        0,
        false,
      ),
      (
        'a 99+ badge on a vault name longer than 160 on a 390 bar keeps the chip at half the window with the name cut further',
        100,
        true,
      ),
    ]) {
      testWidgets(name, (tester) async {
        const long = HostedVaultRef(
          wi256NasId,
          'a-vault-with-a-name-that-runs-well-past-the-cap',
        );
        final rig = await pumpWi256App(
          tester,
          servers: [
            wi256Nas(vaults: [wi256Home, long.vaultName]),
            wi256Office(),
          ],
          recents: const [long],
          lastVault: long,
        );
        if (edits > 0) await rig.queueUnsent(tester, long, edits: edits);

        expect(tester.takeException(), isNull);
        final chip = tester.getRect(wi256Chip());
        expect(
          chip.width,
          closeTo(195, 0.5),
          reason: 'half of the 390 wide window',
        );
        final nameWidth = tester
            .getSize(
              find.descendant(
                of: wi256Chip(),
                matching: find.text(long.vaultName),
              ),
            )
            .width;
        expect(nameWidth, lessThan(150), reason: 'the name gave way');
        expect(find.byKey(wi256BadgeKey).evaluate().isNotEmpty, hasBadge);
      }, variant: wi256Ios);
    }

    testWidgets(
      'at text scale 2 the nav bar shows no chip and lays out without overflow',
      (tester) async {
        await pumpWi256App(tester);
        expect(wi256Chip(), findsOneWidget);

        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pump();
        await settleMobile(tester);

        expect(tester.takeException(), isNull);
        expect(find.byKey(wi256ChipKey), findsNothing, reason: 'A7.1');
      },
      variant: wi256Ios,
    );

    testWidgets('the chip label never carries the access token', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final rig = await pumpWi256App(tester);
      await rig.queueUnsent(tester, wi256HomeRef, edits: 1);
      await wi256OpenSheet(tester);

      for (final l in wi256SemanticsLabels(tester)) {
        expect(l, isNot(contains(wi256Token)));
      }
      semantics.dispose();
    }, variant: wi256Ios);
  });
}
