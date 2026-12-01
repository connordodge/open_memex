// WI #254 (A5, D10, Spec #248 Req 46a, TD "Offline open"): a cold launch
// while the last vault's server is unreachable opens that vault offline
// through the additive `openHostedVaultOffline`. "home" becomes current,
// `hostedConnectionStatusProvider` reads unreachable (the A4.1 banner),
// reads fail, and Today's text goes into the durable queue after the
// debounce. A later probe that connects completes the open with the same
// HostedVaultAccess. The desktop open path (`openHostedVault`,
// `_probeAndOpen`) is unchanged; vault_open_hosted_test.dart pins it.
// FakeVaultServers behind mobile_pump's router; no network.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/mobile/unsent_journal.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/state/today_state.dart';
import 'package:open_memex_app/src/state/vault_access_state.dart';
import 'package:open_memex_app/src/state/vault_open_controller.dart';
import 'package:open_memex_app/src/state/vault_open_hosted.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/vault_access/errors.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_client.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_vault_access.dart';

import '../support/fake_vault_server.dart';
import '../support/font_fetch_hold.dart';
import '../support/hosted_harness.dart';
import '../support/mobile_pump.dart';
import '../support/mobile_unsent_rig.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

/// The mobile clock's date (mobile_pump starts at 2026-10-19 09:00).
const _clockDate = '2026-10-19';

/// A saved server "nas" serving "home" that refuses every connection.
HostedServerFixture _unreachableNas() {
  final s = mobileServer();
  s.server.failure = FakeServerFailure.refused;
  return s;
}

/// A mobile container with [server] saved and "home" as the last vault,
/// after launch's normal open failed unreachable and the offline open ran.
Future<(MobileRig, VaultOpenOutcome)> _offlineHome(
  HostedServerFixture server,
) async {
  final rig = await mobileContainer(
    servers: [server],
    lastVault: mobileHomeRef,
  );
  final first = await rig
      .read(vaultOpenControllerProvider)
      .openVault(mobileHomeRef);
  expect(first, isA<HostedServerUnreachable>());
  final outcome = await openHostedVaultOffline(
    wi254RefOf(rig.container),
    mobileHomeRef,
  );
  return (rig, outcome);
}

void main() {
  holdFontFetches();

  group('AC15 offline open', () {
    test('an unreachable last vault opens offline with home current and its server unreachable', () async {
      final (rig, outcome) = await _offlineHome(_unreachableNas());

      expect(
        outcome,
        isA<VaultOpened>().having((o) => o.vault, 'vault', mobileHomeRef),
      );
      expect(rig.read(currentVaultProvider), mobileHomeRef);
      expect(
        rig.read(hostedConnectionStatusProvider(fakeServerId)),
        HostedConnectionStatus.unreachable,
      );
      final access = rig.read(vaultAccessProvider);
      expect(access, isA<HostedVaultAccess>());
      await expectLater(
        access!.notes.getNote('01KP0000000000000000000254'),
        throwsA(isA<VaultUnreachableException>()),
      );
      expect(rig.settings.lastVaultRef, mobileHomeRef);
    });

    test('typing in Today after an offline open queues the text durably after the debounce', () async {
      final (rig, _) = await _offlineHome(_unreachableNas());
      rig.container.listen(editorControllerProvider, (_, _) {});
      rig.container.listen(unsentJournalProvider, (_, _) {});
      final editor = rig.read(editorControllerProvider.notifier);
      editor.loadNote(virtualTodayNote(_clockDate));

      editor.onContentChanged('Offline pages');
      expect(rig.read(unsentCountsProvider(fakeServerId)).edits, 0);
      rig.clock.advance(saveDebounce);
      await pumpEventQueue();

      final queued = rig.read(pendingSaveQueueProvider);
      expect(
        [for (final q in queued) q.save.noteId],
        ['virtual-today:$_clockDate'],
      );
      expect(queued.single.vault, mobileHomeRef);
      expect(queued.single.save.text, 'Offline pages');
      final counts = rig.read(unsentCountsProvider(fakeServerId));
      expect(counts.edits, 1);
      expect(counts.total, 1);
      expect(
        rig.read(pendingSaveLabelProvider('virtual-today:$_clockDate')),
        pendingSaveLabel(fakeServerName),
      );
      await rig.read(pendingSaveQueueProvider.notifier).flush();
      expect(
        wi254FilesContaining(rig.appSupport, 'Offline pages'),
        isNotEmpty,
        reason: 'the mobile queue writes through to its file store',
      );
    });

    testWidgets(
      'a cold launch with the last vault unreachable opens it offline',
      (tester) async {
        final rig = await pumpMobileApp(
          tester,
          servers: [_unreachableNas()],
          lastVault: mobileHomeRef,
        );

        expect(rig.read(currentVaultProvider), mobileHomeRef);
        expect(
          rig.read(hostedConnectionStatusProvider(fakeServerId)),
          HostedConnectionStatus.unreachable,
        );
        expect(rig.read(vaultAccessProvider), isA<HostedVaultAccess>());
        expect(find.byKey(const Key('mobile-shell')), findsOneWidget);
      },
      variant: _ios,
    );
  });

  group('AC16 a later probe completes the open', () {
    test('a later probe that connects completes the offline open with the same HostedVaultAccess', () async {
      final server = _unreachableNas();
      final (rig, _) = await _offlineHome(server);
      final offline = rig.read(vaultAccessProvider);
      expect(offline, isA<HostedVaultAccess>());
      final session = rig.read(hostedSessionProvider);
      expect(session?.vault, mobileHomeRef);

      server.server.failure = null;
      final probe = await session!.client.probeServer();
      await pumpEventQueue();

      expect(probe.kind, ServerProbeKind.connected);
      expect(
        rig.read(hostedConnectionStatusProvider(fakeServerId)),
        HostedConnectionStatus.connected,
      );
      expect(rig.read(currentVaultProvider), mobileHomeRef);
      expect(identical(rig.read(vaultAccessProvider), offline), isTrue);
      expect(await offline!.schemaVersion(), isA<int>());
    });
  });
}
