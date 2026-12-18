// The phone map's node ⋯ menu and map ⋯ menu (WI #374, Spec #349 R24, R43,
// R46-R48, R54, R58, R63, R66, R67, L28; boards P3, P8, pack 374). They fill
// #372's menu slot ([showMobileMapMenus]): the selection sheet's `⋯` opens
// the node menu (Key `mobile-map-node-menu`), the nav bar's `mobile-map-more`
// the map menu (Key `mobile-map-menu`).
//
// Rows run A2's commands through A4's controller (D2, D11) and call the
// entry points of the features they open: Move… (`mobile_map_move.dart`),
// Link… (`mobile_map_link_picker.dart`), A8's Turn into note create (D15),
// #376's Find, #377's export and the note's delete confirm (D16).
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../memex_cli.dart';
import '../../mind_map/mind_map_document.dart';
import '../../mind_map/mind_map_edits.dart';
import '../../state/mind_map_controller.dart';
import '../../state/mind_map_export.dart';
import '../../state/mind_map_find_state.dart';
import '../../state/mind_map_links.dart';
import '../../state/mind_map_support.dart';
import '../../state/mind_map_view_providers.dart';
import '../../state/mobile/note_actions_state.dart';
import '../../state/vault_access_state.dart';
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../vault_access/errors.dart';
import '../../widgets/mind_map/mind_map_glyph.dart';
import '../connect/connect_flow.dart' show mobileNavigatorKeyProvider;
import '../editor/mobile_editor.dart' show mobileEditorReadOnlyProvider;
import '../note/note_actions.dart'
    show confirmMobileDelete, showMobileWriteError;
import '../note/note_screen.dart' show MobileNoteController;
import 'mobile_map_link_picker.dart';
import 'mobile_map_move.dart';
import 'mobile_map_snackbar.dart';

/// The scrims (pack 374): the node menu and Move… sheets (45 %), the map
/// menu (35 %).
const _sheetScrim = Color(0x73000000);
const _menuScrim = Color(0x59000000);

/// How long a menu fades in or out; none under Reduce Motion (D18).
const _menuFade = Duration(milliseconds: 150);

/// The map notes whose menu shows, per provider container: a second open
/// in the same frame does nothing.
final _menusOpenProvider = Provider<Set<String>>((ref) => <String>{});

/// The map notes whose Turn into note create is on its way, per provider
/// container: a second press does nothing.
final _turningProvider = Provider<Set<String>>((ref) => <String>{});

/// The menu slot (#372's `mobileMapMenuSlotProvider`): the node menu of
/// node [path] of map note [noteId], or its map menu when [path] is null.
void showMobileMapMenus(BuildContext context, String noteId, List<int>? path) {
  if (path == null) {
    unawaited(showMobileMapMenu(context, noteId));
  } else {
    unawaited(showMobileNodeMenu(context, noteId, path));
  }
}

bool _reducedMotion(BuildContext context) =>
    MediaQuery.reduceMotionOf(context) ||
    MediaQuery.disableAnimationsOf(context);

/// Shows a bottom sheet route (the node menu, Move…) over [context]'s app
/// behind the 45 % scrim; a tap on the scrim closes it with null.
Future<T?> showMobileMapSheetRoute<T>(
  BuildContext context,
  WidgetBuilder builder,
) => showGeneralDialog<T>(
  context: context,
  barrierDismissible: true,
  barrierLabel: 'Close menu',
  barrierColor: _sheetScrim,
  transitionDuration: _reducedMotion(context) ? Duration.zero : _menuFade,
  pageBuilder: (context, _, _) => Material(
    type: MaterialType.transparency,
    child: Align(alignment: Alignment.bottomCenter, child: builder(context)),
  ),
  transitionBuilder: (_, animation, _, child) =>
      FadeTransition(opacity: animation, child: child),
);

/// Runs [open] unless a menu of [noteId] already shows in [container].
Future<T?> _once<T>(
  ProviderContainer container,
  String noteId,
  Future<T?> Function() open,
) async {
  final menus = container.read(_menusOpenProvider);
  if (!menus.add(noteId)) return null;
  try {
    return await open();
  } finally {
    menus.remove(noteId);
  }
}

