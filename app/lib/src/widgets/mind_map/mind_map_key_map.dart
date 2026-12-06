// The mind map key map (Spec #349 R29, R36, R43, R47, R48, TD13; rulings
// D11, D13; WI #360): platform-neutral `Shortcuts`/`Actions` for a map with
// a node selected and none being edited. [MindMapKeyMap] wraps the map's
// focus node (the desktop Map view; C3, #373, mounts the same widget for the
// iPad's hardware keyboard), and the [MindMapKeyTarget] under it (the
// desktop editing layer) does what the keys say.
//
// Not here: ⌘L (A8, #362, adds [mindMapLinkActivator] through
// [MindMapKeyMap.shortcuts]), ⌘F/⌘G/⇧⌘G (the native Find route, #376, D12),
// ⌘1/⌘2 (A5's host) and ⌘K, which the Command palette keeps
// (`workspace.dart`, L25). Create, delete and fold keys ignore a held key's
// repeats (D13); the arrows repeat.

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// What a key of the map does.
enum MindMapKeyAction {
  /// Return: a sibling below, in edit mode (nothing on the central node).
  addSiblingBelow,

  /// ⌥Return: a sibling above, in edit mode (nothing on the central node).
  addSiblingAbove,

  /// ⇧Return: a last main branch, in edit mode.
  addMainBranch,

  /// Tab: a last child, in edit mode (a main branch on the central node).
  addChild,

  /// ⌥Tab: a new parent, in edit mode (nothing on the central node).
  addParent,

  /// ⌫ / Delete: the branch (nothing on the central node).
  delete,

  /// ⌥⌫: the node, its children moving up (nothing on the central node).
  deleteKeepChildren,

  /// The arrows: move the selection (R29).
  up,
  down,
  left,
  right,

  /// ⌘Return: edit the selected node (the central node renames the note).
  edit,

  /// ⌥.: fold or unfold (on the central node, every main branch).
  fold,

  /// ⌥⌘.: fold or unfold every sibling with children.
  foldSiblings,

  /// ⌘↑ / ⌘↓: reorder among siblings.
  moveUp,
  moveDown,

  /// ⌘→ / ⌘←: indent, outdent or switch sides, mirrored on the left side.
  moveRight,
  moveLeft,

  /// ⌘ keypad `*` or ⌥⌘0: zoom to fit.
  zoomToFit,

  /// ⇧⌘8: centre the selected node.
  centre,

  /// ⌘0: 100%.
  actualSize,

  /// ⌘+ / ⌘−: one zoom step.
  zoomIn,
  zoomOut,

  /// ⇧⌘T: add or remove the task box.
  toggleTask,

  /// ⌃⌘T: complete or reopen a task.
  toggleDone,

  /// ⌘Z / ⇧⌘Z (D11).
  undo,
  redo,

  /// ⌘/: show or hide the key-hint strip (R32).
  toggleHints,

  /// ⌘L: Link… (#362 binds [mindMapLinkActivator] to it; unbound until
  /// then).
  link,

  /// Esc: closes the node menu (acts only while it shows).
  closeMenu,
}

/// One binding: [activator] runs [action]. [repeats]: a held key's repeats
/// run it again (the arrows, zoom, move and undo keys); create, delete,
/// fold and toggle keys act once per press (D13).
class MindMapKeyBinding {
  const MindMapKeyBinding(
    this.key,
    this.action, {
    this.meta = false,
    this.alt = false,
    this.shift = false,
    this.control = false,
    this.repeats = false,
  });

  final LogicalKeyboardKey key;
  final MindMapKeyAction action;
  final bool meta;
  final bool alt;
  final bool shift;
  final bool control;
  final bool repeats;

  /// The keys of this binding: a held key's repeats only when [repeats].
  SingleActivator get activator => SingleActivator(
    key,
    meta: meta,
    alt: alt,
    shift: shift,
    control: control,
    includeRepeats: repeats,
  );

  /// The same keys, a held key's repeats included.
  SingleActivator get anyPress => SingleActivator(
    key,
    meta: meta,
    alt: alt,
    shift: shift,
    control: control,
  );
}

typedef _B = MindMapKeyBinding;
typedef _A = MindMapKeyAction;

