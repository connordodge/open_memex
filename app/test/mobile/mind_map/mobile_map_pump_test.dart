// WI #372 (D14): the phone map pump itself. Its stateful fake serves the map
// note, stores what the editor saves (`mind_map` included), refuses a stale
// save with `version_conflict`, lists notes by role and bumps the revision on
// every write. These are seam checks, not AC tests: they pass before the map
// screen exists.
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mind_map_support.dart';

import '../../support/font_fetch_hold.dart';
import '../../support/mobile_map_pump.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

void main() {
  holdFontFetches();

  testWidgets('the pump opens the map note into the one editor', (
    tester,
  ) async {
    final rig = await pumpMobileMap(tester);
    expect(rig.editor.activeNoteId, mobileMapId);
    expect(rig.selection.lastRead(mobileMapId)?.role, 'mind-map');
    expect(rig.state.top?.noteId, mobileMapId);
    expect(rig.read(mindMapSupportProvider), isTrue);
    expect(rig.loadsOf(mobileMapId), 1);
  }, variant: _ios);

  testWidgets('a server without mind_maps leaves maps unsupported', (
    tester,
  ) async {
    final rig = await pumpMobileMap(tester, features: const ['canvas_edits']);
    expect(rig.read(mindMapSupportProvider), isFalse);
  }, variant: _ios);

  testWidgets(
    'the fake stores a save with mind_map and a stale save conflicts',
    (tester) async {
      final rig = await pumpMobileMap(tester);
      final before = rig.notes.revision;
      rig.editor.onViewStateChanged({
        'collapsed': [
          ['See', 'Miradouros'],
          ['Day trips'],
        ],
      });
      await rig.fireDebounce();
      expect(rig.patches(), hasLength(1));
      final stored = rig.notes.notes[mobileMapId]!;
      expect(stored.version, 4);
      expect(stored.mindMap?['collapsed'], [
        ['See', 'Miradouros'],
        ['Day trips'],
      ]);
      expect(rig.notes.revision, greaterThan(before));

      rig.notes.foreignWrite(
        mobileMapId,
        body: stored.body.replaceFirst('Cascais', 'Cascais beach'),
        bumpRevision: false,
      );
      rig.editor.onContentChanged(
        stored.body.replaceFirst('Cascais', 'Cascais by train'),
      );
      await rig.fireDebounce();
      expect(rig.editorState.status, SaveStatus.conflict);
    },
    variant: _ios,
  );
}
