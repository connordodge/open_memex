// WI #358 (A4, Spec #349 TD5, TD10; D2, D9, D10, D11): the rig for
// MindMapController tests. The real EditorController (a recording subclass
// that notes each `onContentChanged` / `onViewStateChanged` / `loadNote` and
// then runs the real method) over B3's recording `EditorNotesAccess`, B4's
// fake `memex update` (it stores the body, title and `--mind-map-json`), a
// FakeClock and a plain `tabsProvider` whose leave flushes the editor as the
// app's does. Local vault at a temp dir. Invented note text only.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/db.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mind_map_controller.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/ui_state_store.dart';
import 'package:open_memex_app/src/state/vault_access_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import 'editor_access_doubles.dart';
import 'editor_mind_map_rig.dart';
import 'fake_clock.dart';
import 'fake_memex_cli.dart';
import 'fake_vault_db.dart';

/// The mind map note "Weekend plan" (version 3).
const wi358MapId = '01J9MAP00000000000000000358';

/// The text note "Packing list" (version 2).
const wi358OtherId = '01J9TEXT0000000000000000358';

/// A canvas that can zoom into [wi358MapId].
const wi358CanvasId = '01J9CANVAS000000000000000358';

const wi358Title = 'Weekend plan';

/// [wi358MapId]'s stored body. Index paths: See [0], Castle [0,0],
/// Tram 28 [0,1], Eat [1], Market [1,0], Stay [2].
const wi358Body =
    '- See\n'
    '  - Castle\n'
    '  - Tram 28\n'
    '- Eat\n'
    '  - Market\n'
    '- Stay\n';

const wi358OtherBody = 'socks\ncharger\n';

/// [wi358Body] with the node at line [from] replaced by [to] (a whole line,
/// terminator included).
String wi358BodyWith(String from, String to) {
  expect(wi358Body.contains(from), isTrue, reason: 'fixture line $from');
  return wi358Body.replaceFirst(from, to);
}

/// A vault with the map [wi358MapId] and the text note [wi358OtherId]. The
/// map's frontmatter holds `mind_map` [mindMap] when given, or the verbatim
/// JSON text [mindMapJson]; neither: no `mind_map` key.
FakeVaultDb wi358Vault({
  Map<String, Object?>? mindMap,
  String? mindMapJson,
  String body = wi358Body,
}) {
  final role = jsonEncode({'role': 'mind-map'});
  final String frontmatter;
  if (mindMapJson != null) {
    frontmatter = '{"role":"mind-map","mind_map":$mindMapJson}';
  } else if (mindMap != null) {
    frontmatter = jsonEncode({'role': 'mind-map', 'mind_map': mindMap});
  } else {
    frontmatter = role;
  }
  return FakeVaultDb.v5()
    ..seedNote(
      id: wi358MapId,
      title: wi358Title,
      content: body,
      frontmatter: frontmatter,
      version: 3,
    )
    ..seedNote(
      id: wi358OtherId,
      title: 'Packing list',
      content: wi358OtherBody,
      version: 2,
    );
}

/// The real EditorController, recording the map-facing calls before running
/// them.
class Wi358RecordingEditor extends EditorController {
  Wi358RecordingEditor(super.ref);

  /// `content` per [onContentChanged], `view` per [onViewStateChanged], in
  /// call order.
  final List<String> calls = [];

  /// The note id of each [loadNote] (null for none), in order.
  final List<String?> loads = [];

  @override
  void onContentChanged(String value) {
    calls.add('content');
    super.onContentChanged(value);
  }

  @override
  void onViewStateChanged(Map<String, Object?>? mindMap) {
    calls.add('view');
    super.onViewStateChanged(mindMap);
  }

  @override
  void loadNote(Note? note) {
    loads.add(note?.id);
    super.loadNote(note);
  }
}

/// [json] read leniently and written back: the view state it means, so a
/// missing `mind_map` and `{}` compare equal.
Map<String, Object?> wi358Meaning(Object? json) =>
    MindMapViewState.fromJson(json).toJson();

/// The node at index path [path] of [doc] (`[]` is the central node).
/// Fails the test (no RangeError) when the document has no such node.
MindMapNode wi358NodeAt(MindMapDocument doc, List<int> path) {
  var node = doc.central;
  for (final i in path) {
    expect(
      i,
      lessThan(node.children.length),
      reason: 'the map has a node at $path',
    );
    node = node.children[i];
  }
  return node;
}

/// The texts of [doc]'s main branches, in order.
List<String> wi358MainTexts(MindMapDocument doc) => [
  for (final n in doc.mainBranches) n.text,
];

class Wi358Map {
  Wi358Map(this.c, this.doubles, this.db, this.cli, this.clock);

  final ProviderContainer c;
  final EditorVaultDoubles doubles;
  final FakeVaultDb db;
  final FakeMemexCli cli;
  final FakeClock clock;

  /// The [loadNote] calls this rig made (D10: the controller makes none).
  int rigLoads = 0;

