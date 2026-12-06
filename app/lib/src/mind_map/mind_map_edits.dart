// Pure-Dart mind map edit commands: the only writer of map bodies and view
// state (Spec #349 R7, R9, R12, R13, R16, R17, R28, R29, R36, R44, R46, R47,
// R64, R71, TD3; rulings D1, D2, D4; WI #356). No Flutter imports, no dart:ui.
//
// An edit works on the body's lines: lines of items it doesn't change keep
// their bytes and their place, so paragraphs, headings, tables, code, the
// YAML block, the Note footer and Auto-added links never move (R9). Moved
// and created items follow `list_indent.dart`'s rules (R12), re-implemented
// here over A1's spans (D1). The view state follows each node through the
// edit (TD3) and is `forDocument` of the new document (D4).

import 'dart:math' show max;

import '../editor/auto_added_links.dart';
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
///
/// A command that does nothing returns `changed: false` with [doc]'s body
/// and [viewState] unchanged; otherwise the result's view state is
/// `forDocument` of the new body (R17, D4).
MindMapEdit applyMindMapCommand(
  MindMapDocument doc,
  MindMapViewState viewState,
  MindMapCommand command,
) {
  final view = viewState.forDocument(doc);
  final path = switch (command) {
    SetText(:final path) ||
    AddChild(:final path) ||
    AddSiblingBelow(:final path) ||
    AddSiblingAbove(:final path) ||
    AddParent(:final path) ||
    Delete(:final path) ||
    DeleteKeepChildren(:final path) ||
    MoveUp(:final path) ||
    MoveDown(:final path) ||
    Indent(:final path) ||
    Outdent(:final path) ||
    SetSide(:final path) ||
    MoveInto(:final path) ||
    MoveTo(:final path) ||
    ToggleFold(:final path) ||
    FoldSiblings(:final path) ||
    ToggleTask(:final path) ||
    ToggleDone(:final path) ||
    Link(:final path) ||
    TurnIntoNote(:final path) => path,
    AddMainBranch() || SetLayout() => const <int>[],
  };
  MindMapEdit none([MindMapRefusal? refusal]) => MindMapEdit(
    body: doc.toBody(),
    viewState: viewState,
    selection: path,
    changed: false,
    refusal: refusal,
  );

  final node = _nodeAt(doc, path);
  if (node == null) return none();
  final central = path.isEmpty;
  final parent = central
      ? null
      : _nodeAt(doc, path.sublist(0, path.length - 1));
  final index = central ? 0 : path.last;
  final siblings = parent?.children ?? const <MindMapNode>[];

  // Commands that only change the view state.
  MindMapEdit viewOnly({
    MindMapLayoutStyle? layout,
    List<List<String>>? collapsed,
    Map<String, MindMapSide>? sides,
  }) {
    final next = MindMapViewState(
      layout: layout ?? view.layout,
      collapsed: collapsed ?? view.collapsed,
      sides: sides ?? view.sides,
    ).forDocument(doc);
    if (_sameJson(next, view)) return none();
    return MindMapEdit(
      body: doc.toBody(),
      viewState: next,
      selection: path,
      changed: true,
    );
  }

  switch (command) {
    case SetLayout(:final style):
      return viewOnly(layout: style);
    case ToggleFold():
      if (node.children.isEmpty) return none();
      return viewOnly(
        collapsed: view.isFolded(node)
            ? [
                for (final p in view.collapsed)
                  if (!_samePath(p, node.textPath)) p,
              ]
            : [...view.collapsed, node.textPath],
      );
    case FoldSiblings():
      if (central) return none();
      final parents = [
        for (final s in siblings)
          if (s.children.isNotEmpty) s,
      ];
      if (parents.isEmpty) return none();
      final fold = parents.any((s) => !view.isFolded(s));
      final paths = [for (final s in parents) s.textPath];
      return viewOnly(
        collapsed: [
          for (final p in view.collapsed)
            if (!paths.any((q) => _samePath(p, q))) p,
          if (fold) ...paths,
        ],
      );
    case SetSide(:final side):
      if (central) return none(MindMapRefusal.centralNode);
      if (path.length != 1) return none(MindMapRefusal.mainBranchesOnly);
      if (view.layout == MindMapLayoutStyle.right) {
        return none(MindMapRefusal.rightLayout);
      }
      return viewOnly(sides: {...view.sides, node.text: side});
    default:
      break;
  }

  // Builds the edit on [edit] of [d], a document with [doc]'s tree; a
  // result here means the command stops.
  MindMapEdit? build(MindMapDocument d, _Edit edit) {
    final node = _nodeAt(d, path)!;
    switch (command) {
      case AddMainBranch():
        edit.addNew(d.central, d.mainBranches.length);
        return null;
      case AddChild():
        edit.addNew(node, node.children.length);
        return null;
      default:
        break;
    }
    // Every other command is refused on the central node (R14, R29).
    if (central) return none(MindMapRefusal.centralNode);
    return _build(
      command,
      edit,
      d,
      view,
      node,
      _nodeAt(d, path.sublist(0, path.length - 1))!,
      index,
      none,
      viewOnly,
    );
  }

  // Lines are copied byte for byte. When siblings are indented differently,
  // that can re-parent a node (A1 parses by content column); the edit is
  // then made again after the siblings it touches are written at one indent.
  final edit = _Edit(doc, view);
  final stop = build(doc, edit);
  if (stop != null) return stop;
  final result = edit.finish(viewState);
  if (result != null) return result;
  final even = _evenIndents(doc, view, [
    for (final p in edit.touched) p.indexPath,
  ]);
  if (even == null) return none();
  final again = _Edit(even, view);
  build(even, again);
  return again.finish(viewState) ?? none();
}

