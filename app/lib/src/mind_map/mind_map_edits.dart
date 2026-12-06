// Pure-Dart mind map edit commands: the only writer of map bodies and view
// state (Spec #349 R7, R9, R12, R13, R16, R17, R28, R29, R36, R44, R46, R47,
// R64, R71, TD3; rulings D1, D2, D4; WI #356). No Flutter imports, no dart:ui.
//
// SKELETON (test author, red mode): signatures only, no behaviour.

import 'mind_map_document.dart';
import 'mind_map_view_state.dart';

/// Why a command or a Move… action does nothing (R29, R36, R64, R71).
enum MindMapRefusal {
  /// The target is the node itself or inside its subtree (R71).
  ownBranch,

  /// Side switching is off in Right layout (R36).
  rightLayout,

  /// The command does nothing on the central node (R14, R29).
  centralNode,

  /// Indent needs a sibling above.
  noSiblingAbove,

  /// Outdent of a main branch.
  alreadyMainBranch,

  /// Move up of a first sibling.
  alreadyFirst,

  /// Move down of a last sibling.
  alreadyLast,

  /// Switch side of a node that is not a main branch.
  mainBranchesOnly,
}

/// The result of [applyMindMapCommand].
class MindMapEdit {
  const MindMapEdit({
    required this.body,
    required this.viewState,
    required this.selection,
    required this.changed,
    this.refusal,
  });

  /// The new body (the old one when [changed] is false).
  final String body;

  /// The new view state, always `forDocument` of the new document.
  final MindMapViewState viewState;

  /// The index path to select in the new document; `[]` is the central node.
  final List<int> selection;

  /// False when nothing happens.
  final bool changed;

  /// Why nothing happens, when the UI shows a reason.
  final MindMapRefusal? refusal;
}

/// An edit command. Paths are index paths of the document it applies to.
sealed class MindMapCommand {
  const MindMapCommand();
}

/// Replace the node's first-line text (R7).
final class SetText extends MindMapCommand {
  const SetText(this.path, this.text);
  final List<int> path;
  final String text;
}

/// New last child with empty text.
final class AddChild extends MindMapCommand {
  const AddChild(this.path);
  final List<int> path;
}

/// New sibling below, empty text.
final class AddSiblingBelow extends MindMapCommand {
  const AddSiblingBelow(this.path);
  final List<int> path;
}

/// New sibling above, empty text.
final class AddSiblingAbove extends MindMapCommand {
  const AddSiblingAbove(this.path);
  final List<int> path;
}

/// New last main branch.
final class AddMainBranch extends MindMapCommand {
  const AddMainBranch();
}

/// New empty node between the node and its parent.
final class AddParent extends MindMapCommand {
  const AddParent(this.path);
  final List<int> path;
}

/// Remove the node with its continuation lines and descendants.
final class Delete extends MindMapCommand {
  const Delete(this.path);
  final List<int> path;
}

/// Remove the node and its continuation lines; its children move up.
final class DeleteKeepChildren extends MindMapCommand {
  const DeleteKeepChildren(this.path);
  final List<int> path;
}

/// Swap with the sibling above.
final class MoveUp extends MindMapCommand {
  const MoveUp(this.path);
  final List<int> path;
}

/// Swap with the sibling below.
final class MoveDown extends MindMapCommand {
  const MoveDown(this.path);
  final List<int> path;
}

/// Become the last child of the sibling above.
final class Indent extends MindMapCommand {
  const Indent(this.path);
  final List<int> path;
}

/// Become the sibling right after the parent.
final class Outdent extends MindMapCommand {
  const Outdent(this.path);
  final List<int> path;
}

/// Write a main branch's side override.
final class SetSide extends MindMapCommand {
  const SetSide(this.path, this.side);
  final List<int> path;
  final MindMapSide side;
}

/// Become the last child of [target].
final class MoveInto extends MindMapCommand {
  const MoveInto(this.path, this.target);
  final List<int> path;
  final List<int> target;
}

/// Re-parent or reorder to the sibling slot [index] of [parent].
final class MoveTo extends MindMapCommand {
  const MoveTo(this.path, this.parent, this.index, {this.side});
  final List<int> path;
  final List<int> parent;
  final int index;
  final MindMapSide? side;
}

/// Fold or unfold the node.
final class ToggleFold extends MindMapCommand {
  const ToggleFold(this.path);
  final List<int> path;
}

/// Fold or unfold the node's siblings, itself included.
final class FoldSiblings extends MindMapCommand {
  const FoldSiblings(this.path);
  final List<int> path;
}

/// Write the layout style.
final class SetLayout extends MindMapCommand {
  const SetLayout(this.style);
  final MindMapLayoutStyle style;
}

/// Add or remove the task box.
final class ToggleTask extends MindMapCommand {
  const ToggleTask(this.path);
  final List<int> path;
}

/// Complete or un-complete a task.
final class ToggleDone extends MindMapCommand {
  const ToggleDone(this.path);
  final List<int> path;
}

/// Make the node text a link to [title] (R44).
final class Link extends MindMapCommand {
  const Link(this.path, this.title);
  final List<int> path;
  final String title;
}

/// Make the node `[[title]]` (R46).
final class TurnIntoNote extends MindMapCommand {
  const TurnIntoNote(this.path, this.title);
  final List<int> path;
  final String title;
}

/// Applies [command] to [doc] with [viewState].
MindMapEdit applyMindMapCommand(
  MindMapDocument doc,
  MindMapViewState viewState,
  MindMapCommand command,
) => const MindMapEdit(
  body: '',
  viewState: MindMapViewState(),
  selection: [],
  changed: false,
);

/// The body of the note Turn into note creates from the node at [path]
/// (R46).
String turnIntoNoteBody(MindMapDocument doc, List<int> path) => '';

/// One Move… action's availability (R64).
class MindMapMoveOption {
  const MindMapMoveOption({required this.enabled, this.target, this.reason});

  final bool enabled;

  /// The node above (Move up), below (Move down), the node it goes into
  /// (Indent), or the parent it goes after (Outdent).
  final MindMapNode? target;

  /// Why it is disabled.
  final MindMapRefusal? reason;
}

/// The Move… actions for one node (R64).
class MindMapMoveOptions {
  const MindMapMoveOptions({
    required this.moveUp,
    required this.moveDown,
    required this.indent,
    required this.outdent,
    required this.switchSide,
  });

  final MindMapMoveOption moveUp;
  final MindMapMoveOption moveDown;
  final MindMapMoveOption indent;
  final MindMapMoveOption outdent;
  final MindMapMoveOption switchSide;
}

/// The Move… actions for the node at [path]; [currentSide] is its side in
/// the current layout (A3).
MindMapMoveOptions moveOptions(
  MindMapDocument doc,
  MindMapViewState viewState,
  List<int> path, {
  required MindMapSide currentSide,
}) => const MindMapMoveOptions(
  moveUp: MindMapMoveOption(enabled: false),
  moveDown: MindMapMoveOption(enabled: false),
  indent: MindMapMoveOption(enabled: false),
  outdent: MindMapMoveOption(enabled: false),
  switchSide: MindMapMoveOption(enabled: false),
);
