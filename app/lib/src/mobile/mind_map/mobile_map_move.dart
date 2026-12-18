// The phone map's Move… sheet and the VoiceOver custom actions (WI #374, Spec
// #349 R36, R64, R89; board P3b, pack 374 "P3b Move…").
//
// Move… is the no-drag path: five rows (`Move up`, `Move down`, `Indent`,
// `Outdent`, `Switch side`), each with its target or the reason it is
// disabled. A row runs A2's command through A4's controller (one save, one
// undo step), closes the sheet, and the undo snackbar follows the new step.
// The same enabled rows are each node's custom semantics actions, announced
// `<label>, <detail>`; disabled rows are not offered (D2: no body text is
// computed here).
import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../mind_map/mind_map_document.dart';
import '../../mind_map/mind_map_edits.dart';
import '../../mind_map/mind_map_layout.dart';
import '../../mind_map/mind_map_view_state.dart';
import '../../state/mind_map_controller.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../../widgets/mind_map/mind_map_glyph.dart';
import '../editor/mobile_editor.dart' show mobileEditorReadOnlyProvider;
import 'mobile_map_menus.dart';

/// One Move… row: its Key, glyph, label and detail (the target, or why it
/// is disabled), and the command it runs (null: disabled).
@immutable
class MobileMapMoveRow {
  const MobileMapMoveRow({
    required this.key,
    required this.icon,
    required this.label,
    required this.detail,
    this.command,
  });

  final Key key;
  final IconData icon;
  final String label;
  final String detail;
  final MindMapCommand? command;

  bool get enabled => command != null;
}

/// The node at index path [path] of [doc], or null.
MindMapNode? mobileMapNodeAt(MindMapDocument doc, List<int> path) {
  var node = doc.central;
  for (final i in path) {
    if (i < 0 || i >= node.children.length) return null;
    node = node.children[i];
  }
  return node;
}

/// Node [path] of [doc] again after an await: [path] itself while the node
/// there still has [textPath] (siblings may share a text, so the first
/// match would be the wrong one), else the first node with [textPath] (the
/// node moved), or null when it is gone.
List<int>? mobileMapRefind(
  MindMapDocument doc,
  List<int> path,
  List<String> textPath,
) {
  final at = mobileMapNodeAt(doc, path);
  if (at != null && listEquals(at.textPath, textPath)) return path;
  return doc.nodeAtTextPath(textPath)?.indexPath;
}

/// The role a node at [depth] lays out in.
MindMapRole mobileMapRoleAt(int depth) => switch (depth) {
  0 => MindMapRole.central,
  1 => MindMapRole.mainBranch,
  _ => MindMapRole.node,
};

/// [node]'s text as the map shows it.
String mobileMapNodeName(MindMapNode node) =>
    mindMapDisplayText(node, mobileMapRoleAt(node.indexPath.length));

/// The layout's sides and branch colours of [doc] in [viewState], with no
/// text measured: neither depends on card sizes (R35, R36).
MindMapLayout mobileMapPlainLayout(
  MindMapDocument doc,
  MindMapViewState viewState,
) => layoutMindMap(
  doc,
  viewState.forDocument(doc),
  MindMapMetrics.phone,
  MindMapMeasurer((_, _) => const Size(1, 1)),
);

/// The side main branch [path] grows on in [viewState].
MindMapSide mobileMapSideOf(
  MindMapDocument doc,
  MindMapViewState viewState,
  List<int> path,
) {
  final key = path.isEmpty ? 'c' : path.join('.');
  return mobileMapPlainLayout(doc, viewState).nodes[key]?.side ??
      MindMapSide.right;
}

/// The five Move… rows of node [path] (pack 374 P3b), [side] being the side
/// it grows on. None for the central node.
List<MobileMapMoveRow> mobileMapMoveRows(
  MindMapDocument doc,
  MindMapViewState viewState,
  List<int> path, {
  required MindMapSide side,
}) {
  final node = mobileMapNodeAt(doc, path);
  if (path.isEmpty || node == null) return const [];
  final parent = mobileMapNodeAt(doc, path.sublist(0, path.length - 1))!;
  final siblings = parent.children;
  final i = path.last;
  final above = i > 0 ? siblings[i - 1] : null;
  final below = i + 1 < siblings.length ? siblings[i + 1] : null;
  final main = path.length == 1;
  final other = side == MindMapSide.right
      ? MindMapSide.left
      : MindMapSide.right;
  final right = viewState.layout == MindMapLayoutStyle.right;
  return [
    MobileMapMoveRow(
      key: const Key('mobile-map-move-up'),
      icon: LucideIcons.arrowUp,
      label: 'Move up',
      detail: above == null
          ? 'already first'
          : 'above ${mobileMapNodeName(above)}',
      command: above == null ? null : MoveUp(path),
    ),
    MobileMapMoveRow(
      key: const Key('mobile-map-move-down'),
      icon: LucideIcons.arrowDown,
      label: 'Move down',
      detail: below == null
          ? 'already last'
          : 'below ${mobileMapNodeName(below)}',
      command: below == null ? null : MoveDown(path),
    ),
    MobileMapMoveRow(
      key: const Key('mobile-map-move-indent'),
      icon: LucideIcons.listIndentIncrease,
      label: 'Indent',
      detail: above == null
          ? 'no sibling above'
          : 'into ${mobileMapNodeName(above)}',
      command: above == null ? null : Indent(path),
    ),
    MobileMapMoveRow(
      key: const Key('mobile-map-move-outdent'),
      icon: LucideIcons.listIndentDecrease,
      label: 'Outdent',
      detail: main
          ? 'already a main branch'
          : 'after ${mobileMapNodeName(parent)}',
      command: main ? null : Outdent(path),
    ),
    MobileMapMoveRow(
      key: const Key('mobile-map-move-side'),
      icon: LucideIcons.arrowRightLeft,
      label: 'Switch side',
      detail: !main
          ? 'main branches only'
          : right
          ? 'Right layout'
          : 'to the ${other.name} side',
      command: main && !right ? SetSide(path, other) : null,
    ),
  ];
}