/// [doc] with the children of each node at [parents] written at their first
/// sibling's indent, their subtrees shifted with them; null when that
/// changes the tree.
MindMapDocument? _evenIndents(
  MindMapDocument doc,
  MindMapViewState view,
  List<List<int>> parents,
) {
  var current = doc;
  for (final path in parents) {
    final parent = _nodeAt(current, path);
    if (parent == null || parent.children.isEmpty) continue;
    final edit = _Edit(current, view);
    final ws = edit._ws(parent.children.first);
    for (final child in parent.children) {
      if (edit._ws(child) == ws) continue;
      edit._remove(child.firstLine, child.subtreeEnd);
      edit._insert(child.firstLine, edit._moved(child, ws, child.marker));
    }
    current = MindMapDocument.parse(doc.title, edit._plainBody());
  }
  if (!_sameTree(doc.central, current.central)) return null;
  return current;
}

bool _sameTree(MindMapNode a, MindMapNode b) {
  if (a.text != b.text || a.children.length != b.children.length) {
    return false;
  }
  for (var i = 0; i < a.children.length; i++) {
    if (!_sameTree(a.children[i], b.children[i])) return false;
  }
  return true;
}

typedef _None = MindMapEdit Function([MindMapRefusal? refusal]);
typedef _ViewOnly = MindMapEdit Function({
  MindMapLayoutStyle? layout,
  List<List<String>>? collapsed,
  Map<String, MindMapSide>? sides,
});

