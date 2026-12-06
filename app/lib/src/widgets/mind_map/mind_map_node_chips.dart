// Links, Turn into note and the task box on the desktop Map view (Spec #349
// R44-R47, R54, R89; rulings D2, D13, D14, D15; board D3-10, D3-11, pack
// 362; WI #362): the layer A5's `mind_map_view.dart` mounts over the
// editing layer.
//
// - The press targets of what A3 paints in a card: the first link chip
//   (Key `mind-map-link-chip-<index key>`) and the task box (Key
//   `mind-map-task-box-<index key>`, 28 x 32 at the card's left edge). They
//   take a click (no select, no drag, D14): the chip opens the node's first
//   link, the box runs A2's `ToggleDone`. A right-click still reaches the
//   node menu, and the editing layer counts no click on them toward a
//   double-click ([mindMapNodeChipsTakePress]).
// - The chip's hover tooltip (Key `mind-map-link-tooltip`, D3-10).
// - The note picker of Link… and ⌘L ([MindMapLinkPicker]) and Turn into
//   note, handed to the editing layer through [mindMapLinkHooksProvider].

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../memex_cli.dart';
import '../../mind_map/mind_map_document.dart';
import '../../mind_map/mind_map_edits.dart';
import '../../mind_map/mind_map_layout.dart';
import '../../mind_map/mind_map_paint.dart';
import '../../state/clock.dart';
import '../../state/mind_map_controller.dart';
import '../../state/mind_map_links.dart';
import '../../state/mind_map_support.dart';
import '../../state/mind_map_view_providers.dart';
import '../../state/note_title_lookup.dart';
import '../../state/tabs_state.dart';
import '../../state/topic_actions.dart' show topicNoteBody;
import '../../state/vault_access_state.dart';
import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../vault_access/errors.dart';
import 'mind_map_key_map.dart';
import 'mind_map_link_picker.dart';

/// ⌘L for the map's key map (D13, TD13): the extension point's one entry.
const mindMapLinkShortcuts = <ShortcutActivator, Intent>{
  mindMapLinkActivator: MindMapKeyIntent(MindMapKeyAction.link),
};

/// How long the pointer rests on a link chip before its tooltip shows (pack
/// 362, lead default).
const kMindMapLinkTooltipDelay = Duration(milliseconds: 400);

/// The link tooltip's size (pack 362, D3-10).
const kMindMapLinkTooltipSize = Size(252, 53.88);

/// The task box's press target at 100% (pack 362: 28 x 32 at the card's
/// left edge).
const kMindMapTaskBoxPress = Size(28, 32);

/// The Link… / ⌘L and Turn into note handlers of the map of one note, set
/// by its [MindMapLinksLayer] while that is mounted. The editing layer reads
/// them when it acts: while none is set, its Link… and Turn into note stay
/// off.
class MindMapLinkHooks {
  void Function(List<int> path)? onLink;
  void Function(List<int> path)? onTurnIntoNote;
}

/// The [MindMapLinkHooks] of the map of note `noteId`.
final mindMapLinkHooksProvider = Provider.autoDispose
    .family<MindMapLinkHooks, String>((ref, noteId) => MindMapLinkHooks());

/// The press target of [card]'s first link chip in map coordinates, over
/// the chip A3 paints (unlifted, as the node boxes); null when the card
/// shows no chip.
Rect? mindMapLinkChipRect(
  MindMapNodeLayout card,
  MindMapMetrics metrics,
  MindMapMeasurer measurer,
) {
  final node = card.node;
  if (card.role == MindMapRole.central || node.links.isEmpty) return null;
  if (mindMapIsEmpty(node)) return null;
  var x = card.rect.left + metrics.of(card.role).padX;
  if (node.task != MindMapTask.none) {
    x += metrics.taskIconSize + metrics.taskGap;
  }
  for (final run in node.displayRuns) {
    final width = measurer.measure(run.text, card.role).width;
    if (run.kind == MindMapRunKind.link) {
      return Rect.fromLTWH(
        x,
        card.rect.center.dy - metrics.chipHeight / 2,
        metrics.chipWidth(width),
        metrics.chipHeight,
      );
    }
    x += width;
  }
  return null;
}