// ---------------------------------------------------------------- node menu

/// What the node menu closed with.
enum _NodeChoice { move, task, link, turn, undo, redo, delete }

/// Shows node [path]'s menu over [context] (board P3), then does what was
/// chosen.
Future<void> showMobileNodeMenu(
  BuildContext context,
  String noteId,
  List<int> path,
) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final choice = await _once(
    container,
    noteId,
    () => showMobileMapSheetRoute<_NodeChoice>(
      context,
      (_) => _NodeMenu(noteId: noteId, path: path),
    ),
  );
  if (choice == null || !context.mounted) return;
  final map = container.read(mindMapControllerProvider(noteId).notifier);
  switch (choice) {
    case _NodeChoice.move:
      await showMobileMapMove(context, noteId, path);
    case _NodeChoice.task:
      map.run(ToggleTask(path));
    case _NodeChoice.link:
      await showMobileMapLinkPicker(context, noteId, path);
    case _NodeChoice.turn:
      await mobileMapTurnIntoNote(context, noteId, path);
    case _NodeChoice.undo:
      map.undo();
    case _NodeChoice.redo:
      container.read(mobileMapSnackbarProvider(noteId).notifier).redo();
    case _NodeChoice.delete:
      // The node and its descendants go (R66); the parent is selected.
      final before = container.read(mindMapControllerProvider(noteId)).doc;
      map.run(Delete(path));
      final after = container.read(mindMapControllerProvider(noteId)).doc;
      if (!identical(before, after) && path.isNotEmpty) {
        map.select(path.sublist(0, path.length - 1));
      }
  }
}

/// The node menu (pack 374 P3): the node's branch dot, name and
/// `in <parent>`, then Move… Task Link… Turn into note | Undo Redo | Delete.
class _NodeMenu extends ConsumerStatefulWidget {
  const _NodeMenu({required this.noteId, required this.path});

  final String noteId;
  final List<int> path;

  @override
  ConsumerState<_NodeMenu> createState() => _NodeMenuState();
}

class _NodeMenuState extends ConsumerState<_NodeMenu> {
  /// Set by the first choice: a second one in the same frame does nothing.
  bool _chosen = false;

  void _choose(_NodeChoice choice) {
    if (_chosen) return;
    _chosen = true;
    Navigator.of(context).pop(choice);
  }

