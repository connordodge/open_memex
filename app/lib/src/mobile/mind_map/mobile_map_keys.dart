// An iPad's hardware keyboard on the phone map (WI #373, Spec #349 R29, R68;
// rulings D13, L-C3-3): A6's one key map (`MindMapKeyMap`) mounted round the
// map screen, the phone's `MindMapKeyTarget` it hands the keys to, and the
// phone's own ⌘1 / ⌘2 (Map and Text view), which sit above the map view so
// they work from Text view too. ⌘K stays unbound; ⌘F/⌘G are #376's (the map
// view's own keys) and ⌘L is #374's.
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../mind_map/mind_map_edits.dart';
import '../../mind_map/mind_map_layout.dart';
import '../../mind_map/mind_map_navigation.dart';
import '../../mind_map/mind_map_view_state.dart';
import '../../state/mind_map_controller.dart';
import '../../state/mind_map_view_providers.dart';
import '../../widgets/mind_map/mind_map_key_map.dart';
import '../note/note_screen.dart' show MobileNoteController;

/// ⌘1 (Map view) or ⌘2 (Text view) of a map note.
class _MobileMapModeIntent extends Intent {
  const _MobileMapModeIntent({required this.text});

  final bool text;
}

/// The map screen's keys: A6's key map round [child] (the map view, or the
/// editor in Text view) and, with a [controller], ⌘1 / ⌘2 switching its
/// Map and Text view. While Text view shows and nothing below has the
/// focus, this takes it, so ⌘1 still reaches it.
class MobileMapKeys extends StatefulWidget {
  const MobileMapKeys({super.key, this.controller, required this.child});

  /// The note screen's controller (its Map / Text view); null: no ⌘1 / ⌘2
  /// (a new map has no Text view yet).
  final MobileNoteController? controller;
  final Widget child;

  @override
  State<MobileMapKeys> createState() => _MobileMapKeysState();
}

class _MobileMapKeysState extends State<MobileMapKeys> {
  final _focus = FocusNode(debugLabel: 'mobile-map-keys', skipTraversal: true);

  @override
  void initState() {
    super.initState();
    widget.controller?.addListener(_onMode);
  }

  @override
  void didUpdateWidget(MobileMapKeys old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller?.removeListener(_onMode);
      widget.controller?.addListener(_onMode);
    }
  }

  @override
  void dispose() {
    widget.controller?.removeListener(_onMode);
    _focus.dispose();
    super.dispose();
  }

  /// Text view took the map's focus with it: hold it here once nothing has
  /// it, so ⌘1 works.
  void _onMode() {
    if (widget.controller?.mapText != true) return;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final focus = FocusManager.instance.primaryFocus;
      if (focus == null || focus is FocusScopeNode) _focus.requestFocus();
    });
  }

  void _setMode({required bool text}) {
    final controller = widget.controller;
    if (controller == null) return;
    if (text) {
      controller.showMapText();
    } else {
      // The map view takes the focus itself once nothing has it.
      if (_focus.hasPrimaryFocus) _focus.unfocus();
      controller.showMap();
    }
  }

  @override
  Widget build(BuildContext context) {
    final keys = MindMapKeyMap(child: widget.child);
    if (widget.controller == null) return keys;
    return Focus(
      focusNode: _focus,
      includeSemantics: false,
      child: Shortcuts(
        shortcuts: const {
          SingleActivator(
            LogicalKeyboardKey.digit1,
            meta: true,
            includeRepeats: false,
          ): _MobileMapModeIntent(
            text: false,
          ),
          SingleActivator(
            LogicalKeyboardKey.digit2,
            meta: true,
            includeRepeats: false,
          ): _MobileMapModeIntent(
            text: true,
          ),
        },
        child: Actions(
          actions: {
            _MobileMapModeIntent: CallbackAction<_MobileMapModeIntent>(
              onInvoke: (intent) => _setMode(text: intent.text),
            ),
          },
          child: keys,
        ),
      ),
    );
  }
}

/// What the map's keys act on (D13): the selected node, while [keyNode]
/// gives it (the map view's own focus has the keyboard and no node is
/// edited). Registered with [MindMapKeyMap.register] by the phone map's edit
/// layer, which gives it the map's controller, viewport and layout.
class MobileMapKeyTarget implements MindMapKeyTarget {
  MobileMapKeyTarget({
    required this.keyNode,
    required this.map,
    required this.ms,
    required this.viewport,
    required this.layout,
    required this.edit,
    required this.typeOn,
  });

  /// The node the keys act on now, or null: every key goes on.
  final List<int>? Function() keyNode;
  final MindMapController Function() map;
  final MindMapControllerState Function() ms;
  final MindMapViewportController Function() viewport;
  final MindMapLayout? Function() layout;

