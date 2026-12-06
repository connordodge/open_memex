// The mind map key map (Spec #349 R29, R36, R43, R47, R48, TD13; rulings
// D11, D13; WI #360): platform-neutral shortcuts for a map with a node
// selected and none being edited. The desktop Map view runs it in its focus
// scope; C3 (#373) runs the same table for the iPad's hardware keyboard.
//
// Not here: ⌘L (A8, #362, through [MindMapKeyMap.link]), ⌘F/⌘G/⇧⌘G (the
// native Find route, #376, D12), ⌘1/⌘2 (A5's host) and ⌘K, which the
// Command palette keeps (`workspace.dart`, L25). Create, delete and fold
// keys ignore a held key's repeats (D13); the arrows repeat.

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

  /// ⌘L: Link… (#362 wires it; unbound until then).
  link,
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

  SingleActivator get activator => SingleActivator(
    key,
    meta: meta,
    alt: alt,
    shift: shift,
    control: control,
    includeRepeats: repeats,
  );

  /// The same keys, a held key's repeats included.
  SingleActivator get _anyPress => SingleActivator(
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
];

/// ⌘L, bound only once A8 (#362) gives [MindMapKeyMap.link].
const _linkBinding = _B(LogicalKeyboardKey.keyL, _A.link, meta: true);

/// What a key press did.
enum MindMapKeyResult {
  /// No key of the map: let it go on to the app (⌘K, Tab traversal…).
  ignored,

  /// A key of the map, acted on.
  handled,

  /// A held key's repeat of a key that acts once: swallowed.
  swallowed,
}

/// Matches key events against [mindMapKeyBindings] and typing on the
/// selected node. [link]: whether ⌘L is bound (#362).
class MindMapKeyMap {
  const MindMapKeyMap({this.link = false});

  final bool link;

  Iterable<MindMapKeyBinding> get _bindings sync* {
    yield* mindMapKeyBindings;
    if (link) yield _linkBinding;
  }

  /// The action [event] runs, or null. A held key's repeat of a key that
  /// acts once gives null and [isSwallowedRepeat] true.
  MindMapKeyAction? actionFor(KeyEvent event, HardwareKeyboard keyboard) {
    for (final b in _bindings) {
      if (b.activator.accepts(event, keyboard)) return b.action;
    }
    return null;
  }

  /// Whether [event] is a held key's repeat of a key that acts once.
  bool isSwallowedRepeat(KeyEvent event, HardwareKeyboard keyboard) {
    if (event is! KeyRepeatEvent) return false;
    for (final b in _bindings) {
      if (!b.repeats && b._anyPress.accepts(event, keyboard)) return true;
    }
    return false;
  }

  /// The character [event] types on the selected node (R26: it replaces
  /// the node's text), or null: a printable character pressed (not
  /// repeated) with no ⌘ or ⌃ held.
  static String? typed(KeyEvent event, HardwareKeyboard keyboard) {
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

  /// Runs [event] through the map: a binding's action through [run], else
  /// a typed character through [type].
  MindMapKeyResult handle(
    KeyEvent event, {
    required bool Function(MindMapKeyAction action) run,
    required bool Function(String character) type,
    HardwareKeyboard? keyboard,
  }) {
    final keys = keyboard ?? HardwareKeyboard.instance;
    final action = actionFor(event, keys);
    if (action != null) {
      return run(action) ? MindMapKeyResult.handled : MindMapKeyResult.ignored;
    }
    if (isSwallowedRepeat(event, keys)) return MindMapKeyResult.swallowed;
    final character = typed(event, keys);
    if (character != null && type(character)) return MindMapKeyResult.handled;
    return MindMapKeyResult.ignored;
  }
}

/// The key map as a Focus key handler: [MindMapKeyResult.ignored] lets the
/// event go on.
KeyEventResult mindMapKeyEventResult(MindMapKeyResult result) =>
    result == MindMapKeyResult.ignored
    ? KeyEventResult.ignored
    : KeyEventResult.handled;
