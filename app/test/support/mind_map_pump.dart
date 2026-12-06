// WI #359 (A5, Spec #349 D14): the shared desktop Map view pump. A6-A8 and
// C5-C7 use it from day one; others extend it in their own files (helper
// requests go to lead-348).
//
// It pumps the whole workspace (router -> Workspace -> MindMapNoteHost) over
// B3's recording doubles (`editor_access_doubles.dart`), B4's fake `memex
// update` (it stores the body, title and `--mind-map-json`), a FakeClock for
// `clockProvider`, `MindMapAnimationConfig.instant` (unless told otherwise),
// a recording EditorController (every `loadNote` and `reloadFromServer`), a
// recording reveal holder, and in-memory tabs. Or, with `workspace: false`,
// the host alone filling the window (goldens).
//
// Files that use it call `holdFontFetches()` at the top of `main()` (the
// pump checks), except golden files, which pass `realFonts: true` and get
// the bundled fonts `flutter_test_config.dart` preloads. Never pumpAndSettle
// the workspace (OmDot pulses forever): `settle()` pumps bounded frames.
//
// The default map is boards D1/D2's "Trip to Lisbon" (D1: Balanced, no
// Ginjinha, Miradouros folded; 24 nodes, 20 visible). Index keys: Getting
// there 0, Flights booked 0.0, Metro from airport 0.1, Where to stay 1,
// Lisbon stays 1.0, Book by Friday 1.1, Eat & drink 2, Pastéis de nata 2.0,
// Manteigaria 2.0.0, Belém bakery 2.0.1, Time Out Market 2.1, See 3, Tram 28
// 3.0 (one note line), Belém Tower 3.1, Miradouros 3.2 (folded, 4 hidden),
// Day trips 4, Sintra 4.0, Pena Palace 4.0.0, Cascais 4.1.
//
// Test seams (keys) the Map view provides besides D14's `mind-map-view`,
// `mind-map-node-<key>` and `mind-map-edit-field`: `mind-map-canvas` (the
// map area under the top bar), `mind-map-mode-map` / `mind-map-mode-text`
// (the two toggle segments, in the top bar and in Text view's toolbar),
// `mind-map-layout-button` with rows `mind-map-layout-balanced` /
// `mind-map-layout-right`, `note-menu-button` (More), `mind-map-undo`,
// `mind-map-zoom-out`, `mind-map-zoom-label`, `mind-map-zoom-in`,
// `mind-map-fit`, `mind-map-status-bar`, `mind-map-text-badge`,
// `mind-map-conflict-banner` with `mind-map-conflict-resolve` /
// `mind-map-conflict-reload`. Invented note text only.
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/db.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';
import 'package:open_memex_app/src/state/canvas_state.dart';
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mind_map_animation_config.dart';
import 'package:open_memex_app/src/state/mind_map_controller.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart';
import 'package:open_memex_app/src/state/note_reveal.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/ui_state_store.dart';
import 'package:open_memex_app/src/state/vault_access_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/theme/app_theme.dart';
import 'package:open_memex_app/src/vault_access/local/local_vault_access.dart';
import 'package:open_memex_app/src/widgets/mind_map/mind_map_note_host.dart';

import '../mind_map/mind_map_layout_fixtures.dart';
import 'app_harness.dart';
import 'editor_access_doubles.dart';
import 'editor_mind_map_rig.dart';
import 'fake_clock.dart';
import 'fake_memex_cli.dart';
import 'fake_vault_db.dart';
import 'font_fetch_hold.dart';

export '../mind_map/mind_map_layout_fixtures.dart'
    show lisbonTitle, lisbonBody, lisbonViewState;
export 'app_harness.dart' show pumpFrames;

/// The map note the pump opens (version 3).
const mindMapPumpId = '01J9MAP00000000000000000359';

/// A second, small map note "Garden plan" (version 2): [mindMapPumpOtherBody].
const mindMapPumpOtherMapId = '01J9MAP00000000000000001359';

/// A plain text note "Packing list" (version 2), no role.
const mindMapPumpTextId = '01J9TEXT0000000000000000359';

const mindMapPumpOtherBody = '- Beds\n  - Tomatoes\n- Shed\n';
const mindMapPumpTextBody = 'socks\ncharger\n';

/// The `rm` reply of the fake CLI for [noteId].
String mindMapPumpRmStdout(String noteId) =>
    '{"vault_id":"01HV0000000000000000000000","note_id":"$noteId",'
    '"deleted":true}';

/// Whether the pumped vault can be written (`VaultAccess.canWrite`): set it
/// false mid-test (a vault that loses write access after the map has
/// history). [pumpMindMap]'s `canWrite` false starts a test with no CLI at
/// all.
final mindMapPumpWritableProvider = StateProvider<bool>((_) => true);