/// Builds a node command other than AddChild and AddMainBranch on [edit];
/// returns a result when the command stops there.
MindMapEdit? _build(
  MindMapCommand command,
  _Edit edit,
  MindMapDocument doc,
  MindMapViewState view,
  MindMapNode node,
  MindMapNode parent,
  int index,
  _None none,
  _ViewOnly viewOnly,
) {
  final path = node.indexPath;
  final siblings = parent.children;
  switch (command) {
    case SetText(:final text):
      edit.setText(node, _oneLine(text));
    case ToggleTask():
      final prefix = edit.prefix(node);
      if (node.task == MindMapTask.none) {
        edit.setFirstLine(node, '$prefix[ ] ${node.text}');
      } else {
        final box = prefix.endsWith(']') ? 3 : 4;
        edit.setFirstLine(
          node,
          '${prefix.substring(0, prefix.length - box)}${node.text}',
        );
      }
    case ToggleDone():
      if (node.task == MindMapTask.none) return none();
      final prefix = edit.prefix(node);
      final at = prefix.lastIndexOf('[');
      final box = node.task == MindMapTask.open ? '[x]' : '[ ]';
      edit.setFirstLine(
        node,
        '${prefix.substring(0, at)}$box${prefix.substring(at + 3)}${node.text}',
      );
    case Link(:final title):
      // The alias of `WIKILINK_RE` holds no `[` or `]`: such text would
      // give broken markup, so Link does nothing on it.
      if (node.text.contains('[') || node.text.contains(']')) return none();
      // An empty alias makes no link: an empty node becomes `[[T]]`.
      edit.setText(
        node,
        node.text.trim().isEmpty ||
                node.text.toLowerCase() == title.toLowerCase()
            ? '[[$title]]'
            : '[[$title|${node.text}]]',
      );
    case TurnIntoNote(:final title):
      if (node.links.isNotEmpty) return none();
      edit.setText(node, '[[$title]]');
    case AddSiblingBelow():
      edit.addNew(parent, index + 1);
    case AddSiblingAbove():
      edit.addNew(parent, index);
    case AddParent():
      edit.addParent(node, parent, index);
    case Delete():
      edit.removeSubtree(node);
      edit.select = index > 0
          ? siblings[index - 1].firstLine
          : index + 1 < siblings.length
          ? siblings[index + 1].firstLine
          : _lineOf(parent);
    case DeleteKeepChildren():
      edit.deleteKeepChildren(node, parent, index);
    case MoveUp():
      if (index == 0) return none(MindMapRefusal.alreadyFirst);
      edit.swap(siblings[index - 1], node);
      edit.select = node.firstLine;
    case MoveDown():
      if (index + 1 >= siblings.length) {
        return none(MindMapRefusal.alreadyLast);
      }
      edit.swap(node, siblings[index + 1]);
      edit.select = node.firstLine;
    case Indent():
      if (index == 0) return none(MindMapRefusal.noSiblingAbove);
      final above = siblings[index - 1];
      edit.move(node, above, above.children.length);
    case Outdent():
      if (path.length == 1) return none(MindMapRefusal.alreadyMainBranch);
      final grandparent = _nodeAt(doc, path.sublist(0, path.length - 2))!;
      edit.move(node, grandparent, path[path.length - 2] + 1);
    case MoveInto(:final target):
      final into = _nodeAt(doc, target);
      if (into == null) return none();
      if (_startsWith(target, path)) return none(MindMapRefusal.ownBranch);
      if (identical(into, parent) && index + 1 == siblings.length) {
        return none();
      }
      edit.move(node, into, into.children.length);
    case MoveTo(parent: final to, index: final slot, :final side):
      final into = _nodeAt(doc, to);
      if (into == null) return none();
      if (_startsWith(to, path)) return none(MindMapRefusal.ownBranch);
      final writeSide = view.layout == MindMapLayoutStyle.right ? null : side;
      // The slot counts the children before the node leaves (lead ruling).
      var at = slot;
      if (identical(into, parent)) {
        if (at > index) at--;
        at = at.clamp(0, siblings.length - 1);
      }
      if (identical(into, parent) && at == index) {
        if (writeSide == null || path.length != 1) return none();
        return viewOnly(sides: {...view.sides, node.text: writeSide});
      }
      edit.move(node, into, at);
      if (writeSide != null) edit.side = writeSide;
    default:
      return none();
  }
  return null;
}

/// The body of the note Turn into note creates from the node at [path]
/// (R46): its continuation lines with the content-column indent removed,
/// blank lines between them kept, joined with the body's line ending; for
/// a node without continuation lines, a `# <node text>` heading and a blank
/// line, as a new note starts.
String turnIntoNoteBody(MindMapDocument doc, List<int> path) {
  final node = _nodeAt(doc, path);
  if (node == null) return '';
  if (!node.hasNote) return '# ${node.text}\n\n';
  return node.noteText.split('\n').join(_lineEnding(doc.lines));
}

/// A line written by an edit, with its terminator. [origin] is the index of
/// the line of the old body it came from, or null for a new line.
class _Out {
  _Out(this.text, [this.origin]);

  String text;
  final int? origin;
}

/// One edit of a document's lines. Positions are line indexes of the old
/// body: lines are removed, replaced in place, or inserted before a line.
class _Edit {
  _Edit(this.doc, this.view) : eol = _lineEnding(doc.lines) {
    lines = [...doc.lines];
    noFinal = lines.isNotEmpty && !lines.last.endsWith('\n');
    // Written as if terminated; the terminator comes off again at the end.
    if (noFinal) lines[lines.length - 1] += eol;
    void walk(MindMapNode parent) {
      for (final child in parent.children) {
        _parentOf[child.firstLine] = parent;
        walk(child);
      }
    }

    walk(doc.central);
  }

  final MindMapDocument doc;

  /// The parent of each node, by first line.
  final _parentOf = <int, MindMapNode>{};

  /// The parents whose children the edit removes from or adds to.
  final touched = <MindMapNode>{};

  /// The parent line ([_lineOf], or [_newLine] for a new item) a node, by
  /// old first line, ends up under, when not its old parent.
  final _expectParent = <int, int>{};

  /// The view state, resolved against [doc].
  final MindMapViewState view;
  final String eol;
  late final List<String> lines;
  late final bool noFinal;

  final _removed = <int>{};
  final _replaced = <int, String>{};
  final _inserts = <int, List<_Out>>{};

  /// What to select: an old line index (the node whose first line it was),
  /// [_central], or a new [_Out].
  Object select = _central;

  /// The side to write for the moved node, when it ends up a main branch.
  MindMapSide? side;

