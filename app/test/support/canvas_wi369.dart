// WI #369 (B7, Spec #349 R82, R83, R85, R86, TD10): the rig for canvas
// selection, Remove from canvas and undo/redo.
//
// - [Wi369Canvas] is a live canvas domain: it records every write like
//   [Wi89Canvas] (before [Wi89Canvas.writeError]), then applies it to the
//   boards it serves, so a refetch after a remove, an undo or a redo shows
//   what the server would. [Wi369Canvas.failWith] fails chosen writes after
//   recording them; [Wi369Canvas.holdRemoves] holds every remove on a gate.
// - [pumpWi369] pumps a mini workspace: a 60 px strip with a note-drag source
//   over a host that shows the ACTIVE tab of a real [TabsNotifier] (a
//   CanvasView for a plain canvas tab, a placeholder otherwise), as
//   workspace.dart does, so a tab switch unmounts the canvas.
// - [Wi369Rig] drives it the way a desktop user does (mouse clicks, Shift
//   clicks, right clicks, macOS keys) and reads what it paints.
//
// Invented note text only. Never a real vault: the vault path is
// `/vaults/My Vault` and the CLI is a [FakeMemexCli] that answers nothing.
import 'dart:async';
import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/db.dart';
import 'package:open_memex_app/src/memex_cli.dart';
import 'package:open_memex_app/src/state/canvas_state.dart';
import 'package:open_memex_app/src/state/mind_map_support.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/ui_state_store.dart';
import 'package:open_memex_app/src/state/vault_access_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/theme/colors.dart';
import 'package:open_memex_app/src/vault_access/local/local_vault_access.dart';
import 'package:open_memex_app/src/widgets/canvas_view.dart';

import 'canvas_robot.dart';
import 'canvas_seeds.dart';
import 'fake_memex_cli.dart';
import 'mac_editing.dart';
import 'recording_tabs.dart';

/// Ids, titles and positions of the WI #369 boards (after design board X1).
abstract final class W369 {
  /// The main board: Weekly review linked to Inbox zero habit, Reading queue
  /// and Q1 goals.
  static const board = 'cv-369-board';

  /// A second canvas holding Inbox zero habit only.
  static const other = 'cv-369-other';

  /// A board with one note near the right window edge and one near the
  /// bottom edge.
  static const edges = 'cv-369-edges';

  static const weekly = 'n-369-weekly';
  static const inbox = 'n-369-inbox';
  static const reading = 'n-369-reading';
  static const q1 = 'n-369-q1';

  /// Not on any board: the note the drop source carries.
  static const garden = 'n-369-garden';

  /// On [edges]: its card ends 2 px inside the 800 px window's right edge.
  static const far = 'n-369-far';

  /// On [edges]: a menu below its card would cross the window's bottom.
  static const low = 'n-369-low';

  static const linkInbox = 'l-369-wi';
  static const linkReading = 'l-369-wr';
  static const linkQ1 = 'l-369-wq';

  static const titles = <String, String>{
    weekly: 'Weekly review',
    inbox: 'Inbox zero habit',
    reading: 'Reading queue',
    q1: 'Q1 goals',
    garden: 'Garden plan',
    far: 'Far corner',
    low: 'Low shelf',
  };

  static const weeklyAt = Offset(16, 40);
  static const inboxAt = Offset(250, 10);
  static const readingAt = Offset(250, 110);
  static const q1At = Offset(40, 170);
  static const farAt = Offset(630, 120);
  static const lowAt = Offset(100, 470);
}

/// The local vault every rig opens unless told otherwise.
const wi369Vault = LocalVaultRef('/vaults/My Vault');

/// A hosted vault (the gate tests set its server features).
const wi369Hosted = HostedVaultRef('srv-369', 'work');

/// The text the failed undo snackbar shows.
const wi369GoneText = "Can't undo: the note or canvas is gone.";

/// The text the older-server snackbar shows (D23).
const wi369UpdateText = 'Update memex to rename or delete canvases';

/// A C1 `not_found` failure of [operation].
MemexException wi369NotFound(String operation) => MemexException.fromC1(
  operation,
  <String, Object?>{'code': 'not_found', 'message': 'note not found'},
);

/// One placed note on a [Wi369Canvas] board.
class _Wi369Placed {
  _Wi369Placed(this.noteId, this.x, this.y, this.zOrder);
  final String noteId;
  double x;
  double y;
  final int zOrder;
}

