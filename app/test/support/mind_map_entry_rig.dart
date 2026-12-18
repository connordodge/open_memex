// WI #361 (A7, Spec #349 R19-R22, R54, R55, R74-R76; TD7, TD8; D14, D15):
// helpers over A5's Map view pump (`mind_map_pump.dart`) for the desktop
// entry points: New mind map from the sidebar's `+ new`, its empty state's
// `+ New mind map` and the Command palette; the virtual new-map tab; the
// Mind maps sidebar section.
//
// [pumpWi361] pumps the workspace with no tab open over the pump's seeded
// maps ([mindMapPumpId], titled [wi361SeededTitle] unless told otherwise,
// and "Garden plan") and its text note "Packing list", the Command palette's
// production wiring (`paletteShellOverrides`) and a fake `memex add` that
// stores a mind map note the way memex does: a title another note has is
// refused with `title_conflict`; [Wi361Add.hold] keeps the create in flight;
// [Wi361Add.oldCli] answers with an older CLI's clap refusal of `--role
// mind-map`. The new note gets id [wi361NewId]. Invented note text only.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/ui_state_store.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/widgets/atoms.dart';
import 'package:open_memex_app/src/widgets/command_palette/command_palette.dart';
import 'package:open_memex_app/src/widgets/command_palette/palette_row.dart';

import 'fake_memex_cli.dart';
import 'fake_vault_db.dart';
import 'mind_map_keyboard_rig.dart';
import 'mind_map_pump.dart';

export 'mind_map_keyboard_rig.dart';
export 'mind_map_pump.dart';

/// The id `memex add` gives the new mind map.
const wi361NewId = '01J9NEWMAP0000000000000361';

/// The seeded map's title in [pumpWi361] (not the title the tests type, so
/// a create of `Trip to Lisbon` succeeds).
const wi361SeededTitle = 'Weekend in Porto';

/// The title the new-map tests type (boards FA2, D3-02).
const wi361Title = 'Trip to Lisbon';

/// The real clap 4 refusal of `memex add --role mind-map` by an older CLI.
const wi361RoleRefusal =
    "error: invalid value 'mind-map' for '--role <ROLE>'\n"
    '  [possible values: daily, topic]\n'
    '\n'
    "For more information, try '--help'.\n";

/// The fake `memex add` of [pumpWi361].
class Wi361Add {
  /// While set, each `add` waits for it before answering.
  Completer<void>? hold;

  /// Answer every `add` with [wi361RoleRefusal] (exit 2).
  bool oldCli = false;

  /// Answer every `add` with this server error `(code, message)`.
  (String, String)? refuse;

  /// The id the next create gets.
  String nextId = wi361NewId;

  /// Holds every `add` from now on; [release] lets them through.
  void holdAll() => hold = Completer<void>();

  void release() {
    final h = hold;
    hold = null;
    h?.complete();
  }
}

/// Pumps the workspace for the entry-point tests: no tab open (unless
/// [open]), the seeded map titled [mapTitle], the Command palette's
/// production wiring, and [add] behind `memex add`.
Future<(MindMapHarness, Wi361Add)> pumpWi361(
  WidgetTester tester, {
  String mapTitle = wi361SeededTitle,
  bool open = false,
  bool canWrite = true,
  FakeVaultDb? vault,
  bool realFonts = false,
  Size surfaceSize = const Size(1440, 871),
  List<Override> overrides = const [],
}) async {
  final h = await pumpMindMap(
    tester,
    title: mapTitle,
    open: open,
    canWrite: canWrite,
    vault: vault,
    realFonts: realFonts,
    surfaceSize: surfaceSize,
    overrides: [...paletteShellOverrides, ...overrides],
  );
  final add = Wi361Add();
  h.cli.on('add', (call) async {
    final held = add.hold;
    if (held != null) await held.future;
    if (add.oldCli) return FakeMemexCli.failure(wi361RoleRefusal, exitCode: 2);
    final refuse = add.refuse;
    if (refuse != null) return FakeMemexCli.error(refuse.$1, refuse.$2);
    final title = call.flag('title') ?? '';
    final taken = h.db.db.select('SELECT id FROM notes WHERE title = ?', [
      title,
    ]);
    if (taken.isNotEmpty) {
      final existing = taken.first['id'] as String;
      return FakeMemexCli.error(
        'title_conflict',
        'title conflicts with existing note $existing: $title',
        {'existing_id': existing, 'attempted_title': title},
      );
    }
    final now = h.clock.now().millisecondsSinceEpoch;
    final id = add.nextId;
    h.db.seedNote(
      id: id,
      title: title,
      content: call.stdinBody ?? '',
      frontmatter: jsonEncode({'role': ?call.flag('role')}),
      createdAt: now,
      updatedAt: now,
    );
    return FakeMemexCli.ok('Created note "$title"\nnote_id: $id\n');
  });
  return (h, add);
}

