// Editing a node on the phone map (WI #373, Spec #349 R7, R14, R26-R28,
// R44, R47, R53, R54, R61, R62; boards P4, P6, D3-02; rulings D14, D15,
// L-C3-2, L-C3-5): the edit slot (#372's `mobileMapEditSlotProvider`), the
// layer the map host mounts over its node boxes (Key `mind-map-edit-field`
// over the edited card, A6's `MindMapEditField`), the keyboard accessory bar
// (`Child`, `Sibling`, link, task, `Done`), the LINK TO NOTE panel and the
// inline title error chip (Key `mobile-map-title-error`).
//
// Nodes edit through A4's controller (`startEdit`, `updateEditText`,
// `endEdit`); the central node is the note title: its session is the
// controller's title session (`startTitleEdit`) and a changed title renames
// the note through `renameOpenNote` (D15), or creates a new map (#373's
// new-map screen, `mobile_new_map.dart`).
//
// The layer is also the map's `MindMapKeyTarget` for an iPad's keyboard
// (`mobile_map_keys.dart`).
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../db.dart' show NoteTitle;
import '../../memex_cli.dart' show MemexException;
import '../../mind_map/mind_map_document.dart';
import '../../mind_map/mind_map_edits.dart';
import '../../mind_map/mind_map_layout.dart';
import '../../state/mind_map_controller.dart';
import '../../state/mind_map_view_providers.dart';
import '../../state/mobile/mobile_map_chrome.dart';
import '../../state/mobile/mobile_selection.dart';
import '../../state/mobile/note_actions_state.dart';
import '../../state/new_mind_map.dart' show NewMindMapOutcome;
import '../../state/note_rename.dart';
import '../../state/note_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../vault_access/errors.dart' show VaultUnreachableException;
import '../../widgets/mind_map/mind_map_edit_field.dart';
import '../../widgets/mind_map/mind_map_glyph.dart';
import '../../widgets/mind_map/mind_map_key_map.dart';
import '../editor/link_suggestions.dart';
import '../editor/mobile_editor.dart' show mobileEditorReadOnlyProvider;
import 'mobile_map_keys.dart';
import 'mobile_map_slots.dart';
import 'mobile_new_map.dart';

/// The accessory bar's height (pack 373: y509-553).
const kMobileMapBarHeight = 44.0;

/// The new map's hint under its central card (P6), Key
/// `mobile-map-new-hint`.
const kMobileNewMapHint = 'Child starts the first branch';

/// How far under the new map's central card its hint sits (P6: y440, 113
/// under the card).
const _hintGap = 113.0;

/// The widest the title error chip grows (pack 373: the screen less 32).
const _chipMaxWidth = 358.0;

/// The accessory bar's largest text scale: its height stays 44.
const _barMaxTextScale = 1.5;

/// The least space between the task key and `Done` before the bar's keys
/// scale down to fit a narrow window.
const _barMinGap = 8.0;

/// Where the accessory bar's bottom sits above the map host's bottom in
/// [context]: on the soft keyboard, else on the home-indicator safe area.
double mobileMapEditBottom(BuildContext context) => math.max(
  MediaQuery.viewInsetsOf(context).bottom,
  MediaQuery.paddingOf(context).bottom,
);

/// The part of the map host's bottom a node edit takes in [context]: the
/// accessory bar and the keyboard (or safe area) under it.
double mobileMapEditReserve(BuildContext context) =>
    kMobileMapBarHeight + mobileMapEditBottom(context);

/// The edit slot (#372's `mobileMapEditSlotProvider`): [action] on node
/// [path] of map note [noteId]. Edit starts editing the node (the central
/// node: its title); `+ Child` and `+ Sibling` add a node in edit mode
/// (R28). Nothing while a node is edited.
void mobileMapEdit(
  BuildContext context,
  String noteId,
  List<int> path,
  MobileMapEditAction action,
) {
  final container = ProviderScope.containerOf(context, listen: false);
  final map = container.read(mindMapControllerProvider(noteId).notifier);
  if (container.read(mindMapControllerProvider(noteId)).editing != null) {
    return;
  }
  switch (action) {
    case MobileMapEditAction.edit:
      _startEdit(map, path);
    case MobileMapEditAction.addChild:
      map.run(path.isEmpty ? const AddMainBranch() : AddChild(path));
    case MobileMapEditAction.addSibling:
      if (path.isNotEmpty) map.run(AddSiblingBelow(path));
  }
}