/// The custom semantics actions of node [path] (R64, R89): one per enabled
/// Move… row, labelled `<label>, <detail>`, each running its command with
/// [run]. None for the central node.
Map<CustomSemanticsAction, VoidCallback> mobileMapMoveActions(
  MindMapDocument doc,
  MindMapViewState viewState,
  List<int> path, {
  required MindMapSide side,
  required void Function(MindMapCommand command) run,
}) => {
  for (final row in mobileMapMoveRows(doc, viewState, path, side: side))
    if (row.command case final command?)
      CustomSemanticsAction(label: '${row.label}, ${row.detail}'): () =>
          run(command),
};

/// What the Move… sheet closed with besides a command: its back control.
enum _MoveBack { back }

/// Shows node [path]'s Move… sheet over [context] (board P3b). A row runs
/// its command and closes the sheet; the back control goes back to the
/// node menu.
Future<void> showMobileMapMove(
  BuildContext context,
  String noteId,
  List<int> path,
) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final chosen = await showMobileMapSheetRoute<Object>(
    context,
    (_) => _MoveSheet(noteId: noteId, path: path),
  );
  if (chosen is MindMapCommand) {
    container.read(mindMapControllerProvider(noteId).notifier).run(chosen);
  } else if (chosen == _MoveBack.back && context.mounted) {
    unawaited(showMobileNodeMenu(context, noteId, path));
  }
}

/// The Move… sheet (pack 374 P3b): the back chevron, `Move “X”`, then one
/// card of the five rows.
class _MoveSheet extends ConsumerStatefulWidget {
  const _MoveSheet({required this.noteId, required this.path});

  final String noteId;
  final List<int> path;

  @override
  ConsumerState<_MoveSheet> createState() => _MoveSheetState();
}

class _MoveSheetState extends ConsumerState<_MoveSheet> {
  /// Set by the first choice: a second one in the same frame does nothing.
  bool _chosen = false;

  void _close(Object result) {
    if (_chosen) return;
    _chosen = true;
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final ms = ref.watch(mindMapControllerProvider(widget.noteId));
    final readOnly = ref.watch(mobileEditorReadOnlyProvider(widget.noteId));
    final node = mobileMapNodeAt(ms.doc, widget.path);
    final rows = mobileMapMoveRows(
      ms.doc,
      ms.viewState,
      widget.path,
      side: mobileMapSideOf(ms.doc, ms.viewState, widget.path),
    );
    return MobileMapMenuSheet(
      key: const Key('mobile-map-move'),
      headerHeight: 78,
      header: Stack(
        children: [
          Positioned(
            left: 8,
            top: 24,
            width: 40,
            height: 40,
            child: Semantics(
              container: true,
              button: true,
              label: 'Back',
              excludeSemantics: true,
              onTap: () => _close(_MoveBack.back),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _close(_MoveBack.back),
                child: const Center(
                  child: MindMapGlyph(
                    LucideIcons.chevronLeft,
                    size: 20,
                    color: OmColors.accent,
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 58,
            right: 16,
            // Board P3b's title top is y526.5; Sketch sets text 1 lower
            // than Flutter does.
            top: 37.5,
            child: Text(
              node == null ? '' : 'Move “${mobileMapNodeName(node)}”',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: OmType.sans(
                size: 15,
                height: 1.2,
                weight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
      groups: [
        [
          for (final row in rows)
            MobileMapMenuRow(
              rowKey: row.key,
              icon: row.icon,
              label: row.label,
              detail: row.detail,
              enabled: row.enabled && !readOnly,
              onTap: () => _close(row.command!),
            ),
        ],
      ],
    );
  }
}