extension Wi361Entry on MindMapHarness {
  // ------------------------------------------------------------ the seams

  /// The Mind maps section's header.
  Finder get mindMapsHeader => find.byWidgetPredicate(
    (w) => w is PanelHeader && w.eyebrow == 'mind maps',
    description: 'PanelHeader(mind maps)',
  );

  /// The Canvases section's header.
  Finder get canvasesHeader => find.byWidgetPredicate(
    (w) => w is PanelHeader && w.eyebrow == 'canvases',
    description: 'PanelHeader(canvases)',
  );

  /// The header's `+ new` action.
  Finder get newAction =>
      find.descendant(of: mindMapsHeader, matching: find.text('+ NEW'));

  Finder get rail => byKey('mind-maps-rail');
  Finder row(String id) => byKey('mind-map-row-$id');

  /// The empty state's `+ New mind map` link (the plus may be a glyph or
  /// text). Only use it while no tab reads `New mind map`.
  Finder get emptyNew => find.textContaining('New mind map').hitTestable();

  /// The `memex add` calls so far.
  List<FakeCliCall> get adds => cli.callsFor('add');

  /// The `addNote` calls the notes domain saw, as `addNote:<title>:<role>`.
  List<String> get addNotes => [
    for (final w in notes.writes)
      if (w.startsWith('addNote:')) w,
  ];

  /// The bodies of the `updateNote` calls on note [id], in order.
  List<String> updateBodiesOf(String id) {
    final bodies = <String>[];
    var u = 0;
    for (final w in notes.writes) {
      if (!w.startsWith('updateNote:')) continue;
      if (w.startsWith('updateNote:$id@')) bodies.add(notes.updateBodies[u]);
      u++;
    }
    return bodies;
  }

  /// The harness of the map note [id] (its controller and finders).
  MindMapHarness of(String id) => MindMapHarness(
    tester: tester,
    container: container,
    db: db,
    cli: cli,
    clock: clock,
    doubles: doubles,
    noteId: id,
  );

  /// Whether the active tab shows a virtual (not yet created) map.
  bool get onVirtualMap => tabState.activeTab is VirtualMindMapTab;

  /// Whether any open tab shows a virtual map.
  bool get anyVirtualTab => tabState.tabs.any((t) => t is VirtualMindMapTab);

  /// The tabs `ui_state.json` holds now.
  List<PersistedTab> get persistedTabs => tabs.store.read().tabs;

  /// The chip of the active tab.
  Finder get activeChip => byKey('tab-${tabState.activeTab!.tabId}');

  /// Drops the two seeded maps (the vault then has no mind map) and lets
  /// the sidebar re-read.
  Future<void> dropMaps() async {
    db.db.execute('DELETE FROM notes WHERE id IN (?, ?)', [
      mindMapPumpId,
      mindMapPumpOtherMapId,
    ]);
    container.read(vaultRevisionProvider.notifier).state++;
    await settle();
  }

  // ------------------------------------------------------------ actions

  /// Taps the Mind maps header's `+ new`.
  Future<void> tapNew() async {
    expect(newAction, findsOneWidget, reason: 'the mind maps + new');
    await tester.tap(newAction, kind: PointerDeviceKind.mouse);
    await settle();
  }

  /// Opens the Command palette from the sidebar's Command bar.
  Future<void> openPalette() async {
    await tester.tap(find.byKey(PaletteKeys.commandBar));
    await settle();
    expect(find.byKey(PaletteKeys.palette), findsOneWidget);
  }

  /// The palette row of command `newMindMap`.
  Finder get paletteNewMindMap =>
      find.byKey(const Key('palette-row-command-newMindMap'));

  /// Opens the Command palette and chooses `New mind map`.
  Future<void> newFromPalette() async {
    await openPalette();
    expect(paletteNewMindMap, findsOneWidget);
    await tester.tap(paletteNewMindMap, kind: PointerDeviceKind.mouse);
    await settle();
  }

  /// Types [title] into the new map's central node.
  Future<void> typeTitle(String title) => type(title);

  /// Presses Return with no frame pumped after it.
  Future<void> returnNoPump() => tester.sendKeyEvent(LogicalKeyboardKey.enter);
}
