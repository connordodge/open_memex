// WI #370 (B8, Spec #349 R84, R86; rulings D21, D23): the rig for the
// sidebar canvas row menu (Rename…, Delete…), its two dialogs and the
// rename and delete flows in app/lib/src/state/canvas_actions.dart.
//
// - [Wi370Canvas] is a live canvas domain: it records every rename and
//   delete like [Wi89Canvas] (before [Wi89Canvas.writeError] is thrown), then
//   applies it to the rows it lists, so the re-read after a bump shows what
//   the vault would.
// - [pumpWi370] pumps the canvases rail the way sidebar.dart mounts it
//   (VaultAsyncView over canvasesAsyncProvider, the active canvas tab
//   highlighted) in a 268 px column of an 800x600 window, over a real
//   [TabsNotifier].
// - [Wi370Rig] drives it the way a desktop user does (right click, keys,
//   clicks) and reads the dialogs, the snackbar and the tabs.
//
// Invented canvas titles only. Never a real vault: the vault path is
// `/vaults/My Vault` and the CLI is a [FakeMemexCli] that answers nothing.
import 'dart:io';

import 'package:flutter/gestures.dart';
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
import 'package:open_memex_app/src/theme/app_theme.dart';
import 'package:open_memex_app/src/vault_access/vault_async_view.dart';
import 'package:open_memex_app/src/vault_access/local/local_vault_access.dart';
import 'package:open_memex_app/src/widgets/sidebar/canvases_rail.dart';

import 'canvas_seeds.dart';
import 'fake_memex_cli.dart';
import 'recording_tabs.dart';

/// Ids and titles of the WI #370 canvases (after design board X1).
abstract final class W370 {
  /// `Weekly review`, version 7, four nodes: the canvas most tests rename or
  /// delete.
  static const weekly = 'cv-370-weekly';

  /// `Q1 plans`, version 3: the title a rename can collide with.
  static const q1 = 'cv-370-q1';

  /// `Reading list`, version 2, empty.
  static const reading = 'cv-370-reading';

  /// A note that is not a canvas (its tab must survive a canvas delete).
  static const note = 'n-370-note';

  /// A note a canvas tab zooms into.
  static const zoomed = 'n-370-zoomed';

  static const weeklyTitle = 'Weekly review';
  static const q1Title = 'Q1 plans';
  static const readingTitle = 'Reading list';

  static const weeklyVersion = 7;
  static const q1Version = 3;
  static const readingVersion = 2;
}

/// The local vault every rig opens unless told otherwise.
const wi370Vault = LocalVaultRef('/vaults/My Vault');

/// A hosted vault (the tests set its server features).
const wi370Hosted = HostedVaultRef('srv-370', 'work');

/// The older-server snackbar (D23).
const wi370UpdateText = 'Update memex to rename or delete canvases';

/// The stale or missing canvas snackbar for [title] (pack 370).
String wi370ChangedText(String title) =>
    'Canvas “$title” changed elsewhere. Try again.';

/// A C1 failure of [operation] with [code] and [message].
MemexException wi370C1(
  String operation,
  String code,
  String message, [
  Map<String, Object?> fields = const {},
]) => MemexException.fromC1(operation, <String, Object?>{
  'code': code,
  'message': message,
  ...fields,
});

/// A [CanvasRow] built at run time.
CanvasRow wi370Row(String id, String title, int version, {int nodeCount = 0}) =>
    CanvasRow(
      canvasId: id,
      title: title,
      createdAt: 1759500000000,
      updatedAt: 1759500000000 + version,
      version: version,
      nodeCount: nodeCount,
    );

/// The three canvases the rail lists by default, in rail order.
List<CanvasRow> wi370Rows() => [
  wi370Row(W370.weekly, W370.weeklyTitle, W370.weeklyVersion, nodeCount: 4),
  wi370Row(W370.q1, W370.q1Title, W370.q1Version),
  wi370Row(W370.reading, W370.readingTitle, W370.readingVersion),
];

/// A live canvas domain over the rows it lists (see the file header).
class Wi370Canvas extends Wi89Canvas {
  Wi370Canvas({List<CanvasRow>? rows})
    : super(vaultPath: '/vaults/My Vault', canvases: rows ?? wi370Rows());

  @override
  Future<CanvasInfo> renameCanvas({
    required String canvasId,
    required String title,
    required int expectedVersion,
  }) async {
    final info = await super.renameCanvas(
      canvasId: canvasId,
      title: title,
      expectedVersion: expectedVersion,
    );
    canvases = [
      for (final c in canvases)
        if (c.canvasId == canvasId)
          wi370Row(c.canvasId, title, c.version + 1, nodeCount: c.nodeCount)
        else
          c,
    ];
    return info;
  }

  @override
  Future<void> deleteCanvas({
    required String canvasId,
    required int expectedVersion,
  }) async {
    await super.deleteCanvas(
      canvasId: canvasId,
      expectedVersion: expectedVersion,
    );
    canvases = [
      for (final c in canvases)
        if (c.canvasId != canvasId) c,
    ];
  }
}

