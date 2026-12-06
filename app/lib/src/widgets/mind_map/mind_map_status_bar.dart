// The Map view's status bar (Spec #349 R26, R52; boards D1, D2; pack 359;
// WI #359), Key `mind-map-status-bar`: `<status> · mind map · <n> nodes`
// (`1 node` for one, pack 360).

import 'package:material_ui/material_ui.dart';

import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';

/// The status word and its colour: the note editor's save labels, `editing`
/// while a node is edited (R26). A conflict or a failed save outranks
/// editing.
(String, Color) mindMapStatusLabel(
  SaveStatus status, {
  required bool editing,
}) => switch (status) {
  SaveStatus.conflict => ('conflict', OmColors.danger),
  SaveStatus.error => ('save failed', OmColors.danger),
  _ when editing => ('editing', OmColors.fg1),
  SaveStatus.idle => ('idle', OmColors.fg3),
  SaveStatus.dirty => ('unsaved', OmColors.warn),
  SaveStatus.saving => ('saving…', OmColors.fg2),
  SaveStatus.clean => ('saved', OmColors.accent),
};

/// `1 node` for one, `<n> nodes` otherwise (pack 360).
String mindMapNodeCountLabel(int count) =>
    count == 1 ? '1 node' : '$count nodes';

/// The bar under the map (pack 359: 26 high, surface1, 1 line1 top border;
/// 6 px dot at x16, the status word at x30, then the rest in fg2).
class MindMapStatusBar extends StatelessWidget {
  const MindMapStatusBar({
    super.key,
    required this.status,
    required this.editing,
    required this.nodeCount,
    this.trailing,
  });

  final SaveStatus status;
  final bool editing;

  /// Every node, the central node and folded ones included (FA1).
  final int nodeCount;

  /// The right-hand hint (#360).
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final (label, color) = mindMapStatusLabel(status, editing: editing);
    final mono = OmType.mono(size: 11, height: 1.2, color: OmColors.fg2);
    return Container(
      key: const Key('mind-map-status-bar'),
      height: 26,
      padding: const EdgeInsets.only(left: 16, right: 15),
      decoration: BoxDecoration(
        color: OmColors.surface1,
        border: Border(top: BorderSide(color: OmColors.line1)),
      ),
      child: Row(
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Text(label, style: mono.copyWith(color: color)),
          Text(
            ' · mind map · ${mindMapNodeCountLabel(nodeCount)}',
            style: mono,
          ),
          const Spacer(),
          ?trailing,
        ],
      ),
    );
  }
}