class _Wi369Board {
  _Wi369Board(this.title);
  final String title;
  final placed = <String, _Wi369Placed>{};
  final links = <CanvasEdgeRow>[];
}

/// A live canvas domain over in-memory boards (see the file header).
class Wi369Canvas extends Wi89Canvas {
  Wi369Canvas() : super();

  final _boards = <String, _Wi369Board>{};

  /// Note titles; a note missing here is gone (an add answers `not_found`).
  final titles = Map<String, String>.of(W369.titles);

  /// Called after a write is recorded, with the op (`move`, `add`,
  /// `remove`) and the note id; a non-null result is thrown.
  Object? Function(String op, String noteId)? failWith;

  /// While true every remove waits on a new gate in [heldRemoves] (after it
  /// is recorded, before it fails or applies).
  bool holdRemoves = false;
  final heldRemoves = <Completer<void>>[];

  /// Places [noteId] on [canvasId] (creating the board) at [at].
  void place(String canvasId, String noteId, Offset at) {
    final board = _boards.putIfAbsent(canvasId, () => _Wi369Board('Board'));
    board.placed[noteId] = _Wi369Placed(
      noteId,
      at.dx,
      at.dy,
      board.placed.length,
    );
  }

  /// Adds the link [linkId] from [from] to [to] to [canvasId]'s board.
  void link(String canvasId, String linkId, String from, String to) {
    _boards[canvasId]!.links.add(wi89Edge(linkId, from, to));
  }

  /// Deletes [canvasId] (every later write on it answers `not_found`).
  void dropBoard(String canvasId) => _boards.remove(canvasId);

  /// Takes [noteId] off [canvasId] without recording a write (what a
  /// remove elsewhere does).
  void unplace(String canvasId, String noteId) =>
      _boards[canvasId]?.placed.remove(noteId);

  /// Where [noteId] is placed on [canvasId], or null.
  Offset? placedAt(String canvasId, String noteId) {
    final p = _boards[canvasId]?.placed[noteId];
    return p == null ? null : Offset(p.x, p.y);
  }

  @override
  Future<CanvasDetailRow?> getCanvasDetail(String canvasId) async {
    detailCalls.add(canvasId);
    final board = _boards[canvasId];
    if (board == null) return null;
    final placed = board.placed.values.toList();
    final ids = {for (final p in placed) p.noteId};
    return wi89Detail(
      canvasId,
      title: board.title,
      nodes: [
        for (final p in placed)
          wi89Node(
            p.noteId,
            titles[p.noteId] ?? p.noteId,
            p.x,
            p.y,
            zOrder: p.zOrder,
          ),
      ],
      edges: [
        for (final e in board.links)
          if (ids.contains(e.fromNoteId) && ids.contains(e.toNoteId)) e,
      ],
    );
  }

  void _fail(String op, String noteId) {
    final error = failWith?.call(op, noteId);
    if (error != null) throw error;
  }

  @override
  Future<CanvasNodeInfo> moveNode({
    required String canvasId,
    required String noteId,
    required double x,
    required double y,
    int? zOrder,
  }) async {
    final result = await super.moveNode(
      canvasId: canvasId,
      noteId: noteId,
      x: x,
      y: y,
      zOrder: zOrder,
    );
    _fail('move', noteId);
    final placed = _boards[canvasId]?.placed[noteId];
    if (placed == null) throw wi369NotFound('canvas move');
    placed
      ..x = x
      ..y = y;
    return result;
  }

  @override
  Future<CanvasNodeInfo> addToCanvas({
    required String canvasId,
    required String noteId,
    double x = 0.0,
    double y = 0.0,
  }) async {
    final result = await super.addToCanvas(
      canvasId: canvasId,
      noteId: noteId,
      x: x,
      y: y,
    );
    _fail('add', noteId);
    final board = _boards[canvasId];
    if (board == null || !titles.containsKey(noteId)) {
      throw wi369NotFound('canvas add');
    }
    board.placed[noteId] = _Wi369Placed(noteId, x, y, board.placed.length);
    return result;
  }

  @override
  Future<void> removeFromCanvas({
    required String canvasId,
    required String noteId,
  }) async {
    await super.removeFromCanvas(canvasId: canvasId, noteId: noteId);
    if (holdRemoves) {
      final gate = Completer<void>();
      heldRemoves.add(gate);
      await gate.future;
    }
    _fail('remove', noteId);
    final board = _boards[canvasId];
    if (board == null) throw wi369NotFound('canvas remove');
    board.placed.remove(noteId);
  }