/// The real EditorController, recording [loadNote] (note id and the stack
/// it was called from) and [reloadFromServer] before running them.
class MindMapPumpEditor extends EditorController {
  MindMapPumpEditor(super.ref);

  /// Each [loadNote]'s note id (null for none), in order.
  final List<String?> loads = [];

  /// The stack of each [loadNote], in order.
  final List<String> loadStacks = [];

  int reloads = 0;

  @override
  void loadNote(Note? note) {
    loads.add(note?.id);
    loadStacks.add(StackTrace.current.toString());
    super.loadNote(note);
  }

  @override
  Future<void> reloadFromServer() {
    reloads++;
    return super.reloadFromServer();
  }
}

/// The real reveal holder, recording every request.
class MindMapPumpReveal extends NoteRevealNotifier {
  final List<NoteRevealRequest> requests = [];

  @override
  void request(NoteRevealRequest r) {
    requests.add(r);
    super.request(r);
  }
}

/// A UI state store in memory, seeded with [initial].
class MindMapPumpStore extends UiStateStore {
  MindMapPumpStore(this._last) : super(vaultPath: '/vaults/My Vault');

  UiState _last;

  @override
  UiState read() => _last;

  @override
  Future<void> write(UiState state) {
    _last = state;
    return Future<void>.value();
  }

  @override
  Future<void> flush() => Future<void>.value();
}

/// Everything a Map view test needs after [pumpMindMap].
class MindMapHarness {
  MindMapHarness({
    required this.tester,
    required this.container,
    required this.db,
    required this.cli,
    required this.clock,
    required this.doubles,
    required this.noteId,
  });

  final WidgetTester tester;
  final ProviderContainer container;
  final FakeVaultDb db;
  final FakeMemexCli cli;
  final FakeClock clock;
  final EditorVaultDoubles doubles;

  /// The map note the pump seeded and opened.
  final String noteId;

  T read<T>(ProviderListenable<T> provider) => container.read(provider);

  // ---------------------------------------------------------- the doubles

  MindMapPumpEditor get editor =>
      read(editorControllerProvider.notifier) as MindMapPumpEditor;
  EditorStateValue get editorState => read(editorControllerProvider);
  EditorNotesAccess get notes => doubles.notes;
  MindMapPumpReveal get reveal =>
      read(noteRevealProvider.notifier) as MindMapPumpReveal;
  TabsNotifier get tabs => read(tabsProvider.notifier);
  TabsState get tabState => read(tabsProvider);

  /// The `loadNote` calls for [id] so far.
  int loadsOf(String id) => editor.loads.where((l) => l == id).length;

  /// The `updateNote` calls so far, in order.
  List<String> get updates => [
    for (final w in notes.writes)
      if (w.startsWith('updateNote:')) w,
  ];

  /// The map's controller (A4).
  MindMapController get map => read(mindMapControllerProvider(noteId).notifier);
  MindMapControllerState get ms => read(mindMapControllerProvider(noteId));

  /// The map's viewport (null until first shown).
  MindMapViewport? get viewport => read(mindMapViewportProvider(noteId));
  MindMapViewportController get viewportApi =>
      read(mindMapViewportProvider(noteId).notifier);

  /// The view mode of [tab] (a note tab, or a canvas tab zoomed into a note).
  MindMapViewMode modeOf(WorkspaceTab tab) =>
      read(mindMapViewModeProvider(mindMapModeKey(tab)!));

  // ---------------------------------------------------------- the view

  Finder get view => find.byKey(const Key('mind-map-view'));
  Finder get canvas => find.byKey(const Key('mind-map-canvas'));
  Finder node(String key) => find.byKey(Key('mind-map-node-$key'));
  Finder byKey(String key) => find.byKey(Key(key));

  /// The global rect of node [key]'s box.
  Rect rectOf(String key) => tester.getRect(node(key));

  /// The global rect of the map area.
  Rect get canvasRect => tester.getRect(canvas);

  /// The keys of every node box shown, sorted.
  List<String> get nodeKeys {
    final keys = <String>[];
    for (final e
        in find
            .byWidgetPredicate(
              (w) =>
                  w.key is ValueKey<String> &&
                  (w.key! as ValueKey<String>).value.startsWith(
                    'mind-map-node-',
                  ),
            )
            .evaluate()) {
      keys.add(
        (e.widget.key! as ValueKey<String>).value.substring(
          'mind-map-node-'.length,
        ),
      );
    }
    return keys..sort();
  }

  /// A point of the map area that no node box covers (away from the
  /// bottom-right cluster), for presses and drags on empty space.
  Offset emptyPoint() {
    final area = canvasRect;
    final boxes = [for (final k in nodeKeys) rectOf(k).inflate(12)];
    for (var y = area.top + 24; y < area.bottom - 80; y += 16) {
      for (var x = area.left + 24; x < area.right - 24; x += 16) {
        final p = Offset(x, y);
        if (!boxes.any((b) => b.contains(p))) return p;
      }
    }
    throw TestFailure('the map area has no empty point');
  }