/// The press target of [card]'s task box in map coordinates
/// ([kMindMapTaskBoxPress] at the card's left edge, centred on it); null
/// when the card has no task box.
Rect? mindMapTaskBoxRect(MindMapNodeLayout card) {
  if (card.role == MindMapRole.central) return null;
  if (card.node.task == MindMapTask.none) return null;
  return Rect.fromLTWH(
    card.rect.left,
    card.rect.center.dy - kMindMapTaskBoxPress.height / 2,
    kMindMapTaskBoxPress.width,
    kMindMapTaskBoxPress.height,
  );
}

/// Whether a press at map point [point] in [card] lands on its link chip
/// or task box, which take it (D14).
bool mindMapNodeChipsTakePress(
  MindMapNodeLayout card,
  Offset point,
  MindMapMetrics metrics,
  MindMapMeasurer measurer,
) =>
    (mindMapTaskBoxRect(card)?.contains(point) ?? false) ||
    (mindMapLinkChipRect(card, metrics, measurer)?.contains(point) ?? false);

/// A8's layer of the Map view of note [noteId]: [layout] as drawn under
/// [viewport]; [focusNode] is the view's focus node (the map's keys).
class MindMapLinksLayer extends ConsumerStatefulWidget {
  const MindMapLinksLayer({
    super.key,
    required this.noteId,
    required this.layout,
    required this.viewport,
    required this.focusNode,
  });

  final String noteId;
  final MindMapLayout layout;
  final MindMapViewport viewport;
  final FocusNode focusNode;

  @override
  ConsumerState<MindMapLinksLayer> createState() => _MindMapLinksLayerState();
}

class _MindMapLinksLayerState extends ConsumerState<MindMapLinksLayer> {
  MindMapMeasurer? _measurer;
  MindMapLinkHooks? _hooks;

  /// The chip the pointer rests on, and the one whose tooltip shows.
  String? _hovered;
  String? _tip;
  Timer? _tipTimer;

  /// The picker: the node it links, by node-text path.
  final _picker = OverlayPortalController();
  List<String>? _pickerNode;
  String _pickerQuery = '';
  int _pickerSession = 0;

  /// A create (Turn into note, the picker's create row) is on its way.
  bool _creating = false;

