// WI #256 (A7, Spec #248 Req 48, 53, rulings C2, C3, Q13, D10, board A4.8,
// the states index board, pack 256): "Remove server…". The confirm names
// what is lost (zero parts omitted, one in the singular), or only "Remove
// <server>?" with nothing unsent, over "This iPhone (iPad) also forgets its
// URL and access token." Remove deletes the server's queued items through
// A5's `PendingSaveQueue.removeServer` first, then the server and its
// tokens through `settings.removeServer`; two presses remove once. Removing
// the open vault's server opens the most recent vault on another saved
// server on Today, first launch with none left, or the first remaining
// server's vault list when none of its vaults is recent.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mobile/connect/connect_flow.dart'
    show mobileNavigatorKeyProvider;
import 'package:open_memex_app/src/state/device_word.dart';
import 'package:open_memex_app/src/state/mobile/mobile_selection.dart';
import 'package:open_memex_app/src/state/mobile/unsent_store.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/state/token_store.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_servers_rig.dart';
import '../../support/mobile_unsent_rig.dart';

const _iPhoneDetail = 'This iPhone also forgets its URL and access token.';
const _iPadDetail = 'This iPad also forgets its URL and access token.';

/// The confirm's text widgets.
Finder _inConfirm(Finder f) =>
    find.descendant(of: find.byKey(wi256ConfirmKey), matching: f);

List<String> _serverIds(Wi256Rig rig) => [
  for (final s in rig.mobile.settings.savedServers) s.id,
];

/// The press handler of the confirm button keyed [key].
VoidCallback _pressHandler(WidgetTester tester, Key key) {
  final detector = find.descendant(
    of: find.byKey(key),
    matching: find.byType(GestureDetector),
  );
  expect(detector, findsOneWidget, reason: 'the button is built');
  return tester.widget<GestureDetector>(detector).onTap!;
}