/// Every key of the map (R29 except ⌘L, ⌘F/⌘G and ⌘1/⌘2).
const mindMapKeyBindings = <MindMapKeyBinding>[
  _B(LogicalKeyboardKey.enter, _A.addSiblingBelow),
  _B(LogicalKeyboardKey.numpadEnter, _A.addSiblingBelow),
  _B(LogicalKeyboardKey.enter, _A.addSiblingAbove, alt: true),
  _B(LogicalKeyboardKey.enter, _A.addMainBranch, shift: true),
  _B(LogicalKeyboardKey.tab, _A.addChild),
  _B(LogicalKeyboardKey.tab, _A.addParent, alt: true),
  _B(LogicalKeyboardKey.backspace, _A.delete),
  _B(LogicalKeyboardKey.delete, _A.delete),
  _B(LogicalKeyboardKey.backspace, _A.deleteKeepChildren, alt: true),
  _B(LogicalKeyboardKey.arrowUp, _A.up, repeats: true),
  _B(LogicalKeyboardKey.arrowDown, _A.down, repeats: true),
  _B(LogicalKeyboardKey.arrowLeft, _A.left, repeats: true),
  _B(LogicalKeyboardKey.arrowRight, _A.right, repeats: true),
  _B(LogicalKeyboardKey.enter, _A.edit, meta: true),
  _B(LogicalKeyboardKey.period, _A.fold, alt: true),
  _B(LogicalKeyboardKey.period, _A.foldSiblings, alt: true, meta: true),
  _B(LogicalKeyboardKey.arrowUp, _A.moveUp, meta: true, repeats: true),
  _B(LogicalKeyboardKey.arrowDown, _A.moveDown, meta: true, repeats: true),
  _B(LogicalKeyboardKey.arrowRight, _A.moveRight, meta: true, repeats: true),
  _B(LogicalKeyboardKey.arrowLeft, _A.moveLeft, meta: true, repeats: true),
  _B(LogicalKeyboardKey.numpadMultiply, _A.zoomToFit, meta: true),
  _B(LogicalKeyboardKey.digit0, _A.zoomToFit, meta: true, alt: true),
  _B(LogicalKeyboardKey.digit8, _A.centre, meta: true, shift: true),
  _B(LogicalKeyboardKey.digit0, _A.actualSize, meta: true),
  _B(LogicalKeyboardKey.equal, _A.zoomIn, meta: true, repeats: true),
  _B(LogicalKeyboardKey.equal, _A.zoomIn, meta: true, shift: true),
  _B(LogicalKeyboardKey.numpadAdd, _A.zoomIn, meta: true, repeats: true),
  _B(LogicalKeyboardKey.minus, _A.zoomOut, meta: true, repeats: true),
  _B(LogicalKeyboardKey.numpadSubtract, _A.zoomOut, meta: true),
  _B(LogicalKeyboardKey.keyT, _A.toggleTask, meta: true, shift: true),
  _B(LogicalKeyboardKey.keyT, _A.toggleDone, meta: true, control: true),
  _B(LogicalKeyboardKey.keyZ, _A.undo, meta: true, repeats: true),
  _B(LogicalKeyboardKey.keyZ, _A.redo, meta: true, shift: true),
  _B(LogicalKeyboardKey.slash, _A.toggleHints, meta: true),
  _B(LogicalKeyboardKey.escape, _A.closeMenu),
];

/// ⌘L: the key #362 (A8) binds to [MindMapKeyAction.link] through
/// [MindMapKeyMap.shortcuts].
const mindMapLinkActivator = SingleActivator(
  LogicalKeyboardKey.keyL,
  meta: true,
);

/// The character [event] types on the selected node (R26: it replaces the
/// node's text), or null: a printable character pressed (not repeated) with
/// no ⌘ or ⌃ held.
String? mindMapTypedCharacter(KeyEvent event, HardwareKeyboard keyboard) {
  if (event is! KeyDownEvent) return null;
  if (keyboard.isMetaPressed || keyboard.isControlPressed) return null;
  final character = event.character;
  if (character == null || character.isEmpty) return null;
  for (final unit in character.runes) {
    if (unit < 0x20 || unit == 0x7f) return null;
    // The private-use range carries function and arrow keys on macOS.
    if (unit >= 0xf700 && unit <= 0xf8ff) return null;
  }
  return character;
}

/// What the map's keys act on (the desktop editing layer; the iPad's map in
/// C3, #373). It registers itself with [MindMapKeyMap.register] while it is
/// mounted under the key map.
abstract interface class MindMapKeyTarget {
  /// Whether [action] acts now. False while a node is being edited or none
  /// is selected (and, for [MindMapKeyAction.closeMenu], while no menu
  /// shows): the key then goes on, to the edit field or the host's keys.
  bool canAct(MindMapKeyAction action);

