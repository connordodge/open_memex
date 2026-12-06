// WI #362 (A8, Spec #349 R44-R47, D13-D15): helpers over A5's Map view pump
// (`mind_map_pump.dart`) and A6's keyboard rig for links, the link picker,
// the link chip, the back chip, Turn into note and the task box.
//
// Seams (Keys) A8 adds:
// - `mind-map-link-chip-<index key>`: the link chip's press target, over
//   the first chip A3 paints in node <index key>'s card;
// - `mind-map-link-tooltip`: the chip's hover tooltip (D3-10);
// - `mind-map-task-box-<index key>`: the task box's press target (28x32 at
//   the card's left edge, pack 362);
// - `mind-map-link-picker`: the note picker ⌘L and `Link…` open, with its
//   query field `mind-map-link-picker-field` and one row per note,
//   `mind-map-link-picker-item-<title>`;
// - `mind-map-back-chip`: `← <map title>` in the note editor's toolbar.
// The `[[` list in the edit field is the existing `wikilink-popover` with
// rows `wikilink-popover-item-<title>`.
//
// The vault holds the pump's notes plus `Lisbon stays` and `Casa Alfama`
// (and, when asked, a note already called `Ginjinha in Rossio`); its fake
// `memex add` creates a note with id [createdPlainId] and refuses a title
// the vault already has with `title_conflict`. Invented note text only.
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';
import 'package:open_memex_app/src/state/tabs_state.dart' show WorkspaceTab;

import 'fake_memex_cli.dart';
import 'fake_vault_db.dart';
import 'footer_cli_fakes.dart';
import 'mind_map_keyboard_rig.dart';
import 'mind_map_pump.dart';
import 'recording_tabs.dart';

export 'footer_cli_fakes.dart' show createdPlainId;

/// The note `Lisbon stays` (the D1 map's `[[Lisbon stays]]` node).
const wi362LisbonStaysId = '01J9TEXT0000000000000001362';

/// The note `Casa Alfama`.
const wi362CasaId = '01J9TEXT0000000000000002362';

/// A note already called `Ginjinha in Rossio` (seeded on request).
const wi362GinjinhaId = '01J9TEXT0000000000000003362';

/// The D2 map (D1 plus `Ginjinha in Rossio`, node 2.2), Miradouros folded.
String get wi362D2Body => lisbonBody();

/// A fresh vault with the extra notes.
FakeVaultDb wi362Vault({bool ginjinhaTaken = false}) {
  final db = FakeVaultDb.v5();
  db
    ..seedNote(
      id: wi362LisbonStaysId,
      title: 'Lisbon stays',
      content: 'Three nights near Alfama.\n',
      version: 2,
    )
    ..seedNote(
      id: wi362CasaId,
      title: 'Casa Alfama',
      content: 'A guesthouse with a roof terrace.\n',
      version: 2,
    );
  if (ginjinhaTaken) {
    db.seedNote(
      id: wi362GinjinhaId,
      title: 'Ginjinha in Rossio',
      content: 'Cherry liqueur.\n',
      version: 2,
    );
  }
  return db;
}

/// Pumps the Map view over [wi362Vault] with [body] (board D1's map when
/// null) and a fake `memex add`. [tabs] records the navigation seam;
/// [restore] seeds the open tabs the map's tab joins (last).
Future<MindMapHarness> wi362Pump(
  WidgetTester tester, {
  String? body,
  String title = lisbonTitle,
  MindMapViewState? viewState,
  bool ginjinhaTaken = false,
  TabsRecorder? tabs,
  List<WorkspaceTab> restore = const [],
  List<Override> overrides = const [],
}) async {
  final db = wi362Vault(ginjinhaTaken: ginjinhaTaken);
  final h = await pumpMindMap(
    tester,
    title: title,
    body: body,
    restore: restore,
    viewState:
        viewState ??
        (body == null ? null : lisbonViewState(MindMapLayoutStyle.balanced)),
    vault: db,
    overrides: [?tabs?.override, ...overrides],
  );
  h.cli.onAddCreates(db);
  await h.settle();
  return h;
}

extension Wi362Links on MindMapHarness {
  // ------------------------------------------------------------ the seams

  Finder linkChip(String key) => byKey('mind-map-link-chip-$key');
  Finder taskBox(String key) => byKey('mind-map-task-box-$key');
  Finder get linkTooltip => byKey('mind-map-link-tooltip');
  Finder get linkPicker => byKey('mind-map-link-picker');
  Finder get pickerField => byKey('mind-map-link-picker-field');
  Finder pickerRow(String title) => byKey('mind-map-link-picker-item-$title');
  Finder get backChip => byKey('mind-map-back-chip');
  Finder get wikilinkPopover => byKey('wikilink-popover');
  Finder popoverRow(String title) => byKey('wikilink-popover-item-$title');

  /// The picker's query text.
  String get pickerText {
    final field = find.descendant(
      of: pickerField,
      matching: find.byType(EditableText),
      matchRoot: true,
    );
    expect(field, findsOneWidget, reason: 'the picker has its query field');
    return tester.widget<EditableText>(field).controller.text;
  }

  /// The `memex add` calls so far.
  List<FakeCliCall> get adds => cli.callsFor('add');

  /// The `addNote` writes so far.
  List<String> get addWrites => [
    for (final w in notes.writes)
      if (w.startsWith('addNote:')) w,
  ];

  /// The `deleteNote` writes so far.
  List<String> get deleteWrites => [
    for (final w in notes.writes)
      if (w.startsWith('deleteNote:')) w,
  ];

  // ------------------------------------------------------------ the menu

  /// Node menu row [label].
  Finder menuRow(String label) => find.descendant(
    of: nodeMenu,
    matching: find.text(label, findRichText: true),
  );

  /// The colour menu row [label]'s text is drawn in.
  Color? menuRowColor(String label) => tester
      .widget<RichText>(
        find.descendant(
          of: menuRow(label),
          matching: find.byType(RichText),
          matchRoot: true,
        ),
      )
      .text
      .style
      ?.color;

  /// Right-clicks node [key] and clicks menu row [label].
  Future<void> menuAction(String key, String label) async {
    await rightClick(key);
    expect(menuRow(label), findsOneWidget, reason: 'row $label');
    await tester.tap(menuRow(label), kind: PointerDeviceKind.mouse);
    await settle();
  }

  // ------------------------------------------------------------- pointer

  /// Clicks [target] with the mouse.
  Future<void> click(Finder target) async {
    expect(target, findsOneWidget);
    await tester.tap(target, kind: PointerDeviceKind.mouse);
    await settle();
  }

  /// Lets [by] pass on both the fake clock and the test's frame clock.
  Future<void> wait(Duration by) async {
    clock.advance(by);
    await tester.pump(by);
  }
}