/// Starts editing node [path] (the central node: its title session).
void _startEdit(MindMapController map, List<int> path) {
  if (path.isEmpty) {
    map.startTitleEdit();
    return;
  }
  map.select(path);
  map.startEdit();
}

/// The phone map's edit layer for map note [noteId]: [layout] as drawn
/// under [viewport] in a map area of [area] (the host above the accessory
/// bar while a node is edited), measured with [measurer].
class MobileMapEditLayer extends ConsumerStatefulWidget {
  const MobileMapEditLayer({
    super.key,
    required this.noteId,
    required this.layout,
    required this.viewport,
    required this.area,
    required this.measurer,
  });

  final String noteId;
  final MindMapLayout layout;
  final MindMapViewport viewport;
  final Size area;
  final MindMapMeasurer? measurer;

  @override
  ConsumerState<MobileMapEditLayer> createState() => _MobileMapEditLayerState();
}

class _MobileMapEditLayerState extends ConsumerState<MobileMapEditLayer> {
  /// Counts the field's sessions: each gets its own field (and key); a
  /// refused title remounts it, which takes the focus back.
  int _session = 0;

  /// The edited text, shared with the accessory keys and the link panel.
  TextEditingController? _text;

  /// The title the central node had when its session started.
  String _original = '';

  /// The refusal under the central card of a map note (a new map's lives in
  /// its [MobileNewMap]).
  String? _titleError;

  /// A rename (or a new map's create) is in flight.
  bool _renaming = false;

  /// The session and area the edited card was last kept in view for.
  int? _keptSession;
  Size? _keptArea;

  /// The map's own focus node (the host's), which the keys act through.
  FocusNode? _mapFocus;
  VoidCallback? _unregisterKeys;
  late final _keys = MobileMapKeyTarget(
    keyNode: _keyNode,
    map: () => _map,
    ms: () => _ms,
    viewport: () => _viewport,
    layout: () => mounted ? widget.layout : null,
    edit: (path) => _startEdit(_map, path),
    typeOn: _typeOn,
  );

  /// The new map this layer's map is, or null for a map note.
  MobileNewMap? _newMap;

  /// The controller and whether a node was edited at the last build (for
  /// [dispose], where `ref` is gone).
  MindMapController? _builtMap;
  bool _editingAtBuild = false;

  String get _noteId => widget.noteId;
  MindMapController get _map =>
      ref.read(mindMapControllerProvider(_noteId).notifier);
  MindMapControllerState get _ms =>
      ref.read(mindMapControllerProvider(_noteId));
  MindMapViewportController get _viewport =>
      ref.read(mindMapViewportProvider(_noteId).notifier);
  ProviderContainer get _container =>
      ProviderScope.containerOf(context, listen: false);

  @override
  void initState() {
    super.initState();
    _newMap = MobileNewMap.of(_noteId);
    _newMap?.addListener(_onNewMap);
    final opened = ref
        .listenManual<MindMapControllerState>(
          mindMapControllerProvider(_noteId),
          _onMap,
        )
        .read();
    final editing = opened.editing;
    if (editing != null) _begin(opened, editing);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _mapFocus = Focus.maybeOf(context);
    _unregisterKeys?.call();
    _unregisterKeys = MindMapKeyMap.register(context, _keys);
  }

  @override
  void dispose() {
    _unregisterKeys?.call();
    _newMap?.removeListener(_onNewMap);
    final text = _text;
    if (text != null) {
      SchedulerBinding.instance.addPostFrameCallback((_) => text.dispose());
    }
    // An edit open when the map goes (Text view, a tab switch) ends after
    // this frame: the controller's listeners must not run mid-unmount. A
    // title typed but not committed is dropped.
    final map = _builtMap;
    if (map != null && map.mounted && _editingAtBuild) {
      scheduleMicrotask(() {
        if (map.mounted) map.endEdit();
      });
    }
    super.dispose();
  }

  void _onNewMap() {
    if (mounted) setState(() {});
  }

  // -------------------------------------------------------------- sessions