  /// Every write recorded so far, in a comparable form.
  int get writeCount => moves.length + adds.length + removes.length;
}

/// The default live canvas: [W369.board] (four notes, three links),
/// [W369.other] (Inbox zero habit at (100, 100)) and [W369.edges] (Far
/// corner and Low shelf).
Wi369Canvas wi369Canvas() {
  final c = Wi369Canvas()
    ..place(W369.board, W369.weekly, W369.weeklyAt)
    ..place(W369.board, W369.inbox, W369.inboxAt)
    ..place(W369.board, W369.reading, W369.readingAt)
    ..place(W369.board, W369.q1, W369.q1At)
    ..place(W369.other, W369.inbox, const Offset(100, 100))
    ..place(W369.edges, W369.far, W369.farAt)
    ..place(W369.edges, W369.low, W369.lowAt);
  c
    ..link(W369.board, W369.linkInbox, W369.weekly, W369.inbox)
    ..link(W369.board, W369.linkReading, W369.weekly, W369.reading)
    ..link(W369.board, W369.linkQ1, W369.weekly, W369.q1);
  return c;
}

/// Key of the note source the drop tests drag onto the canvas.
const wi369DropSourceKey = Key('wi369-drop-source');

/// Shows the active tab: a CanvasView for a plain canvas tab, a placeholder
/// for a zoomed canvas tab or any other tab (as workspace.dart does).
class _Wi369TabHost extends ConsumerWidget {
  const _Wi369TabHost();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(tabsProvider).activeTab;
    if (active is CanvasTab) {
      final zoomed = active.zoomedNoteId;
      if (zoomed != null) {
        return SizedBox.expand(key: Key('wi369-zoomed-$zoomed'));
      }
      return CanvasView(
        key: Key('canvas-tab-${active.id}'),
        canvasId: active.id,
      );
    }
    return const SizedBox.expand(key: Key('wi369-other-tab'));
  }
}

Widget _wi369App({required bool dropStrip}) => MaterialApp(
  home: Scaffold(
    body: Column(
      children: [
        if (dropStrip)
          SizedBox(
            height: 60,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Draggable<String>(
                data: W369.garden,
                feedback: const SizedBox(width: 40, height: 20),
                child: Container(
                  key: wi369DropSourceKey,
                  width: 40,
                  height: 20,
                  color: OmColors.surface4,
                ),
              ),
            ),
          ),
        const Expanded(child: _Wi369TabHost()),
      ],
    ),
  ),
);