  String content(int i) => _content(lines[i]);
  String terminator(int i) => lines[i].substring(content(i).length);
  bool blank(int i) => content(i).trim().isEmpty;

  /// The item's first line up to its text: indent, marker, gap, task box.
  String prefix(MindMapNode node) {
    final line = content(node.firstLine);
    return line.substring(0, line.length - node.text.length);
  }

  void setFirstLine(MindMapNode node, String line) {
    _replaced[node.firstLine] = '$line${terminator(node.firstLine)}';
    select = node.firstLine;
  }

  void setText(MindMapNode node, String text) {
    var prefix = this.prefix(node);
    // `- [ ]` with no text: the box needs its space before new text.
    if (node.task != MindMapTask.none && prefix.endsWith(']')) prefix += ' ';
    setFirstLine(node, '$prefix$text');
  }

  void _insert(int at, Iterable<_Out> out) => (_inserts[at] ??= []).addAll(out);

  void _remove(int from, int to) {
    for (var i = from; i < to; i++) {
      _removed.add(i);
    }
  }

  void removeSubtree(MindMapNode node) {
    if (_parentOf[node.firstLine] case final parent?) touched.add(parent);
    _remove(node.firstLine, node.subtreeEnd);
  }

  /// The leading whitespace of [node]'s first line.
  String _ws(MindMapNode node) =>
      content(node.firstLine)
          .substring(0, _indentLength(content(node.firstLine)));

  /// The indent of a first child of [parent]: its content column.
  String _childWs(MindMapNode parent) => parent.indexPath.isEmpty
      ? ''
      : '${_ws(parent)}${' ' * (parent.contentColumn - parent.indent)}';

  bool _allBlank(int from, int to) {
    for (var i = from; i < to; i++) {
      if (!_removed.contains(i) && !blank(i)) return false;
    }
    return true;
  }

  /// Where an item goes as child [index] of [parent], [exclude] left out of
  /// the children: the line to insert before, its indent (the siblings',
  /// else the parent's content column) and the markers around it. Null for
  /// the central node without main branches.
  ({int at, String ws, String? prev, String? next})? _slot(
    MindMapNode parent,
    int index, {
    MindMapNode? exclude,
  }) {
    final siblings = [
      for (final s in parent.children)
        if (!identical(s, exclude)) s,
    ];
    touched.add(parent);
    if (siblings.isEmpty) {
      if (parent.indexPath.isEmpty) return null;
      return (
        at: parent.subtreeEnd,
        ws: _childWs(parent),
        prev: null,
        next: null,
      );
    }
    final slot = index.clamp(0, siblings.length);
    if (slot == 0) {
      final next = siblings.first;
      return (at: next.firstLine, ws: _ws(next), prev: null, next: next.marker);
    }
    final prev = siblings[slot - 1];
    final next = slot < siblings.length ? siblings[slot] : null;
    final at = prev.subtreeEnd;
    return (
      at: at,
      ws: _ws(prev),
      prev: prev.marker,
      next: next != null && _allBlank(at, next.firstLine) ? next.marker : null,
    );
  }

  /// The markers of [node]'s siblings right above and below it, when no
  /// other block stands between.
  (String?, String?) _around(MindMapNode node, MindMapNode parent, int index) {
    final siblings = parent.children;
    final prev = index > 0 ? siblings[index - 1] : null;
    final next = index + 1 < siblings.length ? siblings[index + 1] : null;
    return (
      prev != null && _allBlank(prev.subtreeEnd, node.firstLine)
          ? prev.marker
          : null,
      next != null && _allBlank(node.subtreeEnd, next.firstLine)
          ? next.marker
          : null,
    );
  }

  /// Adds an empty item as child [index] of [parent] and selects it.
  void addNew(MindMapNode parent, int index) {
    final slot = _slot(parent, index);
    if (slot == null) return _newList();
    final item = _Out('${slot.ws}${_marker(slot.prev, slot.next)} $eol');
    _insert(slot.at, [item]);
    select = item;
  }

  /// Starts a list at the end of the map text, above the Note footer and an
  /// Auto-added links section, after one blank line (R12, L26).
  void _newList() {
    final end = _mapEnd();
    var last = end - 1;
    while (last >= 0 && blank(last)) {
      last--;
    }
    final at = last + 1;
    final item = _Out('- $eol');
    _insert(at, [
      if (last >= 0) _Out(eol),
      item,
      if (at < lines.length && !blank(at)) _Out(eol),
    ]);
    select = item;
  }