  static String _key(List<int> path) => path.isEmpty ? 'c' : path.join('.');

  static bool _samePath(List<int>? a, List<int>? b) {
    if (a == null || b == null) return a == b;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _onMap(MindMapControllerState? previous, MindMapControllerState next) {
    final was = previous?.editing;
    final now = next.editing;
    if (now == null) {
      if (was != null) _titleError = null;
      return;
    }
    if (was == null ||
        !_samePath(was.path, now.path) ||
        was.isNew != now.isNew) {
      _begin(next, now);
      return;
    }
    // The text changed elsewhere (a key typed on the selected node).
    final text = _text;
    if (text != null && text.text != now.text) {
      text.value = TextEditingValue(
        text: now.text,
        selection: TextSelection.collapsed(offset: now.text.length),
      );
    }
    // A tap elsewhere on the map selected another node, or none: the edit
    // ends, and what was tapped stays selected.
    if (!_samePath(next.selection, now.path) && !_renaming) {
      final tapped = next.selection;
      final node = tapped == null ? null : _nodeAt(next.doc, tapped);
      scheduleMicrotask(() => _tapAway(tapped, node?.textPath));
    }
  }

  /// A new session on [editing]: its own field and text.
  void _begin(MindMapControllerState ms, MindMapEditing editing) {
    _session++;
    final old = _text;
    if (old != null) {
      SchedulerBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
    _text = TextEditingController(text: editing.text)
      ..selection = TextSelection.collapsed(offset: editing.text.length)
      ..addListener(_onText);
    if (editing.path.isEmpty) _original = ms.doc.central.text;
    _titleError = null;
  }

  /// The field's text moved: the link panel follows it.
  void _onText() {
    if (!mounted) return;
    final binding = SchedulerBinding.instance;
    if (binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      binding.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  static MindMapNode? _nodeAt(MindMapDocument doc, List<int> path) {
    var node = doc.central;
    for (final i in path) {
      if (i < 0 || i >= node.children.length) return null;
      node = node.children[i];
    }
    return node;
  }

  void _focusMap() => _mapFocus?.requestFocus();

  // ----------------------------------------------------------------- keys

  /// The node an iPad's keys act on: the selected one, while the map's own
  /// focus has the keyboard and no node is edited.
  List<int>? _keyNode() {
    if (!mounted) return null;
    final focus = _mapFocus;
    if (focus == null || !focus.hasPrimaryFocus) return null;
    if (ref.read(mobileEditorReadOnlyProvider(_noteId))) return null;
    final ms = _ms;
    return ms.editing == null ? ms.selection : null;
  }

  /// A printable key on the selected node [path]: edits it with
  /// [character] as its text (R26).
  void _typeOn(List<int> path, String character) {
    if (path.isEmpty) {
      _map
        ..startTitleEdit()
        ..updateEditText(character);
    } else {
      _map.startEdit(replaceWith: character);
    }
  }

  // --------------------------------------------------------- edit actions

  void _onChanged(String text) {
    _map.updateEditText(text);
    final editing = _ms.editing;
    if (editing != null && editing.path.isEmpty) {
      // A new map's card follows its title as it is typed; nothing is
      // saved until the title commits.
      if (_newMap != null) _map.setNewTitle(text.trim());
      if (_titleError != null) setState(() => _titleError = null);
    }
  }

  void _onEnd(int session, MindMapEditEnd end) {
    if (session != _session || !mounted) return;
    final editing = _ms.editing;
    if (editing == null) return;
    if (editing.path.isEmpty) {
      unawaited(_endTitle(end));
      return;
    }
    if (end == MindMapEditEnd.tabbed) {
      _child();
    } else {
      _finish();
    }
  }

  /// Return, `Done`, Esc: the edit ends, the text kept, the node selected
  /// (R27); the keyboard goes down.
  void _finish() {
    _map.endEdit();
    _focusMap();
  }

  /// `Done` (and Return): ends the edit as Return does.
  void _done() {
    final editing = _ms.editing;
    if (editing == null) return;
    if (editing.path.isEmpty) {
      unawaited(_endTitle(MindMapEditEnd.returned));
    } else {
      _finish();
    }
  }

  /// `Child` (and Tab): ends the edit and adds a last child in edit mode;
  /// on the central node, once the title committed, a last main branch.
  void _child() {
    final editing = _ms.editing;
    if (editing == null) return;
    if (editing.path.isEmpty) {
      unawaited(_endTitle(MindMapEditEnd.tabbed));
    } else {
      _map.run(AddChild(editing.path));
    }
  }

  /// `Sibling`: ends the edit and adds a sibling below in edit mode.
  void _sibling() {
    final editing = _ms.editing;
    if (editing == null || editing.path.isEmpty) return;
    _map.run(AddSiblingBelow(editing.path));
  }

  /// The link key: types `[[` at the caret (in place of a selection), which
  /// opens the LINK TO NOTE panel.
  void _link() {
    final text = _text;
    final editing = _ms.editing;
    if (text == null || editing == null || editing.path.isEmpty) return;
    final value = text.value;
    final selection = value.selection;
    final start = selection.isValid ? selection.start : value.text.length;
    final end = selection.isValid ? selection.end : start;
    text.value = TextEditingValue(
      text: value.text.replaceRange(start, end, '[['),
      selection: TextSelection.collapsed(offset: start + 2),
    );
  }

  /// The task key: adds or removes the edited node's task box (R47, one
  /// undo step) and goes on editing it. Nothing on a new node still empty,
  /// which ending its edit would remove.
  void _task() {
    final editing = _ms.editing;
    if (editing == null || editing.path.isEmpty) return;
    if (editing.isNew && editing.text.isEmpty) return;
    _map.run(ToggleTask(editing.path));
    final ms = _ms;
    final selection = ms.selection;
    if (ms.editing == null && selection != null && selection.isNotEmpty) {
      _map.startEdit();
    }
  }

  /// A tap elsewhere ended the edit of the node or title: [tapped] (with
  /// node-text path [textPath] in the map as tapped) stays selected, or
  /// nothing when the tap missed every card.
  Future<void> _tapAway(List<int>? tapped, List<String>? textPath) async {
    if (!mounted || _renaming) return;
    final editing = _ms.editing;
    if (editing == null || _samePath(_ms.selection, editing.path)) return;
    if (editing.path.isEmpty) {
      final ended = await _endTitle(MindMapEditEnd.blurred);
      if (!mounted) return;
      if (!ended) {
        // Still editing the title (an empty new map, a refusal): the
        // central node stays selected.
        final now = _ms.editing;
        if (now != null && !_samePath(_ms.selection, now.path)) {
          _map.select(now.path);
        }
        return;
      }
    } else {
      _map.endEdit();
    }
    if (tapped == null) {
      _map.clearSelection();
      return;
    }
    final doc = _ms.doc;
    final found = textPath == null ? null : doc.nodeAtTextPath(textPath);
    final path =
        found?.indexPath ?? (_nodeAt(doc, tapped) == null ? null : tapped);
    if (path == null) {
      _map.clearSelection();
    } else {
      _map.select(path);
    }
  }

  // ------------------------------------------------------------ the title

  /// The central node's edit ended by [end] (R14). A map note: a changed
  /// title renames it (`renameOpenNote`, D15), then `Child` adds a main
  /// branch; an empty or unchanged title, and Esc, put the title back and
  /// send nothing. A refusal (and, offline, the blocked hint, R54) shows
  /// under the card and the node stays in edit mode. Whether the edit
  /// ended.
  Future<bool> _endTitle(MindMapEditEnd end) async {
    if (_renaming) return false;
    final editing = _ms.editing;
    if (editing == null || editing.path.isNotEmpty) return false;
    final title = editing.text.trim();
    final newMap = _newMap;
    if (newMap != null) return _endNewTitle(newMap, end, title);
    final child = end == MindMapEditEnd.tabbed;
    final restore =
        title.isEmpty || title == _original || end == MindMapEditEnd.escaped;
    if (!restore) {
      final blocked = ref.read(mobileWritesBlockedProvider);
      if (blocked != null) {
        _refuse(blocked);
        return false;
      }
      setState(() => _renaming = true);
      final container = _container;
      final error = await renameOpenNote(
        container,
        _noteId,
        title,
        lastRead: container
            .read(mobileSelectionProvider.notifier)
            .lastRead(_noteId),
        describeError: _describeRenameError,
      );
      if (!mounted) return false;
      setState(() => _renaming = false);
      if (error != null) {
        _refuse(error);
        return false;
      }
      container.read(mobileSelectionProvider.notifier).retitle(_noteId, title);
    }
    _map.endEdit();
    if (child) {
      _map.run(const AddMainBranch());
    } else if (end != MindMapEditEnd.blurred) {
      _focusMap();
    }
    return true;
  }

  /// The text a refused rename [error] shows under the central card: the
  /// phone's words for it, as the note screen's Rename (e.g. `Needs a
  /// connection to nas` when the server drops during the request).
  static String _describeRenameError(Object error) => switch (error) {
    MemexException(:final message) => mobileServerText(message),
    VaultUnreachableException(:final serverName) => mobileNeedsConnection(
      serverName,
    ),
    _ => '$error',
  };

  /// Shows [error] under the central card, back in edit mode with the
  /// field focused and the central node selected.
  void _refuse(String error) {
    setState(() {
      _titleError = error;
      _session++;
    });
    final selection = _ms.selection;
    if (selection == null || selection.isNotEmpty) _map.select(const []);
  }

  /// A new map's title ended (R20-R22, TD7): a non-empty title creates the
  /// note (Return, `Done`, `Child`; never a lost focus); `Child` starts the first branch at
  /// once, whose edits the map holds for the note. A refusal shows under
  /// the card, back in edit mode. An empty title creates nothing and the
  /// edit goes on; Esc after a refusal discards the map.
  Future<bool> _endNewTitle(
    MobileNewMap newMap,
    MindMapEditEnd end,
    String title,
  ) async {
    // Only Return, `Done`, `Child` and Back create (pack 373 P6): a lost
    // focus (the screen going, a tap on the canvas) keeps the title.
    if (newMap.busy || end == MindMapEditEnd.blurred) return false;
    if (end == MindMapEditEnd.escaped) {
      if (newMap.error != null) newMap.discard();
      return false;
    }
    if (title.isEmpty) return false;
    final child = end == MindMapEditEnd.tabbed;
    _map
      ..setNewTitle(title)
      ..endEdit();
    if (child) {
      _map.run(const AddMainBranch());
    } else {
      // No sheet while the create runs: the created map selects its
      // central node.
      _map.clearSelection();
    }
    // `Child`: the first branch stays selected and in edit mode once the
    // map is created (its edit goes on); Return / `Done` select the
    // central node.
    final outcome = await newMap.commit(
      title,
      open: true,
      selectCentral: !child,
    );
    if (!mounted) return outcome == NewMindMapOutcome.created;
    if (outcome == NewMindMapOutcome.refused ||
        outcome == NewMindMapOutcome.kept) {
      // Back in edit mode with the title and the refusal.
      if (_ms.editing != null) _map.endEdit();
      _map
        ..startTitleEdit()
        ..updateEditText(title);
      setState(() => _session++);
      return false;
    }
    return outcome == NewMindMapOutcome.created;
  }

  // ---------------------------------------------------------------- build

  /// Keeps the edited card in view above the accessory bar (R37, P4) once
  /// per session and map area.
  void _keepInView(MindMapNodeLayout card) {
    final area = widget.area;
    if (_keptSession == _session && _keptArea == area) return;
    _keptSession = _session;
    _keptArea = area;
    final layout = widget.layout;
    final rect = card.rect;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _viewport
        ..attach(size: area, layout: layout)
        ..keepInView(rect);
    });
  }

  @override
  Widget build(BuildContext context) {
    final ms = ref.watch(mindMapControllerProvider(_noteId));
    final editing = ms.editing;
    _builtMap = _map;
    _editingAtBuild = editing != null;
    final text = _text;
    if (editing == null || text == null) {
      return const Positioned.fill(child: SizedBox.shrink());
    }
    final titles = watchVaultValue(
      ref,
      noteTitlesAsyncProvider,
      const <NoteTitle>[],
    );
    final layout = widget.layout;
    final vp = widget.viewport;
    final area = widget.area;
    final bottom = mobileMapEditBottom(context);
    final central = editing.path.isEmpty;
    final newMap = _newMap;
    final error = newMap?.error ?? _titleError;
    final card = layout.nodes[_key(editing.path)];
    final session = _session;
    final children = <Widget>[];
    if (card != null) {
      _keepInView(card);
      final metrics = layout.metrics;
      final role = metrics.of(card.role);
      Rect rect = card.rect;
      if (central && newMap == null) {
        // The card grows with the typed title (R26).
        final measured =
            widget.measurer?.measure(editing.text, MindMapRole.central).width ??
            0;
        rect = Rect.fromCenter(
          center: rect.center,
          width: math.max(rect.width, measured + 2 * role.padX),
          height: rect.height,
        );
      }
      final shown = vp.toView(rect);
      final task = card.node.task != MindMapTask.none && !central
          ? metrics.taskIconSize + metrics.taskGap
          : 0.0;
      children.add(
        Positioned.fromRect(
          rect: shown,
          child: KeyedSubtree(
            key: const Key('mind-map-edit-field'),
            child: MindMapEditField(
              key: ValueKey(session),
              text: editing.text,
              controller: text,
              role: card.role,
              textInset: role.padX + task,
              radius: role.radius,
              size: rect.size,
              metrics: metrics,
              wikilinks: false,
              central: central,
              error: central && error != null,
              placeholder: central && newMap != null
                  ? mindMapPlaceholder(MindMapRole.central)
                  : null,
              onChanged: _onChanged,
              onEnd: (end) => _onEnd(session, end),
            ),
          ),
        ),
      );
      if (central && error != null) {
        children.add(
          Positioned(
            left: 0,
            right: 0,
            top: shown.bottom + 12,
            child: CustomSingleChildLayout(
              delegate: _ChipLayout(shown.center.dx),
              child: MobileMapTitleError(message: error),
            ),
          ),
        );
      } else if (central && newMap != null) {
        children.add(
          Positioned(
            left: 16,
            right: 16,
            top: shown.bottom + _hintGap,
            child: Center(
              child: Text(
                kMobileNewMapHint,
                key: const Key('mobile-map-new-hint'),
                textAlign: TextAlign.center,
                style: OmType.sans(size: 13, height: 1.2, color: OmColors.fg2),
              ),
            ),
          ),
        );
      }
    }
    // The LINK TO NOTE panel 10 above the bar while the caret sits in an
    // unclosed `[[` on a node (R44; off on the central node, R14).
    final link = central ? null : linkSuggestionsFor(text.value, titles);
    if (link != null) {
      children.add(
        Positioned(
          left: 12,
          width: math.max(0, math.min(366, area.width - 24)),
          bottom: bottom + kMobileMapBarHeight + 10,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: math.max(0, area.height - 18),
            ),
            child: TextFieldTapRegion(
              child: LinkSuggestions(
                matches: link.matches,
                query: link.query.query,
                onChoose: (note) {
                  // The field as it is at the tap, not at the last build.
                  final now = text.value;
                  final query = linkSuggestionsFor(now, titles)?.query;
                  if (query != null) text.value = chooseLink(now, query, note);
                },
              ),
            ),
          ),
        ),
      );
    }
    children.add(
      Positioned(
        left: 0,
        right: 0,
        bottom: bottom,
        height: kMobileMapBarHeight,
        child: MobileMapAccessoryBar(
          central: central,
          onChild: _child,
          onSibling: _sibling,
          onLink: _link,
          onTask: _task,
          onDone: _done,
        ),
      ),
    );
    return Positioned.fill(child: Stack(children: children));
  }
}

