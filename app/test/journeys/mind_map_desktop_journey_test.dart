// WI #361 (A7, Spec #349 Testing Strategy, R19-R21, R26-R28, TD7, TD10;
// boards FA1, FA2): the desktop mind map journey on fake vault access, from
// New mind map to undo. #375 (C5) adds the drag step and #377 (C7) the
// export step (each a recorded TEST-CHANGE here).
//
// New mind map (`+ new`) → `Trip to Lisbon` → Tab (creates the note, first
// branch in edit mode) → `Getting there` → Return (ends the edit) → Return
// (a sibling, in edit mode) → `Where to stay` → Return → ⌘Z (undoes the last
// add, `Add node`). It checks the created note, the body saved after each
// step, and the body after undo.
//
// Seams: `mind_map_entry_rig.dart` over A5's pump (recording notes domain,
// fake `memex add` / `memex update`, FakeClock). Invented note text only.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';

import '../support/font_fetch_hold.dart';
import '../support/mind_map_entry_rig.dart';

void main() {
  holdFontFetches();

  testWidgets('desktop mind map journey new type tab return undo', (
    tester,
  ) async {
    final (h, _) = await pumpWi361(tester);
    await h.openTab(const NoteTab(mindMapPumpTextId));

    // New mind map: the central node edits, nothing created.
    await h.tapNew();
    expect(h.view, findsOneWidget);
    expect(h.onVirtualMap, isTrue);
    expect(h.fieldFocused, isTrue);
    expect(h.adds, isEmpty);

    // The title, then Tab: the note is created, the first branch edits.
    await h.typeTitle(wi361Title);
    await h.press(LogicalKeyboardKey.tab);
    await h.settle();
    expect(h.addNotes, ['addNote:$wi361Title:mind-map']);
    expect(h.adds.single.stdinBody, '');
    expect(h.tabState.activeTab, const NoteTab(wi361NewId));
    expect(h.tabState.activeTab, isNot(isA<VirtualMindMapTab>()));
    final map = h.of(wi361NewId);
    expect(map.editingKey, '0', reason: 'the first branch edits');

    // Getting there, then Return ends the edit.
    await h.type('Getting there');
    await h.press(LogicalKeyboardKey.enter);
    await h.fireDebounce();
    expect(map.editingKey, isNull);
    expect(map.selectedKey, '0');
    expect(h.db.getNote(wi361NewId)!.contentMd, '- Getting there\n');
    expect(h.updateBodiesOf(wi361NewId).last, '- Getting there\n');

    // Return on the selected branch adds a sibling in edit mode.
    await h.press(LogicalKeyboardKey.enter);
    expect(map.editingKey, '1');
    await h.type('Where to stay');
    await h.press(LogicalKeyboardKey.enter);
    await h.fireDebounce();
    expect(map.selectedKey, '1');
    expect(
      h.db.getNote(wi361NewId)!.contentMd,
      '- Getting there\n- Where to stay\n',
    );
    expect(
      h.updateBodiesOf(wi361NewId).last,
      '- Getting there\n- Where to stay\n',
    );
    expect(map.ms.undoLabel, 'Add node');

    // ⌘Z undoes the last add.
    await h.press(LogicalKeyboardKey.keyZ, wi360Meta);
    await h.fireDebounce();
    expect(map.nodeCount, 1);
    expect(map.textOf('0'), 'Getting there');
    expect(h.db.getNote(wi361NewId)!.contentMd, '- Getting there\n');
    expect(h.updateBodiesOf(wi361NewId).last, '- Getting there\n');

    // One note created over the whole journey, titled as typed.
    expect(h.adds, hasLength(1));
    expect(h.db.getNote(wi361NewId)!.title, wi361Title);
    expect(h.db.getNote(wi361NewId)!.role, 'mind-map');
  });
}