  /// The line index where the Note footer or the Auto-added links section
  /// starts, else the line count.
  int _mapEnd() {
    final body = doc.toBody();
    final footerAt = body.length - splitNoteFooter(body).footer.length;
    var end = lines.length;
    var offset = 0;
    for (var i = 0; i < doc.lines.length; i++) {
      if (offset >= footerAt) {
        end = i;
        break;
      }
      offset += doc.lines[i].length;
    }
    final section = autoAddedLinksStart([
      for (var i = 0; i < end; i++) content(i),
    ]);
    return section >= 0 ? section : end;
  }

  /// [node]'s subtree lines as an item with indent [ws] and [marker]: its
  /// continuation lines and descendants shift by the change of its content
  /// column (R12).
  List<_Out> _moved(MindMapNode node, String ws, String marker) {
    final first = content(node.firstLine);
    final oldWs = first.substring(0, _indentLength(first));
    final after = first.substring(oldWs.length + node.marker.length);
    final gap = node.contentColumn - _columns(oldWs) - node.marker.length;
    final delta = _columns(ws) + marker.length + gap - node.contentColumn;
    final markerDelta = delta - (_columns(ws) - _columns(oldWs));
    return [
      _Out('$ws$marker$after${terminator(node.firstLine)}', node.firstLine),
      for (var i = node.firstLine + 1; i < node.subtreeEnd; i++)
        _Out(
          blank(i) || delta == 0
              ? lines[i]
              : '${_shift(content(i), delta, oldWs, ws, markerDelta)}'
                    '${terminator(i)}',
          i,
        ),
    ];
  }

  /// Moves [node]'s subtree to child [index] of [parent] and selects it.
  void move(MindMapNode node, MindMapNode parent, int index) {
    _expectParent[node.firstLine] = _lineOf(parent);
    final slot = _slot(parent, index, exclude: node)!;
    removeSubtree(node);
    _insert(slot.at, _moved(node, slot.ws, _marker(slot.prev, slot.next)));
    select = node.firstLine;
  }

  /// Swaps two adjacent sibling subtrees, byte for byte; what lies between
  /// them stays in place.
  void swap(MindMapNode upper, MindMapNode lower) {
    List<_Out> verbatim(MindMapNode n) => [
      for (var i = n.firstLine; i < n.subtreeEnd; i++) _Out(lines[i], i),
    ];
    removeSubtree(upper);
    removeSubtree(lower);
    _insert(upper.firstLine, verbatim(lower));
    _insert(lower.firstLine, verbatim(upper));
  }

  /// A new empty item at [node]'s place, with [node]'s subtree as its only
  /// child; selects the new item.
  void addParent(MindMapNode node, MindMapNode parent, int index) {
    final (prev, next) = _around(node, parent, index);
    final ws = _ws(node);
    final marker = _marker(prev, next);
    final item = _Out('$ws$marker $eol');
    _expectParent[node.firstLine] = _newLine;
    removeSubtree(node);
    _insert(node.firstLine, [
      item,
      ..._moved(node, '$ws${' ' * (marker.length + 1)}', '-'),
    ]);
    select = item;
  }

  /// Removes [node] and its continuation lines; its children take its place
  /// at its depth (R28, R29).
  void deleteKeepChildren(MindMapNode node, MindMapNode parent, int index) {
    var (prev, next) = _around(node, parent, index);
    final ws = _ws(node);
    removeSubtree(node);
    for (final child in node.children) {
      _expectParent[child.firstLine] = _lineOf(parent);
      final marker = _marker(prev, next);
      _insert(node.firstLine, _moved(child, ws, marker));
      prev = marker;
    }
    final siblings = parent.children;
    select = index > 0
        ? siblings[index - 1].firstLine
        : node.children.isNotEmpty
        ? node.children.first.firstLine
        : index + 1 < siblings.length
        ? siblings[index + 1].firstLine
        : _lineOf(parent);
  }

  /// After a removed block that a blank line (or the body start) precedes,
  /// the blank lines that followed it go too, so no double gap is left.
  void _closeGaps() {
    final removed = _removed.toList()..sort();
    var k = 0;
    while (k < removed.length) {
      final start = removed[k];
      var end = start + 1;
      k++;
      while (k < removed.length && removed[k] == end) {
        end++;
        k++;
      }
      var inserted = false;
      for (var i = start; i <= end; i++) {
        if (_inserts[i]?.isNotEmpty ?? false) inserted = true;
      }
      if (inserted || (start > 0 && !blank(start - 1))) continue;
      for (var i = end; i < lines.length; i++) {
        if (_removed.contains(i) || !blank(i)) break;
        if (_inserts[i]?.isNotEmpty ?? false) break;
        _removed.add(i);
      }
    }
  }

  List<_Out> _render() => [
    for (var i = 0; i <= lines.length; i++) ...[
      ...?_inserts[i],
      if (i < lines.length && !_removed.contains(i))
        _Out(_replaced[i] ?? lines[i], i),
    ],
  ];