  String get _noteId => widget.noteId;
  MindMapController get _map =>
      ref.read(mindMapControllerProvider(_noteId).notifier);
  MindMapControllerState get _ms =>
      ref.read(mindMapControllerProvider(_noteId));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _measurer = mindMapTextMeasurer(
      widget.layout.metrics,
      textScaler: MediaQuery.textScalerOf(context),
    );
  }

  @override
  void dispose() {
    _tipTimer?.cancel();
    final hooks = _hooks;
    if (hooks != null) {
      if (hooks.onLink == _openPicker) hooks.onLink = null;
      if (hooks.onTurnIntoNote == _turnIntoNote) hooks.onTurnIntoNote = null;
    }
    super.dispose();
  }

  // ------------------------------------------------------------- helpers

  static String _key(List<int> path) => path.isEmpty ? 'c' : path.join('.');

  static MindMapNode? _nodeAt(MindMapDocument doc, List<int> path) {
    var node = doc.central;
    for (final i in path) {
      if (i < 0 || i >= node.children.length) return null;
      node = node.children[i];
    }
    return node;
  }

  bool get _canWrite => ref.read(vaultAccessProvider)?.canWrite == true;

  void _focusMap() => widget.focusNode.requestFocus();

  /// Shows [message] in an error snackbar over the map.
  static void _snack(ScaffoldMessengerState? messenger, String message) =>
      messenger?.showSnackBar(SnackBar(content: Text(message)));

  // ------------------------------------------------------------ task box

  /// One click on [node]'s task box (R47): A2's `ToggleDone`, one undo step
  /// and one save. The box takes the press: the selection stays as it was.
  void _toggle(MindMapNode node) {
    final map = _map;
    final before = _ms.selection;
    map.run(ToggleDone(node.indexPath));
    final after = _ms.selection;
    if (before == null) {
      if (after != null) map.clearSelection();
    } else if (after == null || !listEquals(before, after)) {
      map.select(before);
    }
    _focusMap();
  }

  // ----------------------------------------------------------- link chip

  /// A click on [node]'s link chip (R45): opens its first link through Tab
  /// history (a ⌘-click in a new tab). A title with no note does nothing.
  void _open(MindMapNode node) {
    _hideTip();
    final title = node.links.first;
    final id = ref.read(noteTitleResolverProvider).lookup.ids?[title];
    if (id == null) return;
    final before = ref.read(tabsProvider);
    ref.read(tabsProvider.notifier).follow(NoteTab(id));
    final after = ref.read(tabsProvider);
    // Same tab: the note now shows where the map was and every other tab
    // is as it was (a new tab at the tab cap moves them), and the map did
    // not link to itself.
    final sameTab =
        id != _noteId &&
        after.activeIndex == before.activeIndex &&
        after.tabs.length == before.tabs.length &&
        after.activeNoteId == id &&
        _othersKept(before, after);
    if (!sameTab) return;
    ref
        .read(mindMapBackLinkProvider.notifier)
        .openedFromMap(mapId: _noteId, noteId: id, mapTitle: _ms.doc.title);
  }

  /// Whether every tab but the active one is the same in [before] and
  /// [after].
  static bool _othersKept(TabsState before, TabsState after) {
    for (var i = 0; i < after.tabs.length; i++) {
      if (i == after.activeIndex) continue;
      if (after.tabs[i] != before.tabs[i]) return false;
    }
    return true;
  }

  void _hover(String key, bool on) {
    if (on) {
      _hovered = key;
      _tipTimer?.cancel();
      _tipTimer = ref.read(clockProvider).after(kMindMapLinkTooltipDelay, () {
        if (mounted && _hovered == key) setState(() => _tip = key);
      });
      return;
    }
    if (_hovered == key) _hovered = null;
    if (_tip == key || _hovered == null) _hideTip();
  }

  void _hideTip() {
    _tipTimer?.cancel();
    _tipTimer = null;
    if (_tip != null && mounted) setState(() => _tip = null);
  }

  // -------------------------------------------------------------- picker

  /// Link… and ⌘L on node [path] (R44): the note picker, prefilled with the
  /// node text. Not on the central node (R14), on a read-only vault, or on
  /// text holding `[` or `]` (A2's Link does nothing there).
  void _openPicker(List<int> path) {
    if (path.isEmpty || !_canWrite) return;
    final node = _nodeAt(_ms.doc, path);
    if (node == null) return;
    if (node.text.contains('[') || node.text.contains(']')) return;
    final open = _pickerNode;
    if (open != null && _picker.isShowing && listEquals(open, node.textPath)) {
      return;
    }
    setState(() {
      _pickerNode = node.textPath;
      _pickerQuery = node.text;
      _pickerSession++;
    });
    _picker.show();
  }

  void _closePicker() {
    if (_picker.isShowing) _picker.hide();
    if (mounted) setState(() => _pickerNode = null);
    _focusMap();
  }

  /// The index path the picker's node has now, or null when it is gone.
  List<int>? _pickerPath() {
    final node = _pickerNode;
    if (node == null) return null;
    return _ms.doc.nodeAtTextPath(node)?.indexPath;
  }

  /// Note [title] was chosen: A2's `Link` on the picker's node, one undo
  /// step and one save.
  void _link(String title) {
    final path = _pickerPath();
    _closePicker();
    if (path == null || path.isEmpty) return;
    _map.run(Link(path, title));
  }

  /// The picker's create row: makes note [title] as the `[[` list's create
  /// does, then links it.
  Future<void> _createAndLink(String title) async {
    final node = _pickerNode;
    _closePicker();
    final access = ref.read(vaultAccessProvider);
    if (_creating || node == null || !mindMapLinkableTitle(title)) return;
    // As every map write: no note on a read-only or mind-map-less vault.
    if (access == null ||
        !access.canWrite ||
        !ref.read(mindMapSupportProvider)) {
      return;
    }
    _creating = true;
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final noteId = _noteId;
    final map = _map;
    try {
      final id = await guardVaultWriteTo(
        messenger,
        () =>
            access.notes.addNote(title: title, contentMd: topicNoteBody(title)),
      );
      if (id == null) return;
      container.read(vaultRevisionProvider.notifier).state++;
      if (!map.mounted) return;
      final path = container
          .read(mindMapControllerProvider(noteId))
          .doc
          .nodeAtTextPath(node)
          ?.indexPath;
      if (path == null || path.isEmpty) return;
      map.run(Link(path, title));
    } on MemexException catch (e) {
      _snack(messenger, mindMapCreateErrorText(e, title));
    } finally {
      _creating = false;
    }
  }

  Widget _pickerOverlay(BuildContext context) {
    final path = _pickerPath();
    final card = path == null ? null : widget.layout.nodes[_key(path)];
    final box = this.context.findRenderObject();
    if (card == null || box is! RenderBox || !box.hasSize) {
      return const SizedBox.shrink();
    }
    final anchor = box.localToGlobal(
      widget.viewport.toView(card.rect).bottomLeft,
    );
    return MindMapLinkPicker(
      key: ValueKey(_pickerSession),
      anchor: anchor,
      initialQuery: _pickerQuery,
      onChoose: (note) => _link(note.title),
      onCreate: (title) => unawaited(_createAndLink(title)),
      onClose: _closePicker,
    );
  }

  // ------------------------------------------------------ Turn into note

  /// Turn into note on node [path] (R46, D15): creates the note (the node
  /// text as its title, A2's `turnIntoNoteBody` as its body, no role), then
  /// runs A2's `TurnIntoNote`: one undo step for the map, which leaves the
  /// note. A refused create shows an error snackbar and changes nothing; an
  /// unreachable vault shows `guardVaultWrite`'s. A second press while one
  /// is on its way does nothing.
  void _turnIntoNote(List<int> path) {
    if (_creating || path.isEmpty) return;
    final doc = _ms.doc;
    final node = _nodeAt(doc, path);
    if (node == null || node.links.isNotEmpty) return;
    // No note for text its link would not reach (blank, `[ ] | ~`).
    if (!mindMapLinkableTitle(node.text)) return;
    final access = ref.read(vaultAccessProvider);
    if (access == null ||
        !access.canWrite ||
        !ref.read(mindMapSupportProvider)) {
      // The controller refuses it as every map write (R54, R55).
      _map.run(TurnIntoNote(path, node.text));
      return;
    }
    _creating = true;
    unawaited(_create(doc, node));
  }

  Future<void> _create(MindMapDocument doc, MindMapNode node) async {
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final noteId = _noteId;
    final map = _map;
    final title = node.text;
    try {
      final access = container.read(vaultAccessProvider)!;
      final id = await guardVaultWriteTo(
        messenger,
        () => createNoteFromMindMapNode(access.notes, doc, node.indexPath),
      );
      if (id == null) return;
      container.read(vaultRevisionProvider.notifier).state++;
      if (!map.mounted) return;
      // The node may have moved while the note was made.
      final path = container
          .read(mindMapControllerProvider(noteId))
          .doc
          .nodeAtTextPath(node.textPath)
          ?.indexPath;
      if (path == null || path.isEmpty) return;
      map.run(TurnIntoNote(path, title));
    } on MemexException catch (e) {
      _snack(messenger, mindMapCreateErrorText(e, title));
    } finally {
      _creating = false;
    }
  }

  // --------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final ms = ref.watch(mindMapControllerProvider(_noteId));
    // Keeps the titles lookup the chips open through loaded.
    ref.watch(noteTitleResolverProvider);
    final hooks = ref.watch(mindMapLinkHooksProvider(_noteId));
    hooks
      ..onLink = _openPicker
      ..onTurnIntoNote = _turnIntoNote;
    _hooks = hooks;

    final layout = widget.layout;
    final vp = widget.viewport;
    final measurer = _measurer;
    final editing = ms.editing == null ? null : _key(ms.editing!.path);
    final children = <Widget>[];
    MindMapNodeLayout? tipCard;
    for (final card in layout.nodes.values) {
      if (card.key == editing) continue;
      final box = mindMapTaskBoxRect(card);
      if (box != null) {
        children.add(
          Positioned.fromRect(
            rect: vp.toView(box),
            child: _TaskBox(
              key: Key('mind-map-task-box-${card.key}'),
              done: card.node.task == MindMapTask.done,
              label: card.node.text,
              onToggle: () => _toggle(card.node),
            ),
          ),
        );
      }
      final chip = measurer == null
          ? null
          : mindMapLinkChipRect(card, layout.metrics, measurer);
      if (chip != null) {
        final key = card.key;
        children.add(
          Positioned.fromRect(
            rect: vp.toView(chip),
            child: _LinkChip(
              key: Key('mind-map-link-chip-$key'),
              title: card.node.links.first,
              onOpen: () => _open(card.node),
              onHover: (on) => _hover(key, on),
            ),
          ),
        );
        if (_tip == key) tipCard = card;
      }
    }
    final tip = tipCard;
    return Positioned.fill(
      child: OverlayPortal(
        controller: _picker,
        overlayChildBuilder: _pickerOverlay,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final size = constraints.biggest;
            return Stack(
              children: [...children, if (tip != null) _tooltip(tip, vp, size)],
            );
          },
        ),
      ),
    );
  }

  /// The tooltip 14 px under the card at the map's zoom (board D3-10 draws
  /// it 12 px under at 86%), left-aligned to it and kept 8 px inside the map
  /// area (pack 362).
  Widget _tooltip(MindMapNodeLayout card, MindMapViewport vp, Size area) {
    final rect = vp.toView(card.rect);
    final left = math.max(
      8.0,
      math.min(rect.left, area.width - 8 - kMindMapLinkTooltipSize.width),
    );
    return Positioned(
      left: left,
      top: rect.bottom + 14 * vp.zoom,
      child: IgnorePointer(
        child: MindMapLinkTooltip(title: card.node.links.first),
      ),
    );
  }
}