  /// Every text under [under] in paint order, joined, with whitespace
  /// removed: `Map ⌘1` drawn as `Map`, `⌘`, `1` reads `Map⌘1`.
  String textUnder(Finder under) {
    final parts = <String>[];
    for (final e
        in find
            .descendant(of: under, matching: find.byType(RichText))
            .evaluate()) {
      parts.add((e.widget as RichText).text.toPlainText());
    }
    return parts.join().replaceAll(RegExp(r'\s+'), '');
  }

  /// Whether [text] (whitespace ignored) shows under [under] (the whole app
  /// when null).
  bool shows(String text, {Finder? under}) =>
      textUnder(under ?? find.byType(MaterialApp))
          .contains(text.replaceAll(RegExp(r'\s+'), ''));

  // ---------------------------------------------------------- actions

  /// Pumps bounded frames so async reads and writes finish.
  Future<void> settle([int frames = 5]) => pumpFrames(tester, frames: frames);

  /// Presses ⌘[digit] (1 or 2) and pumps frames.
  Future<void> shortcut(int digit) async {
    final key = switch (digit) {
      1 => LogicalKeyboardKey.digit1,
      2 => LogicalKeyboardKey.digit2,
      _ => throw ArgumentError.value(digit, 'digit'),
    };
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await settle();
  }

  /// Presses empty map space (clears the selection, focuses the map).
  Future<void> tapEmpty() async {
    await tester.tapAt(emptyPoint(), kind: PointerDeviceKind.mouse);
    await settle();
  }

  /// Taps node [key]'s box.
  Future<void> tapNode(String key) async {
    await tester.tap(node(key), kind: PointerDeviceKind.mouse);
    await settle();
  }

  /// Fires the save debounce and lets every write and read finish.
  Future<void> fireDebounce() async {
    clock.advance(saveDebounce);
    await settle();
  }

  /// Opens or focuses [tab] and pumps frames.
  Future<void> openTab(WorkspaceTab tab) async {
    tabs.openOrFocus(tab);
    await settle();
  }

  /// Another device stores the map one version up with [body] (and the
  /// given `mind_map` JSON), and the editor hears of it as the revision
  /// poller would tell it.
  Future<void> externalChange({
    required String body,
    String? mindMapJson,
  }) async {
    wi366ForeignWrite(
      db,
      noteId,
      version: db.getNote(noteId)!.version + 1,
      body: body,
      mindMapJson: mindMapJson,
    );
    await editor.serverChanged(noteId);
    await settle();
  }

  /// The colour of the pixel at global [p], read from the rendered frame.
  Future<Color> pixel(Offset p) async {
    final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
    final bytes = await tester.runAsync(() async {
      final image = await layer.toImage(
        Rect.fromLTWH(p.dx.floorToDouble(), p.dy.floorToDouble(), 1, 1),
      );
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      return data!.buffer.asUint8List();
    });
    final b = bytes!;
    return Color.fromARGB(255, b[0], b[1], b[2]);
  }

  /// The rendered pixels of global [rect] (RGBA, row major).
  Future<Uint8List> pixels(Rect rect) async {
    final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
    final bytes = await tester.runAsync(() async {
      final image = await layer.toImage(rect);
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      return data!.buffer.asUint8List();
    });
    return bytes!;
  }
}

/// The frontmatter of a map note with view state [viewState] (none: no
/// `mind_map` key).
String mindMapPumpFrontmatter(MindMapViewState? viewState) =>
    jsonEncode({'role': 'mind-map', 'mind_map': ?viewState?.toJson()});

