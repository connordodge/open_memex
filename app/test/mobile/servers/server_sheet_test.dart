// WI #256 (A7, Spec #248 Req 23, 48, 53, rulings C4, Q13, Q14, boards
// A4.6, pack 256): the server sheet the vault chip opens. It lists every
// saved server (the open vault's first) with its vaults from
// `GET /api/v1/vaults`, the open vault checked first, a line of unsent
// items under each vault that has any, "Edit server URL" and "Remove
// server…" for every server, and "Connect another server". Tapping a vault
// flushes the open note's save, then switches to it on Today. A server
// whose vault list can't be fetched shows "Can't reach <server>" with Retry.
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_servers_rig.dart';
import '../../support/mobile_shell_rig.dart';

const _nasEyebrow = 'NAS · 100.101.102.103:7878';
const _officeEyebrow = 'OFFICE · 100.88.4.12:7878';

/// The first index in [server]'s requests at or after [from] that [test]
/// accepts, or -1.
int _indexWhere(
  FakeVaultServer server,
  int from,
  bool Function(String method, String path) test,
) {
  for (var i = from; i < server.requests.length; i++) {
    final r = server.requests[i];
    if (test(r.method, r.url.path)) return i;
  }
  return -1;
}

void main() {
  holdFontFetches();

  group('AC2 the sheet lists every server with its vaults', () {
    testWidgets(
      'tapping the chip opens Vaults with Done, the nas section, home checked, recipes, work, the server actions, the office section with team and Connect another server',
      (tester) async {
        final rig = await pumpWi256App(tester);
        await wi256OpenSheet(tester);

        final sheet = find.byKey(wi256SheetKey);
        Finder inSheet(Finder f) => find.descendant(of: sheet, matching: f);
        expect(inSheet(find.text('Vaults')), findsOneWidget);
        expect(inSheet(find.text('Done')), findsOneWidget);
        expect(inSheet(find.text(_nasEyebrow)), findsOneWidget);
        expect(inSheet(find.text(_officeEyebrow)), findsOneWidget);
        for (final (id, name) in [
          (wi256NasId, wi256Home),
          (wi256NasId, wi256Recipes),
          (wi256NasId, wi256Work),
          (wi256OfficeId, wi256Team),
        ]) {
          final row = find.byKey(wi256VaultRowKey(id, name));
          expect(row, findsOneWidget, reason: 'the $name row');
          expect(
            find.descendant(of: row, matching: find.text(name)),
            findsOneWidget,
          );
        }
        expect(
          find.descendant(
            of: find.byKey(wi256VaultRowKey(wi256NasId, wi256Home)),
            matching: find.byIcon(LucideIcons.check),
          ),
          findsOneWidget,
          reason: 'the open vault is checked',
        );
        for (final name in [wi256Recipes, wi256Work]) {
          expect(
            find.descendant(
              of: find.byKey(wi256VaultRowKey(wi256NasId, name)),
              matching: find.byIcon(LucideIcons.check),
            ),
            findsNothing,
            reason: '$name is not the open vault',
          );
        }
        expect(
          find.descendant(
            of: find.byKey(wi256VaultRowKey(wi256OfficeId, wi256Team)),
            matching: find.byIcon(LucideIcons.check),
          ),
          findsNothing,
        );
        for (final id in [wi256NasId, wi256OfficeId]) {
          expect(
            find.descendant(
              of: find.byKey(wi256EditUrlKey(id)),
              matching: find.text('Edit server URL'),
            ),
            findsOneWidget,
            reason: 'every server gets Edit server URL',
          );
          expect(
            find.descendant(
              of: find.byKey(wi256RemoveKey(id)),
              matching: find.text('Remove server…'),
            ),
            findsOneWidget,
            reason: 'every server gets Remove server',
          );
        }
        expect(
          find.descendant(
            of: find.byKey(wi256ConnectAnotherKey),
            matching: find.text('Connect another server'),
          ),
          findsOneWidget,
        );
        expect(
          rig.vaultLists(rig.nas),
          greaterThan(0),
          reason: 'nas vaults come from GET /api/v1/vaults',
        );
        expect(rig.vaultLists(rig.office), greaterThan(0));
      },
      variant: wi256Ios,
    );

    testWidgets(
      'the rows run top to bottom nas eyebrow home recipes work edit remove office eyebrow team then connect another',
      (tester) async {
        await pumpWi256App(tester);
        await wi256OpenSheet(tester);

        final order = [
          find.text(_nasEyebrow),
          find.byKey(wi256VaultRowKey(wi256NasId, wi256Home)),
          find.byKey(wi256VaultRowKey(wi256NasId, wi256Recipes)),
          find.byKey(wi256VaultRowKey(wi256NasId, wi256Work)),
          find.byKey(wi256EditUrlKey(wi256NasId)),
          find.byKey(wi256RemoveKey(wi256NasId)),
          find.text(_officeEyebrow),
          find.byKey(wi256VaultRowKey(wi256OfficeId, wi256Team)),
          find.byKey(wi256EditUrlKey(wi256OfficeId)),
          find.byKey(wi256RemoveKey(wi256OfficeId)),
          find.byKey(wi256ConnectAnotherKey),
        ];
        var last = double.negativeInfinity;
        for (final f in order) {
          final top = wi256Top(tester, f);
          expect(top, greaterThan(last), reason: '$f comes next');
          last = top;
        }
      },
      variant: wi256Ios,
    );

    testWidgets(
      'the open vault server comes first and its open vault leads its rows whatever order they are saved and listed in',
      (tester) async {
        final nas = wi256Nas(
          vaults: const [wi256Recipes, wi256Work, wi256Home],
        );
        await pumpWi256App(tester, servers: [wi256Office(), nas]);
        await wi256OpenSheet(tester);

        final nasTop = wi256Top(tester, find.text(_nasEyebrow));
        final officeTop = wi256Top(tester, find.text(_officeEyebrow));
        expect(nasTop, lessThan(officeTop));
        final home = wi256Top(
          tester,
          find.byKey(wi256VaultRowKey(wi256NasId, wi256Home)),
        );
        final recipes = wi256Top(
          tester,
          find.byKey(wi256VaultRowKey(wi256NasId, wi256Recipes)),
        );
        final work = wi256Top(
          tester,
          find.byKey(wi256VaultRowKey(wi256NasId, wi256Work)),
        );
        expect(home, lessThan(recipes));
        expect(recipes, lessThan(work), reason: 'the others keep list order');
      },
      variant: wi256Ios,
    );

    testWidgets('Done closes the sheet and changes nothing', (tester) async {
      final rig = await pumpWi256App(tester);
      await wi256OpenSheet(tester);

      await wi256Tap(tester, find.byKey(wi256DoneKey));

      expect(find.byKey(wi256SheetKey), findsNothing);
      expect(rig.read(currentVaultProvider), wi256HomeRef);
      expect(rig.mobile.settings.savedServers, hasLength(2));
    }, variant: wi256Ios);
  });

  group('AC3 the unsent line under a vault', () {
    for (final (name, edits, photos, line) in [
      (
        'two edits and one photo read 2 edits and 1 photo not saved to nas yet',
        2,
        1,
        '2 edits and 1 photo not saved to nas yet · retrying',
      ),
      (
        'one edit and one photo read 1 edit and 1 photo not saved to nas yet',
        1,
        1,
        '1 edit and 1 photo not saved to nas yet · retrying',
      ),
      (
        'one edit and no photo read 1 edit not saved to nas yet',
        1,
        0,
        '1 edit not saved to nas yet · retrying',
      ),
      (
        'no edit and two photos read 2 photos not saved to nas yet',
        0,
        2,
        '2 photos not saved to nas yet · retrying',
      ),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await pumpWi256App(tester);
        await rig.queueUnsent(
          tester,
          wi256HomeRef,
          edits: edits,
          photos: photos,
        );
        await wi256OpenSheet(tester);

        final text = find.descendant(
          of: find.byKey(wi256SheetKey),
          matching: find.text(line),
        );
        expect(text, findsOneWidget);
        final homeTop = wi256Top(
          tester,
          find.byKey(wi256VaultRowKey(wi256NasId, wi256Home)),
        );
        final recipesTop = wi256Top(
          tester,
          find.byKey(wi256VaultRowKey(wi256NasId, wi256Recipes)),
        );
        final lineTop = wi256Top(tester, text);
        expect(lineTop, greaterThan(homeTop), reason: 'under home');
        expect(lineTop, lessThan(recipesTop), reason: 'before recipes');
        expect(
          find.textContaining('not saved to'),
          findsOneWidget,
          reason: 'no other vault has a line',
        );
      }, variant: wi256Ios);
    }

    testWidgets(
      'each vault line counts only its own vault and sits under that vault',
      (tester) async {
        final rig = await pumpWi256App(tester);
        await rig.queueUnsent(tester, wi256HomeRef, edits: 1);
        await rig.queueUnsent(tester, wi256WorkRef, photos: 2);
        await rig.queueUnsent(tester, wi256TeamRef, edits: 3);
        await wi256OpenSheet(tester);

        final home = find.text('1 edit not saved to nas yet · retrying');
        final work = find.text('2 photos not saved to nas yet · retrying');
        final team = find.text('3 edits not saved to office yet · retrying');
        expect(home, findsOneWidget);
        expect(work, findsOneWidget);
        expect(team, findsOneWidget);
        final workRow = wi256Top(
          tester,
          find.byKey(wi256VaultRowKey(wi256NasId, wi256Work)),
        );
        expect(wi256Top(tester, work), greaterThan(workRow));
        expect(
          wi256Top(tester, work),
          lessThan(wi256Top(tester, find.byKey(wi256EditUrlKey(wi256NasId)))),
        );
        final recipesRow = wi256Top(
          tester,
          find.byKey(wi256VaultRowKey(wi256NasId, wi256Recipes)),
        );
        expect(wi256Top(tester, home), lessThan(recipesRow));
        expect(find.textContaining('not saved to'), findsNWidgets(3));
      },
      variant: wi256Ios,
    );

    testWidgets('a vault with nothing unsent has no line', (tester) async {
      await pumpWi256App(tester);
      await wi256OpenSheet(tester);

      expect(find.textContaining('not saved to'), findsNothing);
      expect(find.textContaining('retrying'), findsNothing);
    }, variant: wi256Ios);
  });

  group('AC4 tapping recipes flushes then switches to it on Today', () {
    testWidgets(
      'tapping recipes sends the open note save before the switch then opens recipes on Today keeping the queue and the chip count',
      (tester) async {
        // On an iPhone the pushed note screen has no vault chip, so the
        // iPad top bar (which always shows it) hosts the chip here.
        final rig = await pumpWi256App(tester, size: MobileSize.iPad);
        await rig.queueUnsent(tester, wi256HomeRef, edits: 1);
        rig.selection.selectTab(MobileTab.notes);
        await settleMobile(tester);
        rig.selection.open(shellNoteA);
        await settleMobile(tester);
        rig.fixture(wi256NasId).serveSave(wi256Home, shellNoteA);
        rig
            .read(editorControllerProvider.notifier)
            .onContentChanged('typed in home, not saved yet');
        await wi256OpenSheet(tester);
        final mark = rig.nas.requests.length;

        await wi256Tap(
          tester,
          find.byKey(wi256VaultRowKey(wi256NasId, wi256Recipes)),
        );

        final save = _indexWhere(
          rig.nas,
          mark,
          (m, p) =>
              m == 'PATCH' &&
              p == '/vaults/$wi256Home/api/v1/notes/$shellNoteA',
        );
        final switched = _indexWhere(
          rig.nas,
          mark,
          (_, p) => p.startsWith('/vaults/$wi256Recipes/'),
        );
        expect(save, isNot(-1), reason: 'the open note save was sent');
        expect(switched, isNot(-1), reason: 'recipes was opened');
        expect(save, lessThan(switched), reason: 'the save went first');
        expect(rig.read(currentVaultProvider), wi256RecipesRef);
        expect(rig.read(mobileSelectionProvider).tab, MobileTab.today);
        expect(find.byKey(wi256SheetKey), findsNothing);
        expect(
          [
            for (final q in rig.read(pendingSaveQueueProvider))
              if (q.vault == wi256HomeRef) q.save.noteId,
          ],
          ['wi256-home-edit-0'],
          reason: 'home queued entry stays queued',
        );
        expect(
          find.descendant(of: wi256Chip(), matching: find.text(wi256Recipes)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(wi256BadgeKey),
            matching: find.text('1'),
          ),
          findsOneWidget,
          reason: 'the chip keeps the server count',
        );
      },
      variant: wi256Ios,
    );
  });

  group('AC5 a vault on another server', () {
    testWidgets('tapping team opens that vault on the office server', (
      tester,
    ) async {
      final rig = await pumpWi256App(tester);
      await wi256OpenSheet(tester);

      await wi256Tap(
        tester,
        find.byKey(wi256VaultRowKey(wi256OfficeId, wi256Team)),
      );

      expect(rig.read(currentVaultProvider), wi256TeamRef);
      expect(rig.read(mobileSelectionProvider).tab, MobileTab.today);
      expect(find.byKey(wi256SheetKey), findsNothing);
      expect(
        find.descendant(of: wi256Chip(), matching: find.text(wi256Team)),
        findsOneWidget,
      );
    }, variant: wi256Ios);
  });

  group('AC6 Connect another server', () {
    testWidgets(
      'Connect another server opens the first launch choices Scan connect code and Enter manually',
      (tester) async {
        final rig = await pumpWi256App(tester);
        await wi256OpenSheet(tester);

        await wi256Tap(tester, find.byKey(wi256ConnectAnotherKey));

        expect(
          find.byKey(const Key('mobile-first-scan')).hitTestable(),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('mobile-first-manual')).hitTestable(),
          findsOneWidget,
        );
        expect(find.text('Scan connect code'), findsOneWidget);
        expect(find.text('Enter manually'), findsOneWidget);
        expect(rig.read(currentVaultProvider), wi256HomeRef);
      },
      variant: wi256Ios,
    );
  });

  group('AC16 a server the sheet cannot reach', () {
    testWidgets(
      'an unreachable office shows Can t reach office with Retry in place of team and keeps its server actions enabled',
      (tester) async {
        final rig = await pumpWi256App(tester);
        rig.office.failure = FakeServerFailure.refused;
        await wi256OpenSheet(tester);

        expect(find.text("Can't reach office"), findsOneWidget);
        final retry = find.byKey(wi256RetryKey(wi256OfficeId));
        expect(
          find.descendant(of: retry, matching: find.text('Retry')),
          findsOneWidget,
        );
        expect(
          find.byKey(wi256VaultRowKey(wi256OfficeId, wi256Team)),
          findsNothing,
        );
        expect(
          find.byKey(wi256VaultRowKey(wi256NasId, wi256Home)),
          findsOneWidget,
        );
        expect(find.byKey(wi256EditUrlKey(wi256OfficeId)), findsOneWidget);

        await wi256Tap(tester, find.byKey(wi256RemoveKey(wi256OfficeId)));
        expect(find.text('Remove office?'), findsOneWidget);
        await wi256Tap(tester, find.byKey(wi256ConfirmCancelKey));

        await wi256Tap(tester, find.byKey(wi256EditUrlKey(wi256OfficeId)));
        expect(find.byKey(wi256UrlFieldKey), findsOneWidget);
        expect(find.text('Was $wi256OfficeUrl'), findsOneWidget);
      },
      variant: wi256Ios,
    );

    testWidgets(
      'Retry fetches the office list again once and an answer shows team',
      (tester) async {
        final rig = await pumpWi256App(tester);
        rig.office.failure = FakeServerFailure.refused;
        await wi256OpenSheet(tester);
        expect(find.text("Can't reach office"), findsOneWidget);
        rig.office.failure = null;
        final before = rig.vaultLists(rig.office);

        await wi256Tap(tester, find.byKey(wi256RetryKey(wi256OfficeId)));

        expect(rig.vaultLists(rig.office), before + 1);
        expect(
          find.byKey(wi256VaultRowKey(wi256OfficeId, wi256Team)),
          findsOneWidget,
        );
        expect(find.text("Can't reach office"), findsNothing);
        expect(find.byKey(wi256RetryKey(wi256OfficeId)), findsNothing);
      },
      variant: wi256Ios,
    );

    testWidgets('two Retry taps in one frame fetch the list once', (
      tester,
    ) async {
      final rig = await pumpWi256App(tester);
      rig.office.failure = FakeServerFailure.refused;
      await wi256OpenSheet(tester);
      rig.office.failure = null;
      final before = rig.vaultLists(rig.office);
      final retry = find.byKey(wi256RetryKey(wi256OfficeId));
      await tester.ensureVisible(retry);
      await tester.pump();

      await tester.tap(retry);
      await tester.tap(retry);
      await wi256Settle(tester);

      expect(rig.vaultLists(rig.office), before + 1);
    }, variant: wi256Ios);

    testWidgets('a Retry that fails again keeps Can t reach office', (
      tester,
    ) async {
      final rig = await pumpWi256App(tester);
      rig.office.failure = FakeServerFailure.refused;
      await wi256OpenSheet(tester);

      await wi256Tap(tester, find.byKey(wi256RetryKey(wi256OfficeId)));

      expect(find.text("Can't reach office"), findsOneWidget);
      expect(find.byKey(wi256RetryKey(wi256OfficeId)), findsOneWidget);
      expect(
        find.byKey(wi256VaultRowKey(wi256OfficeId, wi256Team)),
        findsNothing,
      );
    }, variant: wi256Ios);
  });

  group('AC17 sheet targets labels and large text', () {
    testWidgets(
      'every sheet control is at least 44 by 44 and reads as a labelled button',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpWi256App(tester);
        rig.office.failure = FakeServerFailure.refused;
        await wi256OpenSheet(tester);

        for (final (key, label) in [
          (wi256DoneKey, 'Done'),
          (wi256VaultRowKey(wi256NasId, wi256Home), wi256Home),
          (wi256VaultRowKey(wi256NasId, wi256Recipes), wi256Recipes),
          (wi256VaultRowKey(wi256NasId, wi256Work), wi256Work),
          (wi256EditUrlKey(wi256NasId), 'Edit server URL'),
          (wi256RemoveKey(wi256NasId), 'Remove server…'),
          (wi256RetryKey(wi256OfficeId), 'Retry'),
          (wi256ConnectAnotherKey, 'Connect another server'),
        ]) {
          final f = find.byKey(key);
          await tester.ensureVisible(f);
          await tester.pump();
          final size = tester.getSize(f);
          expect(size.width, greaterThanOrEqualTo(44), reason: '$key width');
          expect(size.height, greaterThanOrEqualTo(44), reason: '$key height');
          final node = tester.getSemantics(f);
          expect(
            node,
            isSemantics(isButton: true, hasTapAction: true),
            reason: '$key is a button',
          );
          expect(node.label, contains(label), reason: '$key label');
        }
        semantics.dispose();
      },
      variant: wi256Ios,
    );

    testWidgets(
      'at text scale 2 the sheet with an unsent line and an unreachable server lays out without overflow',
      (tester) async {
        final rig = await pumpWi256App(tester);
        await rig.queueUnsent(tester, wi256HomeRef, edits: 2, photos: 1);
        rig.office.failure = FakeServerFailure.refused;
        await wi256OpenSheet(tester);

        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pump();
        await settleMobile(tester);

        expect(tester.takeException(), isNull);
        expect(find.byKey(wi256SheetKey), findsOneWidget);
        final connect = find.byKey(wi256ConnectAnotherKey);
        await tester.ensureVisible(connect);
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(connect.hitTestable(), findsOneWidget, reason: 'it scrolls');
      },
      variant: wi256Ios,
    );
  });
}