  @override
  Widget build(BuildContext context) {
    final ms = ref.watch(mindMapControllerProvider(widget.noteId));
    final readOnly = ref.watch(mobileEditorReadOnlyProvider(widget.noteId));
    final blocked = ref.watch(mobileWritesBlockedProvider);
    final path = widget.path;
    final node = mobileMapNodeAt(ms.doc, path);
    if (node == null) return const SizedBox.shrink();
    final central = path.isEmpty;
    final parent = central
        ? null
        : mobileMapNodeAt(ms.doc, path.sublist(0, path.length - 1));
    final card = mobileMapPlainLayout(
      ms.doc,
      ms.viewState,
    ).nodes[central ? 'c' : path.join('.')];
    final colorIndex = card?.colorIndex ?? -1;
    final edits = !central && !readOnly;
    final text = node.text;
    final more = mobileMapDescendantsText(mobileMapDescendants(node));
    return MobileMapMenuSheet(
      key: const Key('mobile-map-node-menu'),
      headerHeight: 62,
      header: Stack(
        children: [
          Positioned(
            left: 16,
            top: 34,
            child: Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: colorIndex < 0
                    ? OmColors.fg0
                    : OmColors.branchHues[colorIndex %
                          OmColors.branchHues.length],
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Positioned(
            left: 32,
            right: 16,
            top: 28,
            child: MobileMapTextPair(
              first: mobileMapNodeName(node),
              firstStyle: OmType.sans(
                size: 15,
                height: 1.2,
                weight: FontWeight.w600,
              ),
              second: parent == null
                  ? 'central idea'
                  : 'in ${mobileMapNodeName(parent)}',
              secondStyle: OmType.sans(
                size: 13,
                height: 1.2,
                color: OmColors.fg2,
              ),
              gap: 10,
            ),
          ),
        ],
      ),
      groups: [
        [
          MobileMapMenuRow(
            rowKey: const Key('mobile-map-node-move'),
            icon: LucideIcons.move,
            label: 'Move…',
            detail: central ? 'central idea' : null,
            chevron: true,
            enabled: edits,
            onTap: () => _choose(_NodeChoice.move),
          ),
          MobileMapMenuRow(
            rowKey: const Key('mobile-map-node-task'),
            icon: LucideIcons.square,
            label: node.task == MindMapTask.none ? 'Task' : 'Remove task',
            enabled: edits,
            onTap: () => _choose(_NodeChoice.task),
          ),
          MobileMapMenuRow(
            rowKey: const Key('mobile-map-node-link'),
            icon: LucideIcons.link,
            label: 'Link…',
            enabled: edits && mobileMapCanLink(node),
            onTap: () => _choose(_NodeChoice.link),
          ),
          MobileMapMenuRow(
            rowKey: const Key('mobile-map-node-turn'),
            icon: LucideIcons.filePlus,
            label: 'Turn into note',
            detail: central ? null : blocked,
            enabled:
                edits &&
                blocked == null &&
                node.links.isEmpty &&
                mindMapLinkableTitle(text),
            onTap: () => _choose(_NodeChoice.turn),
          ),
        ],
        [
          MobileMapMenuRow(
            rowKey: const Key('mobile-map-node-undo'),
            icon: LucideIcons.undo2,
            label: 'Undo',
            detail: ms.undoLabel,
            enabled: ms.canUndo && !readOnly,
            onTap: () => _choose(_NodeChoice.undo),
          ),
          MobileMapMenuRow(
            rowKey: const Key('mobile-map-node-redo'),
            icon: LucideIcons.redo2,
            label: 'Redo',
            detail: ms.redoLabel,
            enabled: ms.canRedo && !readOnly,
            onTap: () => _choose(_NodeChoice.redo),
          ),
        ],
        [
          MobileMapMenuRow(
            rowKey: const Key('mobile-map-node-delete'),
            icon: LucideIcons.trash,
            label: 'Delete',
            detail: central ? 'central idea' : (more.isEmpty ? null : more),
            destructive: true,
            enabled: edits,
            onTap: () => _choose(_NodeChoice.delete),
          ),
        ],
      ],
    );
  }
}

// ----------------------------------------------------------- Turn into note

/// The unreachable server's message (A8's `guardVaultWrite` copy, L17).
String _unreachableText(VaultUnreachableException e) => e.mayHaveCommitted
    ? "couldn't confirm with ${e.serverName} — check before trying again"
    : "couldn't reach ${e.serverName}. try again.";

/// Turn into note on node [path] of map note [noteId] (R46, D15): A8's
/// create (the node text as the title, A2's `turnIntoNoteBody` as the body,
/// no role), then A2's `TurnIntoNote` through A4's controller: one undo
/// step, whose undo leaves the note. A refused or unreachable create shows
/// its message in the write-error alert and changes nothing; on a vault
/// that cannot take the map's writes the controller refuses it (R54, R55).
/// A second press while one is on its way does nothing.
Future<void> mobileMapTurnIntoNote(
  BuildContext context,
  String noteId,
  List<int> path,
) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final turning = container.read(_turningProvider);
  if (path.isEmpty || turning.contains(noteId)) return;
  final map = container.read(mindMapControllerProvider(noteId).notifier);
  final doc = container.read(mindMapControllerProvider(noteId)).doc;
  final node = mobileMapNodeAt(doc, path);
  if (node == null ||
      node.links.isNotEmpty ||
      !mindMapLinkableTitle(node.text) ||
      container.read(mobileWritesBlockedProvider) != null) {
    return;
  }
  final title = node.text;
  final access = container.read(vaultAccessProvider);
  if (access == null ||
      !access.canWrite ||
      !container.read(mindMapSupportProvider)) {
    map.run(TurnIntoNote(path, title));
    return;
  }
  turning.add(noteId);
  String? error;
  try {
    await createNoteFromMindMapNode(access.notes, doc, path);
    container.read(vaultRevisionProvider.notifier).state++;
    if (!map.mounted) return;
    // The node may have moved while the note was made.
    final now = mobileMapRefind(
      container.read(mindMapControllerProvider(noteId)).doc,
      path,
      node.textPath,
    );
    if (now == null || now.isEmpty) return;
    map.run(TurnIntoNote(now, title));
  } on MemexException catch (e) {
    error = mindMapCreateErrorText(e, title);
  } on VaultUnreachableException catch (e) {
    error = _unreachableText(e);
  } finally {
    turning.remove(noteId);
  }
  if (error == null) return;
  final at = context.mounted
      ? context
      : container.read(mobileNavigatorKeyProvider).currentContext;
  if (at != null && at.mounted) await showMobileWriteError(at, error);
}