/// Lays the title error chip out centred on [centreX] (the central card's
/// centre), at most the width less 32 wide, kept on screen.
class _ChipLayout extends SingleChildLayoutDelegate {
  const _ChipLayout(this.centreX);

  final double centreX;

  @override
  Size getSize(BoxConstraints constraints) {
    final width = constraints.maxWidth;
    return Size(width, 0);
  }

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        maxWidth: math.max(
          0,
          math.min(_chipMaxWidth, constraints.maxWidth - 32),
        ),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final max = math.max(0.0, size.width - childSize.width);
    return Offset((centreX - childSize.width / 2).clamp(0.0, max), 0);
  }

  @override
  bool shouldRelayout(_ChipLayout oldDelegate) =>
      oldDelegate.centreX != centreX;
}

/// The keyboard accessory bar (P4, R62): `Child`, `Sibling`, a divider, the
/// link and task keys and `Done` (Keys `mobile-map-key-child|sibling|link|
/// task|done`). On the [central] node `Sibling`, link and task are
/// disabled. The keys never take the focus from the field. While it shows
/// the shell hides its tab bar, as for the selection sheet.
class MobileMapAccessoryBar extends ConsumerStatefulWidget {
  const MobileMapAccessoryBar({
    super.key,
    required this.central,
    required this.onChild,
    required this.onSibling,
    required this.onLink,
    required this.onTask,
    required this.onDone,
  });

