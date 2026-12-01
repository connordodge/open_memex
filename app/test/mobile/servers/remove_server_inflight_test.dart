// WI #256 (A7, Spec #248 Req 48, ruling D20): Remove waits for the editor
// write still running into the removed server's vault, so the write cannot
// queue its text under the removed server after the queue was emptied. The
// first Today edit's create is held in flight while Remove is pressed.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/state/today_state.dart'
    show virtualTodayNote;
import 'package:open_memex_app/src/state/vault_state.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_servers_rig.dart';

const _date = '2026-10-20';
const _typed = 'typed in home while its daily note was created';
const _dailyId = '01M5DQAYZ9D20HOMEDA1LY0002';

void main() {
  holdFontFetches();

  testWidgets(
    'Remove waits for a first Today edit still being created in the open vault and leaves nothing queued for the removed server',
    (tester) async {
      final nas = wi256Nas();
      final notes = '/vaults/$wi256Home/api/v1/notes';
      nas.server
        ..route(
          'POST',
          notes,
          status: 201,
          json: {
            'adopted': false,
            'note_id': _dailyId,
            'tags': <String>[],
            'title': _date,
          },
        )
        ..route(
          'GET',
          '$notes/$_dailyId',
          json: {
            'agent_read_only': false,
            'content_md': _typed,
            'created_at': 1792535788000,
            'footer_tags': <String>[],
            'frontmatter': {'role': 'daily'},
            'note_id': _dailyId,
            'tags': <String>[],
            'title': _date,
            'updated_at': 1792535788000,
            'version': 1,
          },
        );
      final rig = await pumpWi256App(tester, servers: [nas, wi256Office()]);
      await wi256OpenRemove(tester, wi256NasId);
      expect(rig.read(currentVaultProvider), wi256HomeRef);

      // The create goes out and is held; Remove is pressed meanwhile.
      final editor = rig.read(editorControllerProvider.notifier);
      editor.loadNote(virtualTodayNote(_date));
      editor.onContentChanged(_typed);
      nas.server.hold();
      editor.flushPendingSave();
      await tester.pump();
      await wi256Tap(tester, find.byKey(wi256ConfirmRemoveKey));

      expect(
        [for (final s in rig.mobile.settings.savedServers) s.id],
        contains(wi256NasId),
        reason: 'the removal waits for the write in flight',
      );

      nas.server.release();
      await wi256Settle(tester);
      await wi256Settle(tester);

      expect(rig.mobile.settings.savedServers.map((s) => s.id), [
        wi256OfficeId,
      ]);
      expect(
        [for (final q in rig.read(pendingSaveQueueProvider)) q.vault.serverId],
        isNot(contains(wi256NasId)),
        reason: 'the late write queued nothing for the removed server',
      );
      expect(rig.read(currentVaultProvider), wi256TeamRef);
    },
    variant: wi256Ios,
  );
}