  /// Renumbers the numbered runs the edit touched (R12), as `list_indent`'s
  /// `renumber` does: a run with an item that is new, changed parent or
  /// changed run counts from the old first number of its first item that
  /// kept its parent, else from 1; each number keeps its zero padding.
  void _renumber(List<_Out> out) {
    final mid = MindMapDocument.parse(doc.title, _join(out));
    final oldAt = {for (final n in doc.nodes) n.firstLine: n};
    final oldParent = <int, int>{};
    void walkOld(MindMapNode parent) {
      for (final child in parent.children) {
        oldParent[child.firstLine] = _lineOf(parent);
        walkOld(child);
      }
    }

    walkOld(doc.central);
    final newParent = <MindMapNode, int>{};
    void walkNew(MindMapNode parent, int origin) {
      for (final child in parent.children) {
        newParent[child] = origin;
        walkNew(child, out[child.firstLine].origin ?? _newLine);
      }
    }

    walkNew(mid.central, _central);
    final runs = <int, List<MindMapNode>>{};
    for (final n in mid.nodes) {
      if (n.numberedRun case final run?) (runs[run.first] ??= []).add(n);
    }
    final widened = <(MindMapNode, int)>[];
    for (final members in runs.values) {
      MindMapNode? old(MindMapNode n) => oldAt[out[n.firstLine].origin];
      bool moved(MindMapNode n) {
        final o = old(n);
        return o == null || oldParent[o.firstLine] != newParent[n];
      }

      final origins = [for (final m in members) out[m.firstLine].origin];
      final touched = members.any(
        (m) => moved(m) || !_sameLines(old(m)!.numberedRun, origins),
      );
      if (!touched) continue;
      var start = 1;
      for (final m in members) {
        final run = moved(m) ? null : old(m)!.numberedRun;
        if (run != null) {
          start = int.parse(_number(oldAt[run.first]!.marker));
          break;
        }
      }
      for (final (k, m) in members.indexed) {
        final written = _number(m.marker);
        final marker =
            '${_padded(start + k, written)}'
            '${m.marker.substring(written.length)}';
        final line = out[m.firstLine];
        final ws = _indentLength(line.text);
        line.text =
            '${line.text.substring(0, ws)}$marker'
            '${line.text.substring(ws + m.marker.length)}';
        if (marker.length != m.marker.length) {
          widened.add((m, marker.length - m.marker.length));
        }
      }
    }
    // A marker that changes width (`9.` to `10.`) moves the item's content
    // column: its lines at or past that column shift with it, so its
    // children and note stay its own (R12).
    final shift = List.filled(out.length, 0);
    for (final (m, delta) in widened) {
      for (var i = m.firstLine + 1; i < m.subtreeEnd; i++) {
        final content = _content(out[i].text);
        if (content.trim().isEmpty) continue;
        final lead = content.substring(0, _indentLength(content));
        if (_columns(lead) >= m.contentColumn) shift[i] += delta;
      }
    }
    for (final (i, line) in out.indexed) {
      if (shift[i] == 0) continue;
      final content = _content(line.text);
      line.text =
          '${_shiftBy(content, shift[i])}'
          '${line.text.substring(content.length)}';
    }
  }

  /// The body with the edit applied and nothing renumbered.
  String _plainBody() {
    final out = _render();
    if (noFinal && out.isNotEmpty) out.last.text = _content(out.last.text);
    return _join(out);
  }

  /// Whether every node of [doc] that [out] keeps is a node of [next]
  /// under the parent the edit means for it.
  bool _sameStructure(List<_Out> out, MindMapDocument next) {
    final nodeLines = {for (final n in next.nodes) n.firstLine};
    for (final (i, line) in out.indexed) {
      final origin = line.origin;
      if (origin != null &&
          _parentOf.containsKey(origin) &&
          !nodeLines.contains(i)) {
        return false;
      }
    }
    var same = true;
    void walk(MindMapNode parent, int parentOrigin) {
      for (final child in parent.children) {
        final origin = out[child.firstLine].origin;
        final was = origin == null ? null : _parentOf[origin];
        if (was != null &&
            (_expectParent[origin] ?? _lineOf(was)) != parentOrigin) {
          same = false;
        }
        walk(child, origin ?? _newLine);
      }
    }

    walk(next.central, _central);
    return same;
  }