  final bool central;
  final VoidCallback onChild;
  final VoidCallback onSibling;
  final VoidCallback onLink;
  final VoidCallback onTask;
  final VoidCallback onDone;

  @override
  ConsumerState<MobileMapAccessoryBar> createState() =>
      _MobileMapAccessoryBarState();
}

class _MobileMapAccessoryBarState extends ConsumerState<MobileMapAccessoryBar> {
  late final MobileMapSheetsUp _up;

  @override
  void initState() {
    super.initState();
    _up = ref.read(mobileMapSheetsUpProvider.notifier);
    scheduleMicrotask(_up.up);
  }

  @override
  void dispose() {
    scheduleMicrotask(_up.down);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final central = widget.central;
    // The keys sit where the board puts them (pack 373), `Done` on the
    // right edge. A key grows to fit its label at a larger text size (the
    // bar's text grows to [_barMaxTextScale] at most, its height fixed);
    // when the keys no longer fit the width (a narrow window, large text)
    // the whole row scales down, so no two keys overlap.
    final done = _Key(
      keyName: 'done',
      label: 'Done',
      onTap: widget.onDone,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minWidth: 64,
          minHeight: kMobileMapBarHeight,
          maxHeight: kMobileMapBarHeight,
        ),
        child: Align(
          alignment: Alignment.centerLeft,
          widthFactor: 1,
          // The label at x335.9 (9.9 into the target), its line centred 1
          // below the bar's middle as the board draws it.
          child: Padding(
            padding: const EdgeInsets.only(left: 9.9, right: 9.9, top: 2),
            child: Text(
              'Done',
              maxLines: 1,
              softWrap: false,
              style: OmType.sans(
                size: 16,
                height: 1.2,
                weight: FontWeight.w600,
                color: OmColors.accent,
              ),
            ),
          ),
        ),
      ),
    );
    final keys = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(width: 8),
        Padding(
          padding: const EdgeInsets.only(top: 4.5),
          child: _TextKey(
            keyName: 'child',
            label: 'Child',
            icon: LucideIcons.cornerDownRight,
            width: 79.64,
            onTap: widget.onChild,
          ),
        ),
        // Sibling at x93.6.
        const SizedBox(width: 93.6 - 8 - 79.64),
        Padding(
          padding: const EdgeInsets.only(top: 4.5),
          child: _TextKey(
            keyName: 'sibling',
            label: 'Sibling',
            icon: LucideIcons.arrowDown,
            width: 89.92,
            onTap: central ? null : widget.onSibling,
          ),
        ),
        // The divider at x191.6, the link key at x200.6, the task key at
        // x250.6.
        const SizedBox(width: 191.6 - 93.6 - 89.92),
        Padding(
          padding: const EdgeInsets.only(top: 11.5),
          child: SizedBox(
            width: 1,
            height: 22,
            child: ColoredBox(color: OmColors.line2),
          ),
        ),
        const SizedBox(width: 200.6 - 191.6 - 1),
        _IconKey(
          keyName: 'link',
          label: 'Link to note',
          icon: LucideIcons.link,
          size: 19,
          onTap: central ? null : widget.onLink,
        ),
        const SizedBox(width: 250.6 - 200.6 - 44),
        _IconKey(
          keyName: 'task',
          label: 'Task',
          icon: LucideIcons.squareCheck,
          size: 18,
          onTap: central ? null : widget.onTask,
        ),
      ],
    );
    return TextFieldTapRegion(
      child: ColoredBox(
        color: OmColors.surface1,
        child: Stack(
          children: [
            Positioned.fill(
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: _barMaxTextScale,
                child: LayoutBuilder(
                  builder: (context, constraints) => FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minWidth: constraints.maxWidth,
                        minHeight: kMobileMapBarHeight,
                        maxHeight: kMobileMapBarHeight,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          keys,
                          const SizedBox(width: _barMinGap),
                          done,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: 1,
              child: ColoredBox(color: OmColors.line1),
            ),
          ],
        ),
      ),
    );
  }
}

