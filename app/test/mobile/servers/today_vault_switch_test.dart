// WI #256, ruling D20 (AC 19), the mobile switch through the server sheet:
// a first Today edit typed in one vault and still in flight or unsent when
// the person taps another vault in the sheet never shows in that vault's
// Today and never creates a daily note there; it still saves into its own
// vault. Hosted paths are built from the vault-name constants.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/state/today_state.dart'
    show virtualTodayNote;
import 'package:open_memex_app/src/state/vault_state.dart';

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_servers_rig.dart';

/// A day with no daily note in the fixtures.
const _date = '2026-10-20';
const _typed = 'typed in home before the sheet switch';

/// Every write [server] got from [mark] on, as `METHOD path`.
List<String> _writes(FakeVaultServer server, [int mark = 0]) => [
  for (final r in server.requests.skip(mark))
    if (r.method != 'GET') '${r.method} ${r.url.path}',
];

void main() {
  holdFontFetches();

  testWidgets(
    'a first Today edit in flight when team is tapped in the sheet shows nothing in team and creates the note in home only',
    (tester) async {
      final rig = await pumpWi256App(tester);
      final editor = rig.read(editorControllerProvider.notifier);
      editor.loadNote(virtualTodayNote(_date));
      editor.onContentChanged(_typed);
      final mark = rig.nas.requests.length;
      await wi256OpenSheet(tester);
      // The create is sent by the sheet's flush and held in flight.
      rig.nas.hold();

      await wi256Tap(
        tester,
        find.byKey(wi256VaultRowKey(wi256OfficeId, wi256Team)),
      );
      rig.nas.release();
      editor.loadNote(virtualTodayNote(_date));
      await wi256Settle(tester);

      expect(rig.read(currentVaultProvider), wi256TeamRef);
      expect(rig.read(editorControllerProvider).contentMd, isEmpty);
      final writes = _writes(rig.nas, mark);
      expect(
        writes.where((w) => w.startsWith('POST /vaults/$wi256Home/')),
        hasLength(1),
        reason: 'the daily note was created in home',
      );
      expect(writes.where((w) => !w.contains('/vaults/$wi256Home/')), isEmpty);
      expect(
        _writes(rig.office),
        isEmpty,
        reason: 'no daily note was created in team',
      );
      expect(rig.read(pendingSaveQueueProvider), isEmpty);
    },
    variant: wi256Ios,
  );

  testWidgets(
    'a first Today edit home could not send stays queued for home when recipes is tapped in the sheet and never reaches recipes',
    (tester) async {
      final rig = await pumpWi256App(tester);
      final editor = rig.read(editorControllerProvider.notifier);
      editor.loadNote(virtualTodayNote(_date));
      editor.onContentChanged(_typed);
      final mark = rig.nas.requests.length;
      await wi256OpenSheet(tester);
      // nas refuses the create the flush sends, then answers again for the
      // switch.
      rig.nas.failure = FakeServerFailure.refused;
      final recipes = find.byKey(wi256VaultRowKey(wi256NasId, wi256Recipes));
      await tester.ensureVisible(recipes);
      await tester.pump();
      await tester.tap(recipes);
      await tester.pump();
      rig.nas.failure = null;
      await wi256Settle(tester);
      editor.loadNote(virtualTodayNote(_date));
      await wi256Settle(tester);

      expect(rig.read(currentVaultProvider), wi256RecipesRef);
      expect(rig.read(editorControllerProvider).contentMd, isEmpty);
      expect(
        _writes(
          rig.nas,
          mark,
        ).where((w) => w.contains('/vaults/$wi256Recipes/')),
        isEmpty,
        reason: 'nothing was created in recipes',
      );
      final queued = rig.read(pendingSaveQueueProvider);
      expect([for (final q in queued) q.vault], everyElement(wi256HomeRef));
      expect(
        [for (final q in queued) q.save.text],
        contains(_typed),
        reason: 'home keeps the text to send when it answers',
      );
    },
    variant: wi256Ios,
  );

  testWidgets(
    'a first Today edit home could not send stays queued for home when team is tapped on a server that cannot be reached and team opens offline with nothing from home',
    (tester) async {
      final rig = await pumpWi256App(tester);
      final editor = rig.read(editorControllerProvider.notifier);
      editor.loadNote(virtualTodayNote(_date));
      editor.onContentChanged(_typed);
      await wi256OpenSheet(tester);
      // nas refuses the create the flush sends; office can't be reached
      // when its vault is tapped, so team opens offline (Req 46a).
      rig.nas.failure = FakeServerFailure.refused;
      rig.office.failure = FakeServerFailure.refused;

      await wi256Tap(
        tester,
        find.byKey(wi256VaultRowKey(wi256OfficeId, wi256Team)),
      );
      editor.loadNote(virtualTodayNote(_date));
      await wi256Settle(tester);

      expect(find.byKey(wi256SheetKey), findsNothing);
      expect(rig.read(currentVaultProvider), wi256TeamRef);
      expect(
        rig.read(hostedConnectionStatusProvider(wi256OfficeId)),
        isNot(HostedConnectionStatus.connected),
        reason: 'team opened offline',
      );
      final shown = rig.read(editorControllerProvider);
      expect(shown.contentMd, isEmpty, reason: 'home text never shows in team');
      expect(shown.errorMessage, isNull);
      final queued = rig.read(pendingSaveQueueProvider);
      expect([for (final q in queued) q.vault], everyElement(wi256HomeRef));
      expect([for (final q in queued) q.save.text], contains(_typed));
      expect(
        rig.office.requests.where((r) => r.method != 'GET'),
        isEmpty,
        reason: 'nothing of home was sent to office',
      );
    },
    variant: wi256Ios,
  );
}