/// Pumps the WI #369 mini workspace (see the file header) in an 800x600
/// window ([size] when given) with [tabs] open (the first active) on
/// [vault]; a hosted [vault] reports [features] as its server features.
Future<Wi369Rig> pumpWi369(
  WidgetTester tester, {
  Wi369Canvas? canvas,
  VaultRef vault = wi369Vault,
  Set<String> features = const <String>{},
  List<WorkspaceTab> tabs = const [CanvasTab(W369.board)],
  Size size = const Size(800, 600),
  bool dropStrip = true,
  bool canWrite = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final live = canvas ?? wi369Canvas();
  final notes = Wi89Notes(vaultPath: '/vaults/My Vault');
  final cli = FakeMemexCli();
  final recorder = TabsRecorder();
  final storeDir = Directory.systemTemp.createTempSync('om369');
  addTearDown(() {
    try {
      storeDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  final container = ProviderContainer(
    overrides: [
      canvasAnimationConfigProvider.overrideWithValue(
        const CanvasAnimationConfig(
          zoomDuration: Duration.zero,
          persistDebounce: wi89Debounce,
        ),
      ),
      currentVaultProvider.overrideWith((_) => vault),
      vaultDbProvider.overrideWithValue(null),
      memexCliProvider.overrideWithValue(canWrite ? cli : null),
      serverFeaturesProvider.overrideWithValue(
        vault is HostedVaultRef ? features : const <String>{},
      ),
      vaultAccessProvider.overrideWith(
        (ref) => LocalVaultAccess(
          vaultPath: '/vaults/My Vault',
          cli: canWrite ? cli : null,
          canvas: live,
          notes: notes,
        ),
      ),
      tabsProvider.overrideWith((ref) {
        final n = TabsNotifier(
          store: UiStateStore(vaultPath: storeDir.path),
          onPersistedSelection: (_) {},
          isNewTabModifierPressed: () => false,
          navigationObserver: recorder.observer,
        );
        for (final t in tabs) {
          n.openOrFocus(t);
        }
        n.setActive(0);
        return n;
      }),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: _wi369App(dropStrip: dropStrip),
    ),
  );
  await tester.pump();
  await tester.pump();
  await tester.pump();
  recorder.navigated.clear();
  recorder.followed.clear();
  return Wi369Rig._(tester, container, live, notes, cli, recorder);
}

/// Drives and reads the WI #369 mini workspace.
class Wi369Rig {
  Wi369Rig._(
    this.tester,
    this.container,
    this.canvas,
    this.notes,
    this.cli,
    this.tabs,
  );

  final WidgetTester tester;
  final ProviderContainer container;
  final Wi369Canvas canvas;
  final Wi89Notes notes;
  final FakeMemexCli cli;

  /// Every target that reached `navigate` after the first frames.
  final TabsRecorder tabs;

  TabsNotifier get tabsNotifier => container.read(tabsProvider.notifier);
  int get revision => container.read(vaultRevisionProvider);

  /// The selection of [canvasId] (default [W369.board]).
  CanvasSelection selection([String canvasId = W369.board]) =>
      container.read(canvasSelectionProvider(canvasId));

  Set<String> selectedIds([String canvasId = W369.board]) =>
      selection(canvasId).selectedNodeIds;

  CanvasRobot robot([String canvasId = W369.board]) =>
      CanvasRobot(tester, canvasId);

  Finder view([String canvasId = W369.board]) =>
      find.byKey(Key('canvas-view-$canvasId'));
  Finder node(String noteId) => find.byKey(Key('canvas-node-$noteId'));

  Finder get chip => find.byKey(const Key('canvas-selection-chip'));
  Finder get menu => find.byKey(const Key('canvas-node-menu'));
  Finder get menuOpen => find.byKey(const Key('canvas-node-menu-open'));
  Finder get menuRemove => find.byKey(const Key('canvas-node-menu-remove'));
  Finder get toast => find.byKey(const Key('canvas-undo-toast'));
  Finder get toastUndo => find.byKey(const Key('canvas-undo-toast-undo'));
  Finder get inspector => find.byKey(const Key('edge-inspector'));
  Finder get labelField => find.byKey(const Key('edge-label-input'));

  /// The text of the first label field on screen (the edge inspector's or
  /// the link popover's).
  String get labelText => tester
      .widget<EditableText>(
        find
            .descendant(
              of: labelField.first,
              matching: find.byType(EditableText),
            )
            .first,
      )
      .controller
      .text;

  /// Ids of the painted cards and link ids of the painted edges.
  Set<String> nodeIds([String canvasId = W369.board]) =>
      robot(canvasId).nodeIds;
  List<String> edgeIds([String canvasId = W369.board]) =>
      robot(canvasId).edgeIds;

  /// Lets async writes land and the refetch they trigger build.
  Future<void> land() async {
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
  }

  /// Waits out the double-tap timeout, so the next click is a fresh
  /// gesture.
  Future<void> pause() => tester.pump(const Duration(milliseconds: 350));

  /// A primary mouse click on the centre of [noteId]'s card, then one
  /// frame of zero length (no double-tap timeout passes).
  Future<void> click(String noteId) async {
    await tester.tapAt(
      tester.getCenter(node(noteId)),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
  }

  /// A Shift-click on [noteId]'s card.
  Future<void> shiftClick(String noteId) =>
      tester.macClick(tester.getCenter(node(noteId)), shift: true);

  /// A secondary (right) mouse click on [noteId]'s card.
  Future<void> rightClick(String noteId) async {
    await tester.tapAt(
      tester.getCenter(node(noteId)),
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await tester.pump();
  }

  /// Two primary clicks 50 ms apart on [noteId]'s card.
  Future<void> doubleClick(String noteId) async {
    final at = tester.getCenter(node(noteId));
    await tester.tapAt(at, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(at, kind: PointerDeviceKind.mouse);
    await tester.pump();
    await tester.pump();
  }

  /// The empty canvas point the tests click: (300, 400) in the view, clear
  /// of every card, link, chip, toast and the edge inspector (which floats
  /// over the top right of the pane, to about y 315 in the view).
  Offset emptyPoint([String canvasId = W369.board]) =>
      tester.getTopLeft(view(canvasId)) + const Offset(300, 400);

  /// A primary click on empty canvas space (gives the canvas focus).
  Future<void> clickEmpty([String canvasId = W369.board]) async {
    await tester.tapAt(emptyPoint(canvasId), kind: PointerDeviceKind.mouse);
    await tester.pump();
    // Past the double-tap timeout so the next click starts a fresh gesture.
    await tester.pump(const Duration(milliseconds: 350));
  }

  /// Presses and releases [key] (macOS key events), then lets writes land.
  Future<bool> press(LogicalKeyboardKey key) async {
    final handled = await tester.sendKeyEvent(key, platform: 'macos');
    await tester.pump();
    return handled;
  }

  Future<bool> backspace() => press(LogicalKeyboardKey.backspace);
  Future<bool> forwardDelete() => press(LogicalKeyboardKey.delete);

  /// ⌘Z, then lets the replay land.
  Future<void> undo() async {
    await tester.macCmdChord(LogicalKeyboardKey.keyZ);
    await land();
  }

  /// ⇧⌘Z, then lets the replay land.
  Future<void> redo() async {
    await tester.macCmdChord(LogicalKeyboardKey.keyZ, shift: true);
    await land();
  }

  /// One mouse drag of [noteId]'s card by [delta] in ten steps, then the
  /// persist debounce and the write land. Returns the canvas position the
  /// move persisted.
  Future<Offset> drag(String noteId, Offset delta) async {
    final gesture = await tester.startGesture(
      tester.getCenter(node(noteId)),
      kind: PointerDeviceKind.mouse,
    );
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(delta / 10);
      await tester.pump();
    }
    await gesture.up();
    await tester.pump();
    await tester.pump(wi89Debounce + const Duration(milliseconds: 10));
    await land();
    final move = canvas.moves.lastWhere((m) => m.noteId == noteId);
    // Past the double-tap timeout so the next click starts a fresh gesture.
    await tester.pump(const Duration(milliseconds: 350));
    return Offset(move.x, move.y);
  }

  /// Drags the note source by [delta] onto the canvas and returns the
  /// canvas coordinate the feedback's top-left landed on.
  Future<Offset> dropGarden(Offset delta) async {
    final source = find.byKey(wi369DropSourceKey);
    final topLeft = tester.getTopLeft(source);
    final gesture = await tester.startGesture(
      tester.getCenter(source),
      kind: PointerDeviceKind.mouse,
    );
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(delta / 10);
      await tester.pump();
    }
    await gesture.up();
    await land();
    return topLeft + delta - tester.getTopLeft(view());
  }

  /// [noteId]'s laid-out top-left in canvas coordinates: its card's nearest
  /// `Positioned` (the lift of a selected card does not move it).
  Offset layoutAt(String noteId) {
    final positioned = tester.widget<Positioned>(
      find.ancestor(of: node(noteId), matching: find.byType(Positioned)).first,
    );
    return Offset(positioned.left!, positioned.top!);
  }

  /// [noteId]'s card box: the surface3 BoxDecoration under its key.
  Finder cardBox(String noteId) => find
      .descendant(
        of: node(noteId),
        matching: find.byWidgetPredicate(
          (w) =>
              w is DecoratedBox &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).color == OmColors.surface3,
        ),
      )
      .first;

  /// Every BoxShadow drawn under [noteId]'s key.
  List<BoxShadow> shadowsOf(String noteId) => [
    for (final e
        in find
            .descendant(of: node(noteId), matching: find.byType(DecoratedBox))
            .evaluate())
      if ((e.widget as DecoratedBox).decoration case final BoxDecoration d)
        ...?d.boxShadow,
  ];

  /// Whether a semantics node labelled with [noteId]'s title reports
  /// `selected: true`.
  bool semanticsSelected(String noteId) {
    final title = W369.titles[noteId]!;
    final nodes = find.semantics
        .byPredicate((SemanticsNode n) => n.label.contains(title))
        .evaluate();
    return nodes.any(
      (n) => n.getSemanticsData().flagsCollection.isSelected == Tristate.isTrue,
    );
  }

  /// The text drawn under [finder]: every RichText's plain text, joined by
  /// one space, whitespace collapsed.
  String textIn(Finder finder) => find
      .descendant(of: finder, matching: find.byType(RichText))
      .evaluate()
      .map((e) => (e.widget as RichText).text.toPlainText())
      .join(' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// The texts of every SnackBar on screen.
  List<String> get snackBarTexts => [
    for (final e in find.byType(SnackBar).evaluate())
      textIn(find.byWidget(e.widget)),
  ];
}