/// One accessory key (Key `mobile-map-key-<keyName>`): one leaf button
/// reading [label], disabled (announced so, a tap doing nothing) when
/// [onTap] is null.
class _Key extends StatelessWidget {
  const _Key({
    required this.keyName,
    required this.label,
    required this.onTap,
    required this.child,
  });

  final String keyName;
  final String label;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tap = onTap;
    return Semantics(
      key: Key('mobile-map-key-$keyName'),
      container: true,
      button: true,
      enabled: tap != null,
      label: label,
      excludeSemantics: true,
      onTap: tap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: tap,
        child: child,
      ),
    );
  }
}

/// `Child` / `Sibling` (pack 373): [width] by 36 (wider when its label
/// needs it), `surface4` with a 1 `line2` border, r8, the 16 glyph at x12
/// and the label (Inter Tight 15) at x34; disabled, no fill and `fg3` ink.
class _TextKey extends StatelessWidget {
  const _TextKey({
    required this.keyName,
    required this.label,
    required this.icon,
    required this.width,
    required this.onTap,
  });

  final String keyName;
  final String label;
  final IconData icon;
  final double width;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final ink = enabled ? OmColors.fg0 : OmColors.fg3;
    return _Key(
      keyName: keyName,
      label: label,
      onTap: onTap,
      child: Container(
        constraints: BoxConstraints(
          minWidth: width,
          minHeight: 36,
          maxHeight: 36,
        ),
        padding: const EdgeInsets.only(left: 11, right: 11),
        decoration: BoxDecoration(
          color: enabled ? OmColors.surface4 : null,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: OmColors.line2),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: ink),
            const SizedBox(width: 6),
            Text(
              label,
              maxLines: 1,
              softWrap: false,
              style: OmType.sans(size: 15, height: 1.2, color: ink),
            ),
          ],
        ),
      ),
    );
  }
}