/// The task box's press target: one click (or a screen reader's tap)
/// toggles it; its semantics read checked or not (R89).
class _TaskBox extends StatelessWidget {
  const _TaskBox({
    super.key,
    required this.done,
    required this.label,
    required this.onToggle,
  });

  final bool done;
  final String label;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    checked: done,
    label: done ? '$label, task, done' : '$label, task, not done',
    onTap: onToggle,
    child: MouseRegion(
      opaque: false,
      hitTestBehavior: HitTestBehavior.translucent,
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        excludeFromSemantics: true,
        onTap: onToggle,
        child: const SizedBox.expand(),
      ),
    ),
  );
}

/// The link chip's press target: a click opens [title]; resting on it
/// shows the tooltip ([onHover]).
class _LinkChip extends StatelessWidget {
  const _LinkChip({
    super.key,
    required this.title,
    required this.onOpen,
    required this.onHover,
  });

  final String title;
  final VoidCallback onOpen;
  final ValueChanged<bool> onHover;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    label: 'Open “$title”',
    onTap: onOpen,
    child: MouseRegion(
      opaque: false,
      hitTestBehavior: HitTestBehavior.translucent,
      cursor: SystemMouseCursors.click,
      onEnter: (_) => onHover(true),
      onExit: (_) => onHover(false),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        excludeFromSemantics: true,
        onTap: onOpen,
        child: const SizedBox.expand(),
      ),
    ),
  );
}