  /// Edits node [path] (the central node renames the note).
  final void Function(List<int> path) edit;

  /// Starts editing node [path] with [character] as its text (R26).
  final void Function(List<int> path, String character) typeOn;

  @override
  bool canAct(MindMapKeyAction action) => switch (action) {
    // No menu, link (#374) or key hints on the phone.
    MindMapKeyAction.closeMenu ||
    MindMapKeyAction.link ||
    MindMapKeyAction.toggleHints => false,
    _ => keyNode() != null,
  };

  @override
  void act(MindMapKeyAction action) {
    final path = keyNode();
    if (path != null) _perform(action, path);
  }

  @override
  bool type(String character) {
    final path = keyNode();
    if (path == null) return false;
    typeOn(path, character);
    return ms().editing != null;
  }

  void _perform(MindMapKeyAction action, List<int> path) {
    final central = path.isEmpty;
    final map = this.map();
    void run(MindMapCommand Function() command, {bool onCentral = false}) {
      if (!central || onCentral) map.run(command());
    }

    switch (action) {
      case MindMapKeyAction.addSiblingBelow:
        run(() => AddSiblingBelow(path));
      case MindMapKeyAction.addSiblingAbove:
        run(() => AddSiblingAbove(path));
      case MindMapKeyAction.addMainBranch:
        map.run(const AddMainBranch());
      case MindMapKeyAction.addChild:
        map.run(central ? const AddMainBranch() : AddChild(path));
      case MindMapKeyAction.addParent:
        run(() => AddParent(path));
      case MindMapKeyAction.delete:
        run(() => Delete(path));
      case MindMapKeyAction.deleteKeepChildren:
        run(() => DeleteKeepChildren(path));
      case MindMapKeyAction.up:
        _move(path, MindMapDirection.up);
      case MindMapKeyAction.down:
        _move(path, MindMapDirection.down);
      case MindMapKeyAction.left:
        _move(path, MindMapDirection.left);
      case MindMapKeyAction.right:
        _move(path, MindMapDirection.right);
      case MindMapKeyAction.edit:
        edit(path);
      case MindMapKeyAction.fold:
        map.run(ToggleFold(path));
      case MindMapKeyAction.foldSiblings:
        run(() => FoldSiblings(path));
      case MindMapKeyAction.moveUp:
        run(() => MoveUp(path));
      case MindMapKeyAction.moveDown:
        run(() => MoveDown(path));
      case MindMapKeyAction.moveRight:
        _shift(path, right: true);
      case MindMapKeyAction.moveLeft:
        _shift(path, right: false);
      case MindMapKeyAction.zoomToFit:
        viewport().zoomToFit();
      case MindMapKeyAction.centre:
        viewport().centreOn(path);
      case MindMapKeyAction.actualSize:
        viewport().actualSize();
      case MindMapKeyAction.zoomIn:
        viewport().zoomIn();
      case MindMapKeyAction.zoomOut:
        viewport().zoomOut();
      case MindMapKeyAction.toggleTask:
        run(() => ToggleTask(path));
      case MindMapKeyAction.toggleDone:
        run(() => ToggleDone(path));
      case MindMapKeyAction.undo:
        map.undo();
      case MindMapKeyAction.redo:
        map.redo();
      case MindMapKeyAction.toggleHints ||
          MindMapKeyAction.link ||
          MindMapKeyAction.closeMenu:
        break;
    }
  }

  /// An arrow: selects the neighbour (R29) and keeps it in view (R37).
  void _move(List<int> path, MindMapDirection direction) {
    final shown = layout();
    if (shown == null) return;
    final to = neighbour(shown, path, direction);
    if (to == null) return;
    map().select(to);
    final card = shown.nodes[to.isEmpty ? 'c' : to.join('.')];
    if (card != null) viewport().keepInView(card.rect);
  }

  /// ⌘→ / ⌘←: indent with the arrow pointing outward, outdent with the
  /// other, mirrored on the left side; on a main branch the arrow pointing
  /// across the central node switches its side, never in Right layout
  /// (R29, R36).
  void _shift(List<int> path, {required bool right}) {
    if (path.isEmpty) return;
    final map = this.map();
    final side = layout()?.nodes[path.join('.')]?.side ?? MindMapSide.right;
    final outward = right == (side == MindMapSide.right);
    if (outward) {
      map.run(Indent(path));
    } else if (path.length > 1) {
      map.run(Outdent(path));
    } else if (ms().viewState.layout != MindMapLayoutStyle.right) {
      map.run(
        SetSide(
          path,
          side == MindMapSide.right ? MindMapSide.left : MindMapSide.right,
        ),
      );
    }
  }
}