/// The link and task keys (pack 373): a [size] glyph centred in a 44×44
/// target, `fg0`, disabled `fg3`.
class _IconKey extends StatelessWidget {
  const _IconKey({
    required this.keyName,
    required this.label,
    required this.icon,
    required this.size,
    required this.onTap,
  });

  final String keyName;
  final String label;
  final IconData icon;
  final double size;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => _Key(
    keyName: keyName,
    label: label,
    onTap: onTap,
    child: SizedBox.square(
      dimension: 44,
      child: Center(
        child: Icon(
          icon,
          size: size,
          color: onTap == null ? OmColors.fg3 : OmColors.fg0,
        ),
      ),
    ),
  );
}

/// The phone's title error chip (D3-02 at phone size, pack 373), Key
/// `mobile-map-title-error`: `dangerBg`, a 1 `dangerLine` border, r6, the
/// 13 `triangle-alert` glyph and [message] (Inter Tight 12.5 `danger`),
/// padded 12/9, hugging its text up to the chip's widest and wrapping
/// there. The duplicate title, a server's title error and the offline hint
/// (R54) all show here, announced as a live region when it shows.
class MobileMapTitleError extends StatelessWidget {
  const MobileMapTitleError({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) =>
      Semantics(container: true, liveRegion: true, child: _chip());

  Widget _chip() => Container(
    key: const Key('mobile-map-title-error'),
    constraints: const BoxConstraints(maxWidth: _chipMaxWidth),
    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
    decoration: BoxDecoration(
      color: OmColors.dangerBg,
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: OmColors.dangerLine),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 1.5),
          child: MindMapGlyph(
            LucideIcons.triangleAlert,
            size: 13,
            color: OmColors.danger,
          ),
        ),
        const SizedBox(width: 7),
        Flexible(
          child: Text(
            message,
            style: OmType.sans(size: 12.5, height: 1.3, color: OmColors.danger),
          ),
        ),
      ],
    ),
  );
}