/// The link chip's tooltip (D3-10, Key `mind-map-link-tooltip`): `Open
/// “<title>”` `click`, then `In a new tab` `⌘-click`.
class MindMapLinkTooltip extends StatelessWidget {
  const MindMapLinkTooltip({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final label = OmType.sans(size: 12, color: OmColors.fg0, height: 1.2);
    final key = OmType.mono(size: 11, color: OmColors.fg2, height: 1.2);
    Widget row(String text, String hint) => Row(
      children: [
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: label,
          ),
        ),
        const SizedBox(width: 6),
        Text(hint, style: key),
      ],
    );
    return Container(
      key: const Key('mind-map-link-tooltip'),
      width: kMindMapLinkTooltipSize.width,
      height: kMindMapLinkTooltipSize.height,
      decoration: BoxDecoration(
        color: OmColors.surface4,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: OmColors.line2),
        boxShadow: const [
          BoxShadow(
            color: OmColors.toastShadow,
            offset: Offset(0, 8),
            blurRadius: 20,
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned(
            left: 11,
            right: 11,
            top: 10,
            child: row('Open “$title”', 'click'),
          ),
          Positioned(
            left: 11,
            right: 11,
            top: 28,
            child: row('In a new tab', '⌘-click'),
          ),
        ],
      ),
    );
  }
}