void main() {
  holdFontFetches();

  group('AC11 the confirm names what is lost', () {
    for (final (name, edits, photos, question) in [
      (
        'two edits and one photo ask 2 edits and 1 photo not saved to nas yet will be lost',
        2,
        1,
        '2 edits and 1 photo not saved to nas yet will be lost. Remove nas?',
      ),
      (
        'one edit asks 1 edit not saved to nas yet will be lost',
        1,
        0,
        '1 edit not saved to nas yet will be lost. Remove nas?',
      ),
      (
        'two photos ask 2 photos not saved to nas yet will be lost',
        0,
        2,
        '2 photos not saved to nas yet will be lost. Remove nas?',
      ),
    ]) {
      testWidgets(name, (tester) async {
        final rig = await pumpWi256App(tester);
        // Spread over two of nas's vaults: the confirm counts the server.
        await rig.queueUnsent(tester, wi256HomeRef, edits: edits);
        await rig.queueUnsent(tester, wi256RecipesRef, photos: photos);

        await wi256OpenRemove(tester, wi256NasId);

        expect(_inConfirm(find.text(question)), findsOneWidget);
        expect(_inConfirm(find.text(_iPhoneDetail)), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(wi256ConfirmCancelKey),
            matching: find.text('Cancel'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(wi256ConfirmRemoveKey),
            matching: find.text('Remove'),
          ),
          findsOneWidget,
        );
      }, variant: wi256Ios);
    }

    testWidgets('on an iPad the detail reads This iPad also forgets', (
      tester,
    ) async {
      final rig = await pumpWi256App(
        tester,
        overrides: [deviceWordProvider.overrideWithValue('iPad')],
      );
      await rig.queueUnsent(tester, wi256HomeRef, edits: 1);

      await wi256OpenRemove(tester, wi256NasId);

      expect(_inConfirm(find.text(_iPadDetail)), findsOneWidget);
      expect(_inConfirm(find.text(_iPhoneDetail)), findsNothing);
    }, variant: wi256Ios);

    testWidgets('the office confirm counts only office items', (tester) async {
      final rig = await pumpWi256App(tester);
      await rig.queueUnsent(tester, wi256HomeRef, edits: 3, photos: 1);
      await rig.queueUnsent(tester, wi256TeamRef, edits: 1, photos: 1);

      await wi256OpenRemove(tester, wi256OfficeId);

      expect(
        _inConfirm(
          find.text(
            '1 edit and 1 photo not saved to office yet will be lost. '
            'Remove office?',
          ),
        ),
        findsOneWidget,
      );
    }, variant: wi256Ios);
  });

  group('AC12 the empty-queue confirm', () {
    testWidgets(
      'with nothing unsent the confirm reads Remove nas with Cancel and Remove',
      (tester) async {
        final rig = await pumpWi256App(tester);
        await rig.queueUnsent(tester, wi256TeamRef, edits: 1);

        await wi256OpenRemove(tester, wi256NasId);

        expect(_inConfirm(find.text('Remove nas?')), findsOneWidget);
        expect(_inConfirm(find.textContaining('will be lost')), findsNothing);
        expect(_inConfirm(find.text(_iPhoneDetail)), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(wi256ConfirmCancelKey),
            matching: find.text('Cancel'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(wi256ConfirmRemoveKey),
            matching: find.text('Remove'),
          ),
          findsOneWidget,
        );
      },
      variant: wi256Ios,
    );
  });

  group(
    'AC13 Cancel keeps everything and Remove deletes the queue then the server',
    () {
      testWidgets('Cancel removes nothing', (tester) async {
        final rig = await pumpWi256App(tester);
        await rig.queueUnsent(tester, wi256TeamRef, edits: 1, photos: 1);
        rig.mobile.tokens.tokens[agentTokenStoreId(wi256OfficeId)] =
            'agent-token-office-256';
        await wi256OpenRemove(tester, wi256OfficeId);

        await wi256Tap(tester, find.byKey(wi256ConfirmCancelKey));

        expect(find.byKey(wi256ConfirmKey), findsNothing);
        expect(_serverIds(rig), [wi256NasId, wi256OfficeId]);
        expect(rig.mobile.tokens.tokens, contains(wi256OfficeId));
        expect(
          rig.mobile.tokens.tokens,
          contains(agentTokenStoreId(wi256OfficeId)),
        );
        expect(rig.read(unsentCountsProvider(wi256OfficeId)).total, 2);
        expect(rig.store.callsOf('removeServer'), isEmpty);
        expect(
          rig.mobile.tokens.calls.where((c) => c.startsWith('delete')),
          isEmpty,
        );
      }, variant: wi256Ios);

      testWidgets(
        'Remove calls PendingSaveQueue removeServer and waits for it before settings removeServer',
        (tester) async {
          final rig = await pumpWi256App(tester);
          await rig.queueUnsent(tester, wi256TeamRef, edits: 1, photos: 1);
          await wi256OpenRemove(tester, wi256OfficeId);
          final gate = Completer<void>();
          rig.store.gate = gate;

          await wi256Tap(tester, find.byKey(wi256ConfirmRemoveKey));

          expect(
            [for (final c in rig.store.callsOf('removeServer')) c.detail],
            [wi256OfficeId],
            reason: 'the queue removal started first',
          );
          expect(
            rig.read(unsentCountsProvider(wi256OfficeId)).total,
            0,
            reason: 'the queue dropped office items',
          );
          expect(
            _serverIds(rig),
            contains(wi256OfficeId),
            reason: 'settings wait until the queue removal lands',
          );
          expect(rig.mobile.tokens.tokens, contains(wi256OfficeId));

          gate.complete();
          rig.store.gate = null;
          await wi256Settle(tester);

          expect(_serverIds(rig), [wi256NasId]);
          expect(rig.mobile.tokens.tokens, isNot(contains(wi256OfficeId)));
        },
        variant: wi256Ios,
      );

      testWidgets(
        'Remove deletes the entries photo records and bytes files then the server and both its tokens',
        (tester) async {
          final dir = Directory.systemTemp.createTempSync('om256_q_');
          addTearDown(() => wi254DeleteQuietly(dir));
          final file = FileUnsentStore(dir.path);
          final rig = await pumpWi256App(tester, inner: file);
          await rig.queueUnsent(tester, wi256TeamRef, edits: 2);
          final photo = await rig.queuePhoto(
            tester,
            wi256TeamRef,
            'IMG_2561.jpg',
          );
          await rig.queueUnsent(tester, wi256WorkRef, edits: 1);
          await wi256Await(tester, rig.queue.flush());
          expect(File(photo.bytesPath).existsSync(), isTrue);
          rig.mobile.tokens.tokens[agentTokenStoreId(wi256OfficeId)] =
              'agent-token-office-256';
          await wi256OpenRemove(tester, wi256OfficeId);

          await wi256Tap(tester, find.byKey(wi256ConfirmRemoveKey));
          await wi256Await(tester, rig.queue.flush());

          expect(File(photo.bytesPath).existsSync(), isFalse);
          final stored = await wi256Await(tester, file.load());
          expect(
            stored.entries.where((e) => e.vault.serverId == wi256OfficeId),
            isEmpty,
          );
          expect(
            stored.photos.where((p) => p.vault.serverId == wi256OfficeId),
            isEmpty,
          );
          expect(
            [for (final e in stored.entries) e.save.noteId],
            ['wi256-work-edit-0'],
            reason: 'nas items stay',
          );
          expect(
            [for (final q in rig.read(pendingSaveQueueProvider)) q.vault],
            [wi256WorkRef],
          );
          expect(_serverIds(rig), [wi256NasId]);
          expect(rig.mobile.tokens.tokens, isNot(contains(wi256OfficeId)));
          expect(
            rig.mobile.tokens.tokens,
            isNot(contains(agentTokenStoreId(wi256OfficeId))),
          );
          expect(rig.mobile.tokens.tokens[wi256NasId], wi256Token);
          expect(find.byKey(wi256ConfirmKey), findsNothing);
          expect(rig.read(currentVaultProvider), wi256HomeRef);
          expect(
            find.byKey(wi256VaultRowKey(wi256OfficeId, wi256Team)),
            findsNothing,
            reason: 'office is gone from the sheet',
          );
          await wi256Await(tester, file.flush());
        },
        variant: wi256Ios,
      );

      testWidgets(
        'the token never reaches debugPrint or semantics during a removal',
        (tester) async {
          final semantics = tester.ensureSemantics();
          final rig = await pumpWi256App(tester);
          await rig.queueUnsent(tester, wi256TeamRef, edits: 1);
          late List<String> labels;
          final lines = await wi256CapturingDebugPrint(() async {
            await wi256OpenRemove(tester, wi256OfficeId);
            labels = wi256SemanticsLabels(tester);
            await wi256Tap(tester, find.byKey(wi256ConfirmRemoveKey));
          });

          for (final l in [...lines, ...labels]) {
            expect(l, isNot(contains(wi256Token)));
          }
          expect(_serverIds(rig), [wi256NasId]);
          semantics.dispose();
        },
        variant: wi256Ios,
      );
    },
  );

  group('AC14 one removal for two presses', () {
    testWidgets('two Remove presses in the same frame remove once', (
      tester,
    ) async {
      final rig = await pumpWi256App(tester);
      await rig.queueUnsent(tester, wi256TeamRef, edits: 1);
      await wi256OpenRemove(tester, wi256OfficeId);

      await tester.tap(find.byKey(wi256ConfirmRemoveKey));
      await tester.tap(find.byKey(wi256ConfirmRemoveKey));
      await wi256Settle(tester);

      expect(rig.store.callsOf('removeServer'), hasLength(1));
      expect(
        rig.mobile.tokens.calls.where((c) => c == 'delete $wi256OfficeId'),
        hasLength(1),
      );
      expect(_serverIds(rig), [wi256NasId]);
    }, variant: wi256Ios);

    // A pointer tap on the second press misses once the route is closing, so
    // the two presses are delivered straight to the button's handler, as two
    // semantic taps in one frame would be.
    testWidgets(
      'two Remove handler calls before a rebuild remove once and leave no route over the app',
      (tester) async {
        final rig = await pumpWi256App(tester);
        await rig.queueUnsent(tester, wi256TeamRef, edits: 1);
        await wi256OpenRemove(tester, wi256OfficeId);

        final press = _pressHandler(tester, wi256ConfirmRemoveKey);
        press();
        press();
        await wi256Settle(tester);

        expect(rig.store.callsOf('removeServer'), hasLength(1));
        expect(_serverIds(rig), [wi256NasId]);
        expect(find.byKey(wi256ConfirmKey), findsNothing);
        expect(find.byKey(wi256SheetKey), findsNothing);
        expect(
          rig.read(currentVaultProvider),
          wi256HomeRef,
          reason: 'the second press popped no route beyond the confirm',
        );
        expect(
          rig.read(mobileNavigatorKeyProvider).currentState!.canPop(),
          isFalse,
        );
      },
      variant: wi256Ios,
    );

    testWidgets(
      'two Cancel handler calls before a rebuild close only the confirm and leave the sheet open',
      (tester) async {
        final rig = await pumpWi256App(tester);
        await wi256OpenRemove(tester, wi256OfficeId);

        final press = _pressHandler(tester, wi256ConfirmCancelKey);
        press();
        press();
        await wi256Settle(tester);

        expect(find.byKey(wi256ConfirmKey), findsNothing);
        expect(
          find.byKey(wi256SheetKey),
          findsOneWidget,
          reason: 'a second pop would have closed the sheet under the confirm',
        );
        expect(_serverIds(rig), [wi256NasId, wi256OfficeId]);
        expect(rig.store.callsOf('removeServer'), isEmpty);
      },
      variant: wi256Ios,
    );
  });

  group('AC15 after removing the open vault server', () {
    testWidgets(
      'removing nas with office saved and team in recents opens team on Today',
      (tester) async {
        final rig = await pumpWi256App(tester);
        rig.selection.selectTab(MobileTab.notes);
        await settleMobile(tester);
        await wi256OpenRemove(tester, wi256NasId);

        await wi256Tap(tester, find.byKey(wi256ConfirmRemoveKey));
        await wi256Settle(tester);

        expect(_serverIds(rig), [wi256OfficeId]);
        expect(rig.read(currentVaultProvider), wi256TeamRef);
        expect(rig.read(mobileSelectionProvider).tab, MobileTab.today);
        expect(find.byKey(wi256SheetKey), findsNothing);
        expect(find.byKey(wi256ConfirmKey), findsNothing);
        expect(
          find.byKey(const Key('mobile-shell')).hitTestable(),
          findsOneWidget,
        );
        expect(
          find.descendant(of: wi256Chip(), matching: find.text(wi256Team)),
          findsOneWidget,
        );
      },
      variant: wi256Ios,
    );

    testWidgets(
      'the most recent vault on a remaining server wins over older ones',
      (tester) async {
        const officeWork = HostedVaultRef(wi256OfficeId, wi256Work);
        final rig = await pumpWi256App(
          tester,
          servers: [
            wi256Nas(),
            wi256Office(vaults: const [wi256Team, wi256Work]),
          ],
          recents: const [
            wi256HomeRef,
            wi256RecipesRef,
            officeWork,
            wi256TeamRef,
          ],
        );
        await wi256OpenRemove(tester, wi256NasId);

        await wi256Tap(tester, find.byKey(wi256ConfirmRemoveKey));
        await wi256Settle(tester);

        expect(rig.read(currentVaultProvider), officeWork);
      },
      variant: wi256Ios,
    );

    testWidgets('removing the last saved server shows first launch', (
      tester,
    ) async {
      final rig = await pumpWi256App(
        tester,
        servers: [wi256Nas()],
        recents: const [wi256HomeRef],
      );
      await wi256OpenRemove(tester, wi256NasId);

      await wi256Tap(tester, find.byKey(wi256ConfirmRemoveKey));
      await wi256Settle(tester);

      expect(rig.mobile.settings.savedServers, isEmpty);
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
      expect(find.byKey(wi256SheetKey), findsNothing);
      expect(rig.read(currentVaultProvider), isNull);
    }, variant: wi256Ios);

    testWidgets(
      'removing nas with office saved but none of its vaults recent shows the office vault list with team',
      (tester) async {
        final rig = await pumpWi256App(
          tester,
          recents: const [wi256HomeRef, wi256RecipesRef],
        );
        await wi256OpenRemove(tester, wi256NasId);

        await wi256Tap(tester, find.byKey(wi256ConfirmRemoveKey));
        await wi256Settle(tester);

        expect(_serverIds(rig), [wi256OfficeId]);
        expect(
          find.byKey(const Key('mobile-vault-list')).hitTestable(),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('mobile-vault-row-team')).hitTestable(),
          findsOneWidget,
        );
        expect(find.byKey(wi256SheetKey), findsNothing);
        expect(rig.read(currentVaultProvider), isNull);

        await wi256Tap(
          tester,
          find.byKey(const Key('mobile-vault-row-team')).hitTestable(),
        );

        expect(rig.read(currentVaultProvider), wi256TeamRef);
      },
      variant: wi256Ios,
    );

    testWidgets(
      'removing a server whose vault is not open keeps the open vault',
      (tester) async {
        final rig = await pumpWi256App(tester);
        await wi256OpenRemove(tester, wi256OfficeId);

        await wi256Tap(tester, find.byKey(wi256ConfirmRemoveKey));

        expect(rig.read(currentVaultProvider), wi256HomeRef);
        expect(
          find.descendant(of: wi256Chip(), matching: find.text(wi256Home)),
          findsWidgets,
        );
      },
      variant: wi256Ios,
    );
  });

  group('AC17 the confirm targets and large text', () {
    testWidgets('the confirm buttons are 44 high labelled buttons', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final rig = await pumpWi256App(tester);
      await rig.queueUnsent(tester, wi256HomeRef, edits: 2, photos: 1);
      await wi256OpenRemove(tester, wi256NasId);

      for (final (key, label) in [
        (wi256ConfirmCancelKey, 'Cancel'),
        (wi256ConfirmRemoveKey, 'Remove'),
      ]) {
        final size = tester.getSize(find.byKey(key));
        expect(size.width, greaterThanOrEqualTo(44));
        expect(size.height, greaterThanOrEqualTo(44));
        expect(
          tester.getSemantics(find.byKey(key)),
          isSemantics(label: label, isButton: true, hasTapAction: true),
        );
      }
      semantics.dispose();
    }, variant: wi256Ios);

    testWidgets(
      'each confirm button is a Semantics container button that names only its label',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final rig = await pumpWi256App(tester);
        await rig.queueUnsent(tester, wi256HomeRef, edits: 2, photos: 1);
        await wi256OpenRemove(tester, wi256NasId);

        for (final (key, label) in [
          (wi256ConfirmCancelKey, 'Cancel'),
          (wi256ConfirmRemoveKey, 'Remove'),
        ]) {
          // The button's own Semantics is a container, so it is a node of
          // its own whatever sits around it.
          final button = tester.widget<Semantics>(
            find.descendant(
              of: find.byKey(key),
              matching: find.byWidgetPredicate(
                (w) => w is Semantics && w.properties.label == label,
              ),
            ),
          );
          expect(button.container, isTrue, reason: label);
          expect(button.excludeSemantics, isTrue, reason: label);
          expect(button.properties.button, isTrue, reason: label);
          expect(tester.getSemantics(find.byKey(key)).childrenCount, 0);
        }
        semantics.dispose();
      },
      variant: wi256Ios,
    );

    testWidgets('at text scale 2 the confirm lays out without overflow', (
      tester,
    ) async {
      final rig = await pumpWi256App(tester);
      await rig.queueUnsent(tester, wi256HomeRef, edits: 2, photos: 1);
      await wi256OpenRemove(tester, wi256NasId);

      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pump();
      await settleMobile(tester);

      expect(tester.takeException(), isNull);
      expect(find.byKey(wi256ConfirmRemoveKey).hitTestable(), findsOneWidget);
    }, variant: wi256Ios);
  });
}
