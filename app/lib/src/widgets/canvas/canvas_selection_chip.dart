import 'package:material_ui/material_ui.dart';

import '../../theme/colors.dart';
import '../../theme/typography.dart';

/// The chip's text for [count] selected nodes (X1-02): `2 selected · ⌫
/// removes both`; for three or more `N selected · ⌫ removes all`.
String canvasSelectionChipText(int count) =>
    '$count selected · ⌫ removes ${count == 2 ? 'both' : 'all'}';

/// The multi-select chip (X1-02, C6): a 28 px pill. The canvas shows it for
/// two or more selected nodes, 16 px from the right and 12 px above the
/// bottom of the canvas pane.
class CanvasSelectionChip extends StatelessWidget {
  const CanvasSelectionChip({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('canvas-selection-chip'),
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 11),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: OmColors.surface4,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: OmColors.line3),
      ),
      child: Text(
        canvasSelectionChipText(count),
        maxLines: 1,
        style: OmType.mono(size: 11.5, color: OmColors.fg0, height: 1.2),
      ),
    );
  }
}