  /// The result, or null when the lines written put a node under another
  /// parent than the command means.
  MindMapEdit? finish(MindMapViewState original) {
    _closeGaps();
    final out = _render();
    _renumber(out);
    if (noFinal) {
      while (out.length > 1 && out.last.text.trim().isEmpty) {
        out.removeLast();
      }
      if (out.isNotEmpty) out.last.text = _content(out.last.text);
    }
    final body = _join(out);
    final next = MindMapDocument.parse(doc.title, body);
    if ((_removed.isNotEmpty || _inserts.isNotEmpty) &&
        !_sameStructure(out, next)) {
      return null;
    }

    final lineOfOrigin = <int, int>{
      for (final (i, line) in out.indexed) ?line.origin: i,
    };
    final newAt = {for (final n in next.nodes) n.firstLine: n};
    MindMapNode? follow(MindMapNode old) => old.indexPath.isEmpty
        ? next.central
        : newAt[lineOfOrigin[old.firstLine]];

    final collapsed = <List<String>>[];
    for (final path in view.collapsed) {
      final old = doc.nodeAtTextPath(path);
      final now = old == null ? null : follow(old);
      if (now != null) collapsed.add(now.textPath);
    }
    final sides = <String, MindMapSide>{};
    for (final MapEntry(:key, :value) in view.sides.entries) {
      final old = doc.nodeAtTextPath([key]);
      final now = old == null ? null : follow(old);
      if (now != null && now.indexPath.length == 1) sides[now.text] = value;
    }

    final target = select;
    final selectedLine = switch (target) {
      _Out() => out.indexOf(target),
      int() when target == _central => null,
      int() => lineOfOrigin[target],
      _ => null,
    };
    final selected = selectedLine == null ? null : newAt[selectedLine];
    if (side case final side? when selected != null) {
      if (selected.indexPath.length == 1) sides[selected.text] = side;
    }
    final state = MindMapViewState(
      layout: view.layout,
      collapsed: collapsed,
      sides: sides,
    ).forDocument(next);

    if (body == doc.toBody() && _sameJson(state, view)) {
      return MindMapEdit(
        body: body,
        viewState: original,
        selection: _pathOf(doc, select),
        changed: false,
      );
    }
    return MindMapEdit(
      body: body,
      viewState: state,
      selection: selected?.indexPath ?? const [],
      changed: true,
    );
  }

  /// The index path in [doc] that [select] names, for an edit that changes
  /// nothing.
  List<int> _pathOf(MindMapDocument doc, Object select) {
    for (final n in doc.nodes) {
      if (select == n.firstLine) return n.indexPath;
    }
    return const [];
  }
}

/// [_Edit.select]'s value for the central node; also its "first line".
const _central = -1;

/// A parent line index that names a new item.
const _newLine = -2;

int _lineOf(MindMapNode node) =>
    node.indexPath.isEmpty ? _central : node.firstLine;

String _join(List<_Out> out) => out.map((line) => line.text).join();

MindMapNode? _nodeAt(MindMapDocument doc, List<int> path) {
  var node = doc.central;
  for (final i in path) {
    if (i < 0 || i >= node.children.length) return null;
    node = node.children[i];
  }
  return node;
}

bool _startsWith(List<int> path, List<int> prefix) {
  if (path.length < prefix.length) return false;
  for (var i = 0; i < prefix.length; i++) {
    if (path[i] != prefix[i]) return false;
  }
  return true;
}

