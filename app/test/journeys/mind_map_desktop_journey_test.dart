// WI #361 (A7, Spec #349 Testing Strategy, R19-R21, R26-R28, TD7, TD10;
// boards FA1, FA2): the desktop mind map journey on fake vault access, from
// New mind map to undo. #375 (C5) adds the drag step (AC19) and #377 (C7) the
// export step (AC20); each is a recorded TEST-CHANGE here.
//
// New mind map (`+ new`) → `Trip to Lisbon` → Tab (creates the note, first
// branch in edit mode) → `Getting there` → Return (ends the edit) → Return
// (a sibling, in edit mode) → `Where to stay` → Return → drag `Where to
// stay` to the other side of the central node (#375) → ⌘Z (undoes the drag)
// → ⌘Z (undoes the last add, `Add node`) → Export, Export as PNG (#377). It
// checks the created note, the body saved after each step, the body after
// each undo, and that the export is one PNG named after the map that writes
// nothing to the vault.
//
// Seams: `mind_map_entry_rig.dart` over A5's pump (recording notes domain,
// fake `memex add` / `memex update`, FakeClock); a fake export sink (never a
// real save panel). Invented note text only.
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_export.dart';
import 'package:open_memex_app/src/state/file_revealer.dart';
import 'package:open_memex_app/src/state/mind_map_export_sink.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';

import '../support/fake_file_revealer.dart';
import '../support/font_fetch_hold.dart';
import '../support/mind_map_drag_rig.dart';
import '../support/mind_map_entry_rig.dart';
import '../support/wi377_export_fakes.dart';

/// Alternates real async (`Picture.toImage`) with a frame until [done].
Future<void> _until(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 400 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
}

void main() {
  holdFontFetches();

  testWidgets('desktop mind map journey new type tab return undo', (
    tester,
  ) async {
    final sink = Wi377FakeSink();
    final (h, _) = await pumpWi361(
      tester,
      overrides: [
        mapExportSinkProvider.overrideWithValue(sink),
        fileRevealerProvider.overrideWithValue(FakeFileRevealer()),
      ],
    );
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

    // #375 AC19: dragging `Where to stay` to the other side of the central
    // node saves its side; ⌘Z restores the body and the mind map. (The
    // second branch starts on the left of the central node.)
    const twoBranches = '- Getting there\n- Where to stay\n';
    expect(map.rectOf('1').right, lessThan(map.rectOf('c').left));
    expect(map.storedMindMap?['sides'], isNull, reason: 'no side stored yet');
    final target = map.belowAll(40);
    map.expectA3('1', target, wi375ToRight);
    await map.dropAt('1', target);
    await h.fireDebounce();
    expect(map.storedMindMap?['sides'], {'Where to stay': 'right'});
    expect(map.storedBody, twoBranches, reason: 'a move across sides keeps it');
    expect(map.rectOf('1').left, greaterThan(map.rectOf('c').right));

    await h.press(LogicalKeyboardKey.keyZ, wi360Meta);
    await h.fireDebounce();
    expect(map.storedBody, twoBranches);
    expect(
      map.storedMindMap,
      anyOf(isNull, isEmpty),
      reason: 'the mind_map is as it was: absent or empty, nothing else',
    );
    expect(map.storedMindMap?['sides'], isNull);
    expect(map.nodeCount, 2, reason: 'both branches are still there');

    // ⌘Z undoes the last add.
    await h.press(LogicalKeyboardKey.keyZ, wi360Meta);
    await h.fireDebounce();
    expect(map.nodeCount, 1);
    expect(map.textOf('0'), 'Getting there');
    expect(h.db.getNote(wi361NewId)!.contentMd, '- Getting there\n');
    expect(h.updateBodiesOf(wi361NewId).last, '- Getting there\n');

    // #377 AC20: Export, Export as PNG. One PNG named after the map; the
    // vault's body and mind_map are as they were.
    final noteBefore = h.db.getNote(wi361NewId)!;
    final updatesBefore = h.updateBodiesOf(wi361NewId).length;
    final cliUpdatesBefore = h.cliUpdates.length;
    expect(sink.requests, isEmpty, reason: 'nothing exported before');
    await tester.tap(
      find.byKey(const Key('mind-map-export-button')),
      kind: PointerDeviceKind.mouse,
    );
    await h.settle();
    expect(find.byKey(const Key('mind-map-export-menu')), findsOneWidget);
    await tester.tap(
      find.byKey(const Key('mind-map-export-png')),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await _until(tester, () => sink.answered >= 1);
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 750));
    await h.fireDebounce();

    expect(sink.requests, hasLength(1), reason: 'one export');
    final export = sink.requests.single;
    expect(export.format, MapExportFormat.png);
    expect(export.fileName, '$wi361Title.png');
    expect(
      String.fromCharCodes(export.bytes.sublist(1, 4)),
      'PNG',
      reason: 'a PNG',
    );
    final reference = await tester.runAsync(
      () => composeMindMapPng(doc: map.ms.doc, viewState: map.ms.viewState),
    );
    expect(export.bytes, reference!.bytes, reason: 'the map as it is saved');
    expect(find.text('Exported $wi361Title.png'), findsOneWidget);
    final noteAfter = h.db.getNote(wi361NewId)!;
    expect(noteAfter.contentMd, noteBefore.contentMd, reason: 'body unchanged');
    expect(
      jsonDecode(noteAfter.frontmatter)['mind_map'],
      jsonDecode(noteBefore.frontmatter)['mind_map'],
      reason: 'mind_map unchanged',
    );
    expect(h.updateBodiesOf(wi361NewId), hasLength(updatesBefore));
    expect(h.cliUpdates, hasLength(cliUpdatesBefore), reason: 'no write');

    // One note created over the whole journey, titled as typed.
    expect(h.adds, hasLength(1));
    expect(h.db.getNote(wi361NewId)!.title, wi361Title);
    expect(h.db.getNote(wi361NewId)!.role, 'mind-map');
  });
}