/// Key of the widget whose context the action tests pass as the host
/// context (inside the Scaffold, so it reaches the ScaffoldMessenger).
const wi370HostKey = Key('wi370-host');

/// The canvases rail, mounted as sidebar.dart mounts it.
class _Wi370RailHost extends ConsumerWidget {
  const _Wi370RailHost();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(activeTabProvider);
    return VaultAsyncView<List<CanvasRow>>(
      value: ref.watch(canvasesAsyncProvider),
      empty: const <CanvasRow>[],
      builder: (_, canvases) => CanvasesRail(
        canvases: canvases,
        activeCanvasId: active is CanvasTab ? active.id : null,
      ),
    );
  }
}

Widget _wi370App(Alignment railAlignment) => MaterialApp(
  theme: buildOmTheme(),
  darkTheme: buildOmTheme(),
  home: Scaffold(
    body: SizedBox.expand(
      key: wi370HostKey,
      child: Align(
        alignment: railAlignment,
        child: const SizedBox(width: 268, child: _Wi370RailHost()),
      ),
    ),
  ),
);

/// Pumps the WI #370 rail (see the file header) in an 800x600 window
/// ([size] when given), the rail column at [railAlignment], with [tabs] open
/// (the first active) on [vault]; a hosted [vault] reports [features] as its
/// server features. [noCli] opens a local vault with no `memex` CLI
/// (`canWrite` false); [noAccess] gives no vault access at all.
Future<Wi370Rig> pumpWi370(
  WidgetTester tester, {
  Wi370Canvas? canvas,
  VaultRef vault = wi370Vault,
  Set<String> features = const <String>{},
  List<WorkspaceTab> tabs = const [CanvasTab(W370.weekly)],
  Size size = const Size(800, 600),
  Alignment railAlignment = Alignment.topLeft,
  bool noCli = false,
  bool noAccess = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final live = canvas ?? Wi370Canvas();
  final cli = FakeMemexCli();
  final recorder = TabsRecorder();
  final storeDir = Directory.systemTemp.createTempSync('om370');
  addTearDown(() {
    try {
      storeDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  final container = ProviderContainer(
    overrides: [
      currentVaultProvider.overrideWith((_) => vault),
      vaultDbProvider.overrideWithValue(null),
      memexCliProvider.overrideWithValue(cli),
      serverFeaturesProvider.overrideWithValue(
        vault is HostedVaultRef ? features : const <String>{},
      ),
      vaultAccessProvider.overrideWith(
        (ref) => noAccess
            ? null
            : LocalVaultAccess(
                vaultPath: '/vaults/My Vault',
                cli: noCli ? null : cli,
                canvas: live,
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
        if (tabs.isNotEmpty) n.setActive(0);
        return n;
      }),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: _wi370App(railAlignment),
    ),
  );
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
  recorder.navigated.clear();
  recorder.followed.clear();
  return Wi370Rig._(tester, container, live, recorder);
}

/// Drives and reads the WI #370 rail.
class Wi370Rig {
  Wi370Rig._(this.tester, this.container, this.canvas, this.tabs);

  final WidgetTester tester;
  final ProviderContainer container;
  final Wi370Canvas canvas;

  /// Every target that reached `follow` / `navigate` after the first frames.
  final TabsRecorder tabs;

  int get revision => container.read(vaultRevisionProvider);
  TabsState get tabsState => container.read(tabsProvider);
  List<WorkspaceTab> get openTabs => tabsState.tabs;

  /// The host context the action tests pass (reaches the ScaffoldMessenger).
  BuildContext get hostContext => tester.element(find.byKey(wi370HostKey));

  /// The [CanvasRow] the rail shows for [id] right now.
  CanvasRow row(String id) => tester
      .widget<CanvasesRail>(find.byType(CanvasesRail))
      .canvases
      .firstWhere((c) => c.canvasId == id);

  Finder rowFinder(String id) => find.byKey(Key('canvas-row-$id'));
  Finder get rail => find.byKey(const Key('canvases-rail'));

  Finder get menu => find.byKey(const Key('canvas-row-menu'));
  Finder get menuRename => find.byKey(const Key('canvas-row-menu-rename'));
  Finder get menuDelete => find.byKey(const Key('canvas-row-menu-delete'));

  Finder get renameDialog => find.byKey(const Key('canvas-rename-dialog'));
  Finder get renameField => find.byKey(const Key('canvas-rename-field'));
  Finder get renameError => find.byKey(const Key('canvas-rename-error'));
  Finder get renameCancel => find.byKey(const Key('canvas-rename-cancel'));
  Finder get renameConfirm => find.byKey(const Key('canvas-rename-confirm'));

  Finder get deleteDialog => find.byKey(const Key('canvas-delete-dialog'));
  Finder get deleteCancel => find.byKey(const Key('canvas-delete-cancel'));
  Finder get deleteConfirm => find.byKey(const Key('canvas-delete-confirm'));

  Finder get snackBar => find.byType(SnackBar);

  /// Every text drawn under [finder] (Text and RichText), joined by spaces
  /// with runs of white space collapsed.
  String textUnder(Finder finder) {
    final parts = <String>[];
    for (final e
        in find
            .descendant(of: finder, matching: find.byType(RichText))
            .evaluate()) {
      parts.add((e.widget as RichText).text.toPlainText());
    }
    return parts.join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// The text of the snackbar on screen, or null.
  String? get snackText =>
      snackBar.evaluate().isEmpty ? null : textUnder(snackBar.first);

  /// The rename field's editing controller.
  TextEditingController get fieldController => tester
      .widget<EditableText>(
        find.descendant(of: renameField, matching: find.byType(EditableText)),
      )
      .controller;

  /// Lets async writes, the re-read and dialog/menu transitions land.
  Future<void> land() async {
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// The point the tests right-click on [id]'s row: 60 px in from its left
  /// edge, half way down (clear of the title's end and the count).
  Offset rowPoint(String id) {
    final r = tester.getRect(rowFinder(id));
    return Offset(r.left + 60, r.center.dy);
  }

  /// A secondary (right) mouse click at [at] (default [rowPoint] of [id]).
  Future<void> rightClick(String id, {Offset? at}) async {
    await tester.tapAt(
      at ?? rowPoint(id),
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await land();
  }

  /// A primary mouse click at [at] (default the centre of [id]'s row).
  Future<void> leftClick(String id, {Offset? at}) async {
    await tester.tapAt(
      at ?? tester.getCenter(rowFinder(id)),
      kind: PointerDeviceKind.mouse,
    );
    await land();
    // Past the double-tap timeout so the next click is a fresh gesture.
    await tester.pump(const Duration(milliseconds: 350));
  }

  Future<void> tapKey(Finder f) async {
    await tester.tap(f, kind: PointerDeviceKind.mouse);
    await land();
  }

  /// Right-clicks [id]'s row and picks `Rename…`.
  Future<void> openRename(String id) async {
    await rightClick(id);
    expect(menuRename, findsOneWidget, reason: 'the row menu shows Rename…');
    await tapKey(menuRename);
  }

  /// Right-clicks [id]'s row and picks `Delete…`.
  Future<void> openDelete(String id) async {
    await rightClick(id);
    expect(menuDelete, findsOneWidget, reason: 'the row menu shows Delete…');
    await tapKey(menuDelete);
  }

  /// Replaces the rename field's text with [text] (as typing does).
  Future<void> type(String text) async {
    await tester.enterText(renameField, text);
    await tester.pump();
  }

  /// Presses [key] (macOS key events), then lets everything land.
  Future<void> press(LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key, platform: 'macos');
    await land();
  }

  Future<void> enter() => press(LogicalKeyboardKey.enter);
  Future<void> escape() => press(LogicalKeyboardKey.escape);

  /// ⌘⌫ (Cmd held around Backspace), then lets everything land.
  Future<void> cmdBackspace() async {
    await tester.sendKeyDownEvent(
      LogicalKeyboardKey.metaLeft,
      platform: 'macos',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace, platform: 'macos');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft, platform: 'macos');
    await land();
  }

  /// Whether keyboard focus is on [target] or inside it.
  bool focusIsOn(Finder target) {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    final element = tester.element(target);
    if (identical(ctx, element)) return true;
    var hit = false;
    ctx.visitAncestorElements((e) {
      hit = identical(e, element);
      return !hit;
    });
    return hit;
  }

  /// The row's BoxDecoration (the decoration under its `canvas-row-<id>`
  /// key).
  BoxDecoration rowDecoration(String id) {
    final w = tester.widget(rowFinder(id));
    if (w is Container && w.decoration is BoxDecoration) {
      return w.decoration! as BoxDecoration;
    }
    if (w is DecoratedBox && w.decoration is BoxDecoration) {
      return w.decoration as BoxDecoration;
    }
    final box = tester.widget<DecoratedBox>(
      find
          .descendant(of: rowFinder(id), matching: find.byType(DecoratedBox))
          .first,
    );
    return box.decoration as BoxDecoration;
  }

  /// Whether [d] draws a 1 px outline in [color], as a border or as a
  /// spread-1 shadow.
  static bool outlines(BoxDecoration d, Color color) {
    final border = d.border;
    if (border is Border &&
        border.top.color == color &&
        border.top.width == 1 &&
        border.left.color == color) {
      return true;
    }
    return (d.boxShadow ?? const <BoxShadow>[]).any(
      (s) => s.color == color && s.spreadRadius == 1,
    );
  }

  /// Ids of the rows the rail shows.
  List<String> get railIds => [
    for (final c
        in tester.widget<CanvasesRail>(find.byType(CanvasesRail)).canvases)
      c.canvasId,
  ];
}