  /// Runs [action]; called only while [canAct] says it acts.
  void act(MindMapKeyAction action);

  /// Types [character] on the selected node (R26). Whether an edit started;
  /// false (the key goes on) whenever [canAct] would be false.
  bool type(String character);
}

/// The intent of a key of the map.
class MindMapKeyIntent extends Intent {
  const MindMapKeyIntent(this.action);

  final MindMapKeyAction action;
}

/// Hands each [MindMapKeyIntent] to the target registered with the key map.
class _MindMapKeyAction extends Action<MindMapKeyIntent> {
  _MindMapKeyAction(this._keys);

  final _MindMapKeyMapState _keys;

  @override
  bool isEnabled(MindMapKeyIntent intent) =>
      _keys._target?.canAct(intent.action) ?? false;

  @override
  Object? invoke(MindMapKeyIntent intent) {
    _keys._target?.act(intent.action);
    return null;
  }
}

/// The map's keys: `Shortcuts` mapping [mindMapKeyBindings] to
/// [MindMapKeyIntent]s, `Actions` handing them to the registered
/// [MindMapKeyTarget] and, outside both, typing on the selected node and
/// the swallowing of a held key's repeats.
///
/// Wrap the map's focus node with it: the keys act only while that node or
/// one under it has the focus, and an action the target disables lets its
/// key go on (to the edit field, the host's ⌘1/⌘2, the Command palette's
/// ⌘K).
///
/// Extension point: later layers add keys through [shortcuts] and
/// [actions], merged over the table, never by replacing a handler. A
/// shortcut to a [MindMapKeyIntent] reaches the target; ⌘L (#362) is
/// `{mindMapLinkActivator: MindMapKeyIntent(MindMapKeyAction.link)}`.
class MindMapKeyMap extends StatefulWidget {
  const MindMapKeyMap({
    super.key,
    this.shortcuts = const {},
    this.actions = const {},
    required this.child,
  });

  /// More keys, merged over [mindMapKeyBindings].
  final Map<ShortcutActivator, Intent> shortcuts;

  /// More actions, merged over the one for [MindMapKeyIntent].
  final Map<Type, Action<Intent>> actions;

  final Widget child;

  /// Makes [target] the one the key map above [context] hands its keys to.
  /// Gives the call that stops that (call it in `dispose`), or null when no
  /// key map is above [context].
  static VoidCallback? register(BuildContext context, MindMapKeyTarget target) {
    final keys = context
        .dependOnInheritedWidgetOfExactType<_MindMapKeyScope>()
        ?.keys;
    if (keys == null) return null;
    keys._target = target;
    return () {
      if (identical(keys._target, target)) keys._target = null;
    };
  }

  @override
  State<MindMapKeyMap> createState() => _MindMapKeyMapState();
}

class _MindMapKeyMapState extends State<MindMapKeyMap> {
  MindMapKeyTarget? _target;
  late final _action = _MindMapKeyAction(this);

  static final Map<ShortcutActivator, Intent> _table = {
    for (final b in mindMapKeyBindings) b.activator: MindMapKeyIntent(b.action),
  };

  /// The keys no shortcut took: typing on the selected node, and a held
  /// key's repeat of a key that acts once (swallowed, so it never reaches
  /// the app's own keys, such as Tab's focus traversal).
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final target = _target;
    if (target == null) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    if (event is KeyRepeatEvent) {
      for (final b in mindMapKeyBindings) {
        if (!b.repeats &&
            b.anyPress.accepts(event, keyboard) &&
            target.canAct(b.action)) {
          return KeyEventResult.handled;
        }
      }
      return KeyEventResult.ignored;
    }
    final character = mindMapTypedCharacter(event, keyboard);
    if (character != null && target.type(character)) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return _MindMapKeyScope(
      keys: this,
      child: Focus(
        debugLabel: 'mind-map-keys',
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: Shortcuts(
          debugLabel: 'mind-map-key-map',
          shortcuts: {..._table, ...widget.shortcuts},
          child: Actions(
            actions: {MindMapKeyIntent: _action, ...widget.actions},
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

class _MindMapKeyScope extends InheritedWidget {
  const _MindMapKeyScope({required this.keys, required super.child});

  final _MindMapKeyMapState keys;

  @override
  bool updateShouldNotify(_MindMapKeyScope old) => !identical(old.keys, keys);
}