bool _samePath(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _sameLines(List<int>? run, List<int?> origins) {
  if (run == null || run.length != origins.length) return false;
  for (var i = 0; i < run.length; i++) {
    if (run[i] != origins[i]) return false;
  }
  return true;
}

bool _sameJson(MindMapViewState a, MindMapViewState b) =>
    _jsonEquals(a.toJson(), b.toJson());

bool _jsonEquals(Object? a, Object? b) {
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    final ak = a.keys.toList();
    final bk = b.keys.toList();
    for (var i = 0; i < ak.length; i++) {
      if (ak[i] != bk[i] || !_jsonEquals(a[ak[i]], b[bk[i]])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_jsonEquals(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

/// [text] with each `\r\n`, `\n` or `\r` written as one space (R7).
String _oneLine(String text) =>
    text.replaceAll('\r\n', ' ').replaceAll('\n', ' ').replaceAll('\r', ' ');

/// The body's line ending: its first line's terminator, else `\n`.
String _lineEnding(List<String> lines) {
  for (final line in lines) {
    if (line.endsWith('\r\n')) return '\r\n';
    if (line.endsWith('\n')) return '\n';
  }
  return '\n';
}

/// [line] without its terminator.
String _content(String line) {
  if (line.endsWith('\r\n')) return line.substring(0, line.length - 2);
  if (line.endsWith('\n')) return line.substring(0, line.length - 1);
  return line;
}

const _bullets = {'-', '*', '+'};

bool _isNumbered(String marker) => !_bullets.contains(marker);

/// The number of a numbered marker, as written (`09` of `09.`).
String _number(String marker) => marker.substring(0, marker.length - 1);

/// The marker of an item placed after [prev] and before [next] (R12): the
/// next number of a numbered run with its delimiter, else `-`.
String _marker(String? prev, String? next) {
  if (prev != null && _isNumbered(prev)) {
    final number = _number(prev);
    return '${_padded(int.parse(number) + 1, number)}'
        '${prev.substring(number.length)}';
  }
  if (next != null && _isNumbered(next)) return next;
  return '-';
}

/// [value] zero-padded to the width of [written] when that has a leading
/// zero, else plain (as `list_indent.dart` writes numbers).
String _padded(int value, String written) =>
    written.startsWith('0') ? '$value'.padLeft(written.length, '0') : '$value';

/// The code units of [content]'s leading spaces and tabs.
int _indentLength(String content) {
  var i = 0;
  while (i < content.length &&
      (content.codeUnitAt(i) == 0x20 || content.codeUnitAt(i) == 0x09)) {
    i++;
  }
  return i;
}

/// The columns of the whitespace [ws] (a tab counts 4).
int _columns(String ws) {
  var columns = 0;
  for (final c in ws.codeUnits) {
    columns += c == 0x09 ? 4 : 1;
  }
  return columns;
}

/// A line of a moved subtree, its indent shifted by [delta] columns. A line
/// under the item's own indent [oldWs] keeps its whitespace past it, with
/// [ws] in its place and [markerDelta] spaces added or taken; any other line
/// gets spaces.
String _shift(
  String content,
  int delta,
  String oldWs,
  String ws,
  int markerDelta,
) {
  final length = _indentLength(content);
  final lead = content.substring(0, length);
  final text = content.substring(length);
  if (lead.startsWith(oldWs)) {
    final rest = lead.substring(oldWs.length);
    if (markerDelta >= 0) return '$ws$rest${' ' * markerDelta}$text';
    if (rest.endsWith(' ' * -markerDelta)) {
      return '$ws${rest.substring(0, rest.length + markerDelta)}$text';
    }
  }
  return '${' ' * max(0, _columns(lead) + delta)}$text';
}

/// [content] with its indent moved [delta] columns: spaces added after
/// its leading whitespace, or taken from the end of it.
String _shiftBy(String content, int delta) {
  final length = _indentLength(content);
  final lead = content.substring(0, length);
  final text = content.substring(length);
  if (delta >= 0) return '$lead${' ' * delta}$text';
  if (lead.endsWith(' ' * -delta)) {
    return '${lead.substring(0, length + delta)}$text';
  }
  return '${' ' * max(0, _columns(lead) + delta)}$text';
}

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

/// The Move… actions for the node at [path] (R64); [currentSide] is its
/// side in the current layout (A3). Each disabled action carries its
/// reason; the central node has none enabled.
MindMapMoveOptions moveOptions(
  MindMapDocument doc,
  MindMapViewState viewState,
  List<int> path, {
  required MindMapSide currentSide,
}) {
  final node = _nodeAt(doc, path);
  if (node == null || path.isEmpty) {
    const off = MindMapMoveOption(
      enabled: false,
      reason: MindMapRefusal.centralNode,
    );
    return const MindMapMoveOptions(
      moveUp: off,
      moveDown: off,
      indent: off,
      outdent: off,
      switchSide: off,
    );
  }
  final parent = _nodeAt(doc, path.sublist(0, path.length - 1))!;
  final index = path.last;
  final siblings = parent.children;
  MindMapMoveOption to(MindMapNode target) =>
      MindMapMoveOption(enabled: true, target: target);
  MindMapMoveOption off(MindMapRefusal reason) =>
      MindMapMoveOption(enabled: false, reason: reason);
  final main = path.length == 1;
  return MindMapMoveOptions(
    moveUp: index > 0
        ? to(siblings[index - 1])
        : off(MindMapRefusal.alreadyFirst),
    moveDown: index + 1 < siblings.length
        ? to(siblings[index + 1])
        : off(MindMapRefusal.alreadyLast),
    indent: index > 0
        ? to(siblings[index - 1])
        : off(MindMapRefusal.noSiblingAbove),
    outdent: main ? off(MindMapRefusal.alreadyMainBranch) : to(parent),
    switchSide: !main
        ? off(MindMapRefusal.mainBranchesOnly)
        : viewState.layout == MindMapLayoutStyle.right
        ? off(MindMapRefusal.rightLayout)
        : const MindMapMoveOption(enabled: true),
  );
}