// ----------------------------------------------------------------- map menu

/// What the map menu closed with.
enum _MapChoice { undo, redo, find, text, fit, centre, png, pdf, delete }

/// The global rect of the widget with Key [key] at or under [context], else
/// of [context]'s own box.
Rect? _globalRect(BuildContext context, Key key) {
  Element? found;
  void visit(Element e) {
    if (found != null) return;
    if (e.widget.key == key) {
      found = e;
      return;
    }
    e.visitChildren(visit);
  }

  if (context.widget.key == key) {
    found = context as Element;
  } else {
    context.visitChildElements(visit);
  }
  final box = (found ?? context).findRenderObject();
  if (box is! RenderBox || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// Shows map note [noteId]'s map menu (board P8) under the nav bar's `⋯`
/// ([context] is the button's), then does what was chosen.
Future<void> showMobileMapMenu(BuildContext context, String noteId) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final anchor = _globalRect(context, const Key('mobile-map-more'));
  if (anchor == null) return;
  final choice = await _once(
    container,
    noteId,
    () => showGeneralDialog<_MapChoice>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close menu',
      barrierColor: _menuScrim,
      transitionDuration: _reducedMotion(context) ? Duration.zero : _menuFade,
      pageBuilder: (context, _, _) => Material(
        type: MaterialType.transparency,
        child: _MapMenu(noteId: noteId, anchor: anchor),
      ),
      transitionBuilder: (_, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
    ),
  );
  if (choice == null || !context.mounted) return;
  final map = container.read(mindMapControllerProvider(noteId).notifier);
  final viewport = container.read(mindMapViewportProvider(noteId).notifier);
  switch (choice) {
    case _MapChoice.undo:
      map.undo();
    case _MapChoice.redo:
      container.read(mobileMapSnackbarProvider(noteId).notifier).redo();
    case _MapChoice.find:
      container.read(mindMapFindStateProvider(noteId).notifier).open();
    case _MapChoice.text:
      MobileNoteController.liveOf(noteId)?.showMapText();
    case _MapChoice.fit:
      viewport.zoomToFit();
    case _MapChoice.centre:
      final selection = container
          .read(mindMapControllerProvider(noteId))
          .selection;
      if (selection != null) viewport.centreOn(selection);
    case _MapChoice.png || _MapChoice.pdf:
      final outcome = await exportMindMap(
        context,
        noteId: noteId,
        format: choice == _MapChoice.png
            ? MapExportFormat.png
            : MapExportFormat.pdf,
        origin: anchor,
      );
      // A cancelled share shows nothing; a failure names the file.
      if (outcome is MapExportFailed) {
        container
            .read(mobileMapSnackbarProvider(noteId).notifier)
            .show(mapExportFailureText(outcome));
      }
    case _MapChoice.delete:
      await confirmMobileDelete(context, noteId);
  }
}

/// The map menu (pack 374 P8): four 260 wide cards, 4 under the `⋯`
/// ([anchor]) and 10 from the screen's right edge, 6 apart. No `Edit` row
/// (L28).
class _MapMenu extends ConsumerStatefulWidget {
  const _MapMenu({required this.noteId, required this.anchor});

  final String noteId;
  final Rect anchor;

  @override
  ConsumerState<_MapMenu> createState() => _MapMenuState();
}

class _MapMenuState extends ConsumerState<_MapMenu> {
  /// Set by the first choice: a second one in the same frame does nothing.
  bool _chosen = false;

  /// Whether the cards are taller than the room under the `⋯` (landscape,
  /// large text): they then scroll, clipped to that room. Unclipped while
  /// they fit, so the cards' shadows show whole.
  bool _scrolls = false;

  bool _onMetrics(ScrollMetricsNotification n) {
    final scrolls = n.metrics.maxScrollExtent > 0;
    if (scrolls != _scrolls) setState(() => _scrolls = scrolls);
    return false;
  }

  void _choose(_MapChoice choice) {
    if (_chosen) return;
    _chosen = true;
    Navigator.of(context).pop(choice);
  }

  MobileMapMenuRow _row(
    String key,
    IconData icon,
    String label,
    _MapChoice choice, {
    String? detail,
    bool enabled = true,
    bool destructive = false,
  }) => MobileMapMenuRow(
    rowKey: Key(key),
    icon: icon,
    label: label,
    detail: detail,
    enabled: enabled,
    destructive: destructive,
    height: 46,
    onTap: () => _choose(choice),
  );

  @override
  Widget build(BuildContext context) {
    final ms = ref.watch(mindMapControllerProvider(widget.noteId));
    final readOnly = ref.watch(mobileEditorReadOnlyProvider(widget.noteId));
    final blocked = ref.watch(mobileWritesBlockedProvider);
    const gap = SizedBox(height: 6);
    final media = MediaQuery.of(context);
    final top = widget.anchor.bottom + 4;
    return Stack(
      children: [
        Positioned(
          key: const Key('mobile-map-menu'),
          top: top,
          right: 10,
          width: 260,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: math.max(
                0.0,
                media.size.height - top - media.padding.bottom - 10,
              ),
            ),
            child: NotificationListener<ScrollMetricsNotification>(
              onNotification: _onMetrics,
              child: SingleChildScrollView(
                clipBehavior: _scrolls ? Clip.hardEdge : Clip.none,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    MobileMapMenuCard(
                      shadow: true,
                      children: [
                        _row(
                          'mobile-map-menu-undo',
                          LucideIcons.undo2,
                          'Undo',
                          _MapChoice.undo,
                          detail: ms.undoLabel,
                          enabled: ms.canUndo && !readOnly,
                        ),
                        _row(
                          'mobile-map-menu-redo',
                          LucideIcons.redo2,
                          'Redo',
                          _MapChoice.redo,
                          detail: ms.redoLabel,
                          enabled: ms.canRedo && !readOnly,
                        ),
                      ],
                    ),
                    gap,
                    MobileMapMenuCard(
                      shadow: true,
                      children: [
                        _row(
                          'mobile-map-menu-find',
                          LucideIcons.search,
                          'Find in map',
                          _MapChoice.find,
                        ),
                        _row(
                          'mobile-map-menu-text',
                          LucideIcons.alignLeft,
                          'Edit as text',
                          _MapChoice.text,
                        ),
                        _row(
                          'mobile-map-menu-fit',
                          LucideIcons.fullscreen,
                          'Zoom to fit',
                          _MapChoice.fit,
                        ),
                        _row(
                          'mobile-map-menu-centre',
                          LucideIcons.square,
                          'Centre on selection',
                          _MapChoice.centre,
                          enabled: ms.selection != null,
                        ),
                      ],
                    ),
                    gap,
                    MobileMapMenuCard(
                      shadow: true,
                      children: [
                        _row(
                          'mobile-map-menu-png',
                          LucideIcons.image,
                          'Export as PNG',
                          _MapChoice.png,
                          detail: '2×',
                        ),
                        _row(
                          'mobile-map-menu-pdf',
                          LucideIcons.fileText,
                          'Export as PDF',
                          _MapChoice.pdf,
                          detail: '1 page',
                        ),
                      ],
                    ),
                    gap,
                    MobileMapMenuCard(
                      shadow: true,
                      children: [
                        _row(
                          'mobile-map-menu-delete',
                          LucideIcons.trash,
                          'Delete…',
                          _MapChoice.delete,
                          detail: blocked,
                          enabled: blocked == null && !readOnly,
                          destructive: true,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ------------------------------------------------------------------- chrome

/// A bottom sheet of menu cards (pack 374 P3, P3b): `surface3`, top r16,
/// a 1 `line3` top border and the 36×5 grabber 9 below its top, then
/// [header] ([headerHeight] high, its own coordinates from the sheet's top)
/// and one card per group of rows, 8 apart, 12 from the sides, above the
/// bottom safe area.
class MobileMapMenuSheet extends StatelessWidget {
  const MobileMapMenuSheet({
    super.key,
    required this.headerHeight,
    required this.header,
    required this.groups,
  });

  final double headerHeight;
  final Widget header;
  final List<List<Widget>> groups;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final bottom = media.padding.bottom;
    // The header's 15 px line (18 high) grows with the text scale.
    final grow = math.max(0.0, media.textScaler.scale(18) - 18);
    return Stack(
      children: [
        Positioned.fill(
          child: DecoratedBox(
            // The top border is `line3` over the sheet's fill.
            decoration: BoxDecoration(
              color: Color.alphaBlend(OmColors.line3, OmColors.surface3),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(16),
              ),
            ),
            child: const Padding(
              padding: EdgeInsets.only(top: 1),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: OmColors.surface3,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
                ),
              ),
            ),
          ),
        ),
        // Never taller than the screen below its safe area (landscape, large
        // text): the rows then scroll.
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: math.max(0.0, media.size.height - media.padding.top),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: headerHeight + grow,
                  child: Stack(
                    children: [
                      Positioned(
                        top: 9,
                        left: 0,
                        right: 0,
                        child: Center(
                          child: Container(
                            width: 36,
                            height: 5,
                            decoration: BoxDecoration(
                              color: OmColors.surface5,
                              borderRadius: BorderRadius.circular(2.5),
                            ),
                          ),
                        ),
                      ),
                      Positioned.fill(child: header),
                    ],
                  ),
                ),
                for (final (i, rows) in groups.indexed) ...[
                  if (i > 0) const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: MobileMapMenuCard(children: rows),
                  ),
                ],
                SizedBox(height: bottom),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// One card of menu rows (pack 374): `surface4`, a 1 `line2` ring, r12, a 1
/// px `line1` divider over each row but the first; with [shadow], the map
/// menu's `0 16 36` shadow.
class MobileMapMenuCard extends StatelessWidget {
  const MobileMapMenuCard({
    super.key,
    required this.children,
    this.shadow = false,
  });

  final List<Widget> children;
  final bool shadow;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: OmColors.surface4,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: OmColors.line2),
      boxShadow: shadow
          ? const [
              BoxShadow(
                color: OmColors.dialogShadow,
                offset: Offset(0, 16),
                blurRadius: 36,
              ),
            ]
          : null,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, row) in children.indexed)
          if (i == 0)
            row
          else
            Stack(
              children: [
                row,
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: 1,
                  child: ColoredBox(color: OmColors.line1),
                ),
              ],
            ),
      ],
    ),
  );
}

/// One menu row (pack 374): an 18 px glyph (`fg1`) and its [label] (Inter
/// Tight 16 `fg0`), then [detail] (13 `fg2`) right-aligned and, with
/// [chevron], a 16 px right chevron. Disabled: label and glyph `fg3`, the
/// detail (the reason) stays `fg2`, a tap does nothing. [destructive]: label
/// and glyph `danger`. One VoiceOver button (AC22), announced enabled or
/// disabled.
class MobileMapMenuRow extends StatelessWidget {
  const MobileMapMenuRow({
    super.key,
    required this.rowKey,
    required this.icon,
    required this.label,
    required this.onTap,
    this.detail,
    this.enabled = true,
    this.destructive = false,
    this.chevron = false,
    this.height = 48,
  });

  final Key rowKey;
  final IconData icon;
  final String label;
  final String? detail;
  final bool enabled;
  final bool destructive;
  final bool chevron;
  final double height;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ink = !enabled
        ? OmColors.fg3
        : destructive
        ? OmColors.danger
        : OmColors.fg0;
    final glyph = !enabled
        ? OmColors.fg3
        : destructive
        ? OmColors.danger
        : OmColors.fg1;
    final detail = this.detail;
    final VoidCallback? tap = enabled ? onTap : null;
    return Semantics(
      key: rowKey,
      container: true,
      button: true,
      enabled: enabled,
      label: label,
      hint: detail,
      excludeSemantics: true,
      onTap: tap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: tap,
        // At least [height]; taller when the text scale needs it.
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: height),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Row(
              children: [
                MindMapGlyph(icon, size: 18, color: glyph),
                const SizedBox(width: 12),
                Expanded(
                  child: MobileMapTextPair(
                    first: label,
                    firstStyle: OmType.sans(size: 16, height: 1.2, color: ink),
                    second: detail,
                    secondStyle: OmType.sans(
                      size: 13,
                      height: 1.2,
                      color: OmColors.fg2,
                    ),
                    gap: 12,
                    trailing: true,
                    baseline: false,
                  ),
                ),
                if (chevron) ...[
                  const SizedBox(width: 8),
                  const MindMapGlyph(
                    LucideIcons.chevronRight,
                    size: 16,
                    color: OmColors.fg2,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// [first] then [second] on one line: [first] at its
/// natural width up to the whole line, [second] in what is left after
/// [gap], each cut with an ellipsis; with [trailing], [second] ends at the
/// line's right end.
class MobileMapTextPair extends StatelessWidget {
  const MobileMapTextPair({
    super.key,
    required this.first,
    required this.firstStyle,
    required this.second,
    required this.secondStyle,
    required this.gap,
    this.trailing = false,
    this.baseline = true,
  });

  final String first;
  final TextStyle firstStyle;
  final String? second;
  final TextStyle secondStyle;
  final double gap;
  final bool trailing;

  /// The two texts share a baseline, else their centres.
  final bool baseline;

  /// The least width a trailing [second] keeps on the line before it goes
  /// on a line of its own.
  static const _minDetail = 96.0;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    double natural(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textScaler: scaler,
        maxLines: 1,
        textDirection: TextDirection.ltr,
      )..layout();
      final width = painter.width.ceilToDouble();
      painter.dispose();
      return width;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final line = constraints.maxWidth;
        final firstNatural = natural(first, firstStyle);
        final second = this.second;
        // A second text after a fixed gap (the header's `in <parent>`)
        // keeps that gap on the line, so the first text never takes it.
        final firstWidth = math.min(
          firstNatural,
          second != null && !trailing ? math.max(0.0, line - gap) : line,
        );
        final rest = math.max(0.0, line - firstWidth - gap);
        // With text larger than standard, a row's detail (a reason, a
        // step's name) goes under its label when the line would leave it
        // less than [_minDetail]; at the standard size it stays on the
        // label's line (pack 374).
        if (trailing &&
            second != null &&
            scaler.scale(firstStyle.fontSize ?? 16) >
                (firstStyle.fontSize ?? 16) &&
            rest < math.min(natural(second, secondStyle), _minDetail)) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                first,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: firstStyle,
              ),
              const SizedBox(height: 2),
              Text(
                second,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: secondStyle,
              ),
            ],
          );
        }
        return Row(
          crossAxisAlignment: baseline
              ? CrossAxisAlignment.baseline
              : CrossAxisAlignment.center,
          textBaseline: TextBaseline.alphabetic,
          children: [
            SizedBox(
              width: firstWidth,
              child: Text(
                first,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: firstStyle,
              ),
            ),
            if (second != null) ...[
              if (trailing) const Spacer() else SizedBox(width: gap),
              SizedBox(
                width: math.min(natural(second, secondStyle), rest),
                child: Text(
                  second,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  textAlign: trailing ? TextAlign.right : TextAlign.left,
                  style: secondStyle,
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