  Wi358RecordingEditor get editor =>
      c.read(editorControllerProvider.notifier) as Wi358RecordingEditor;
  EditorStateValue get state => c.read(editorControllerProvider);
  EditorNotesAccess get notes => doubles.notes;
  TabsNotifier get tabs => c.read(tabsProvider.notifier);

  /// The editor's map-facing calls so far.
  List<String> get calls => editor.calls;

  MindMapController get map =>
      c.read(mindMapControllerProvider(wi358MapId).notifier);
  MindMapControllerState get ms =>
      c.read(mindMapControllerProvider(wi358MapId));

  /// Whether the map's controller exists (not disposed).
  bool get alive => c.exists(mindMapControllerProvider(wi358MapId));

  /// The `updateNote` calls the notes domain received, in order.
  List<String> get updates => [
    for (final w in notes.writes)
      if (w.startsWith('updateNote:')) w,
  ];

  Note stored(String id) => db.getNote(id)!;

  /// The editor loads the stored note [id] (as the note host does on
  /// arrival).
  void open(String id) {
    rigLoads++;
    editor.loadNote(stored(id));
  }

  /// Shows [tab] as the app does: the tab becomes active (a leave flushes
  /// the editor's pending save), the editor loads the note it shows when
  /// the active tab changed, and every queued write and read finishes.
  Future<void> showTab(WorkspaceTab tab) async {
    final before = c.read(tabsProvider).activeTab;
    tabs.openOrFocus(tab);
    await _arrived(before);
  }

  /// Closes [tab]; when the active tab changed the editor loads the note
  /// the new active tab shows.
  Future<void> closeTab(WorkspaceTab tab) async {
    final before = c.read(tabsProvider).activeTab;
    tabs.close(tab);
    await _arrived(before);
  }

  Future<void> _arrived(WorkspaceTab? before) async {
    await pumpEventQueue();
    final now = c.read(tabsProvider);
    if (now.activeTab != before && now.activeNoteId != null) {
      open(now.activeNoteId!);
    }
    await pumpEventQueue();
  }

  /// Fires the 500 ms save debounce and lets every write and read finish.
  Future<void> fireDebounce() async {
    clock.advance(saveDebounce);
    await pumpEventQueue();
  }

  /// Another device stores [wi358MapId] one version up, changing the given
  /// parts, and the editor hears of it (`serverChanged`, as the revision
  /// poller does).
  Future<bool> external({
    String? body,
    String? title,
    String? mindMapJson,
  }) async {
    wi366ForeignWrite(
      db,
      wi358MapId,
      version: stored(wi358MapId).version + 1,
      body: body,
      title: title,
      mindMapJson: mindMapJson,
    );
    final changed = await editor.serverChanged(wi358MapId);
    await pumpEventQueue();
    return changed;
  }

  /// Another writer stores [wi358MapId] one version up while the editor
  /// shows another note: nothing tells the editor.
  void storedChange({String? body, String? title, String? mindMapJson}) =>
      wi366ForeignWrite(
        db,
        wi358MapId,
        version: stored(wi358MapId).version + 1,
        body: body,
        title: title,
        mindMapJson: mindMapJson,
      );

  /// The map's stored `mind_map`, read straight from the database.
  Map<String, Object?>? get storedMindMap => wi366StoredMindMap(db, wi358MapId);
}

/// Builds a [Wi358Map] over [db] ([wi358Vault] by default) on a local vault.
/// With [canWrite] false the vault has no `memex` CLI (`VaultAccess.canWrite`
/// false). With [openMapTab] (the default) the map's note tab is open and
/// active and the editor shows the map.
Future<Wi358Map> wi358Map({
  FakeVaultDb? db,
  bool canWrite = true,
  bool openMapTab = true,
}) async {
  final vaultDb = db ?? wi358Vault();
  final dir = await Directory.systemTemp.createTemp('om358_map');
  final cli = FakeMemexCli();
  final clock = FakeClock(DateTime(2026, 12, 5, 9));
  final doubles = EditorVaultDoubles(
    notesDb: vaultDb,
    dailyDb: vaultDb,
    cli: canWrite ? cli : null,
  );
  final c = ProviderContainer(
    overrides: [
      currentVaultProvider.overrideWith((_) => LocalVaultRef(dir.path)),
      vaultDbProvider.overrideWithValue(null),
      memexCliProvider.overrideWithValue(canWrite ? cli : null),
      clockProvider.overrideWithValue(clock),
      editorSingleVaultOverride(doubles),
      editorControllerProvider.overrideWith(Wi358RecordingEditor.new),
      tabsProvider.overrideWith(
        (ref) => TabsNotifier(
          store: UiStateStore(vaultPath: '/dev/null'),
          onPersistedSelection: (_) {},
          onBeforeLeave: () =>
              ref.read(editorControllerProvider.notifier).flushPendingSave(),
        ),
      ),
    ],
  );
  addTearDown(() {
    c.dispose();
    vaultDb.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  cli.onWi366UpdateWrites(vaultDb);
  c.read(vaultAccessProvider);
  final e = Wi358Map(c, doubles, vaultDb, cli, clock);
  if (openMapTab) await e.showTab(const NoteTab(wi358MapId));
  return e;
}