/// Pumps the workspace with mind map note [mindMapPumpId] ([title], [body],
/// [viewState]; by default board D1's map) seeded into [vault] (a fresh V5
/// vault by default) next to [mindMapPumpOtherMapId] and
/// [mindMapPumpTextId], and opens the map's note tab (unless [open] is
/// false). [restore] seeds the persisted tabs (the active one is
/// [restoreActive]) as a relaunch finds them.
///
/// [canWrite] false: no `memex` CLI (the vault can't be written).
/// [animation]: `MindMapAnimationConfig.instant` unless given.
/// [workspace] false: `MindMapNoteHost` alone fills the window (no sidebar
/// or tab strip). [realFonts]: the file does not hold font fetches (goldens).
/// [overrides] are appended and must not repeat a provider the pump
/// overrides.
Future<MindMapHarness> pumpMindMap(
  WidgetTester tester, {
  String title = lisbonTitle,
  String? body,
  MindMapViewState? viewState,
  bool defaultViewState = true,
  FakeVaultDb? vault,
  bool open = true,
  List<WorkspaceTab> restore = const [],
  int restoreActive = 0,
  bool canWrite = true,
  MindMapAnimationConfig animation = MindMapAnimationConfig.instant,
  bool workspace = true,
  bool realFonts = false,
  Size surfaceSize = const Size(1440, 871),
  List<Override> overrides = const [],
}) async {
  expect(
    realFonts || fontFetchesHeld,
    isTrue,
    reason: 'call holdFontFetches() at the top of main()',
  );
  final db = vault ?? FakeVaultDb.v5();
  final state =
      viewState ??
      (body == null && defaultViewState
          ? lisbonViewState(MindMapLayoutStyle.balanced)
          : null);
  db
    ..seedNote(
      id: mindMapPumpId,
      title: title,
      content: body ?? lisbonBody(ginjinha: false),
      frontmatter: mindMapPumpFrontmatter(state),
      version: 3,
    )
    ..seedNote(
      id: mindMapPumpOtherMapId,
      title: 'Garden plan',
      content: mindMapPumpOtherBody,
      frontmatter: mindMapPumpFrontmatter(null),
      version: 2,
    )
    ..seedNote(
      id: mindMapPumpTextId,
      title: 'Packing list',
      content: mindMapPumpTextBody,
      version: 2,
    );
  final cli = FakeMemexCli()
    ..on('settings get', (_) => FakeMemexCli.ok(settingsGetMaxDepthStdout))
    ..on(
      'rm',
      (call) => FakeMemexCli.ok(mindMapPumpRmStdout(call.flag('note-id')!)),
    )
    ..onWi366UpdateWrites(db);
  final clock = FakeClock(DateTime(2026, 12, 5, 9));
  final doubles = EditorVaultDoubles(
    notesDb: db,
    dailyDb: db,
    cli: canWrite ? cli : null,
  );
  final store = MindMapPumpStore(
    UiState(
      tabs: [for (final t in restore) t.toPersisted()],
      activeTabIndex: restoreActive,
      canvasViewports: const {},
    ),
  );
  final pumpOverrides = <Override>[
    vaultAccessProvider.overrideWith((ref) {
      final path = ref.watch(currentVaultProvider).localPath;
      if (path == null) return null;
      final access = doubles.build(path);
      if (ref.watch(mindMapPumpWritableProvider)) return access;
      // The same reads and recorded domains, with no CLI to write through.
      return LocalVaultAccess(
        vaultPath: path,
        db: access.db,
        notes: access.notes,
        daily: access.daily,
      );
    }),
    editorControllerProvider.overrideWith(MindMapPumpEditor.new),
    noteRevealProvider.overrideWith(MindMapPumpReveal.new),
    mindMapAnimationConfigProvider.overrideWithValue(animation),
    canvasAnimationConfigProvider.overrideWithValue(
      const CanvasAnimationConfig(zoomDuration: Duration.zero),
    ),
    tabsProvider.overrideWith(
      (ref) => TabsNotifier(
        store: store,
        onPersistedSelection: (id) =>
            ref.read(selectedNoteIdProvider.notifier).state = id,
        onBeforeLeave: () =>
            ref.read(editorControllerProvider.notifier).flushPendingSave(),
        navigationObserver: ref.watch(tabsNavigationObserverProvider),
      ),
    ),
    ...overrides,
  ];

  final ProviderContainer container;
  if (workspace) {
    final h = await pumpWorkspace(
      tester,
      db: db,
      cli: cli,
      clock: clock,
      memexConfigured: canWrite,
      surfaceSize: surfaceSize,
      overrides: pumpOverrides,
    );
    container = h.container;
  } else {
    tester.view.physicalSize = surfaceSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    const dir = '/vaults/My Vault';
    container = ProviderContainer(
      overrides: [
        currentVaultProvider.overrideWith((_) => const LocalVaultRef(dir)),
        vaultDbProvider.overrideWithValue(db),
        memexCliProvider.overrideWithValue(canWrite ? cli : null),
        clockProvider.overrideWithValue(clock),
        ...pumpOverrides,
      ],
    );
    addTearDown(db.close);
    addTearDown(container.dispose);
    container.read(tabsProvider);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildOmTheme(),
          debugShowCheckedModeBanner: false,
          home: Scaffold(
            body: MindMapNoteHost(
              noteId: mindMapPumpId,
              rightPanelOpen: false,
              onToggleRightPanel: () {},
            ),
          ),
        ),
      ),
    );
  }
  container.read(tabsProvider);
  final h = MindMapHarness(
    tester: tester,
    container: container,
    db: db,
    cli: cli,
    clock: clock,
    doubles: doubles,
    noteId: mindMapPumpId,
  );
  if (open) await h.openTab(const NoteTab(mindMapPumpId));
  await h.settle();
  return h;
}
