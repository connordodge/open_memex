// The Map/Text toggle (Spec #349 TD7, TD13; boards D1, D3-15; pack 359;
// WI #359): `Map ⌘1` / `Text ⌘2`, in the Map view's top bar and in Text
// view's editor toolbar. Segments keyed `mind-map-mode-map` and
// `mind-map-mode-text`.

import 'package:material_ui/material_ui.dart';

import '../../state/mind_map_view_providers.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import 'mind_map_pressable.dart';

/// The two-segment toggle showing [mode] as active; [onChanged] switches.
class MindMapModeToggle extends StatelessWidget {
  const MindMapModeToggle({
    super.key,
    required this.mode,
    required this.onChanged,
  });

  final MindMapViewMode mode;
  final ValueChanged<MindMapViewMode> onChanged;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('mind-map-mode-toggle'),
    // At least the board's 26; taller with a larger text scale (R91).
    constraints: const BoxConstraints(minHeight: 26),
    padding: const EdgeInsets.all(2),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: OmColors.line2),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _Segment(
          key: const Key('mind-map-mode-map'),
          label: 'Map',
          digit: '1',
          active: mode == MindMapViewMode.map,
          onTap: () => onChanged(MindMapViewMode.map),
        ),
        const SizedBox(width: 0.9),
        _Segment(
          key: const Key('mind-map-mode-text'),
          label: 'Text',
          digit: '2',
          active: mode == MindMapViewMode.text,
          onTap: () => onChanged(MindMapViewMode.text),
        ),
      ],
    ),
  );
}

class _Segment extends StatelessWidget {
  const _Segment({
    super.key,
    required this.label,
    required this.digit,
    required this.active,
    required this.onTap,
  });

  final String label;
  final String digit;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: active,
    onTap: onTap,
    child: MindMapPressable(
      radius: 4,
      onTap: onTap,
      child: Container(
        // The board's 60.7 × 20 at least; wider and taller with a larger
        // text scale (R91).
        constraints: const BoxConstraints(minWidth: 60.7, minHeight: 20),
        decoration: BoxDecoration(
          color: active ? OmColors.surface4 : null,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: OmType.sans(
                    size: 12.5,
                    height: 1.2,
                    color: active ? OmColors.fg0 : OmColors.fg2,
                  ),
                ),
                const SizedBox(width: 4),
                MindMapKeyHint(digit),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// A key hint `⌘<key>` (pack 359: `⌘` and the key 10.5 in fg2).
class MindMapKeyHint extends StatelessWidget {
  const MindMapKeyHint(this.keyLabel, {super.key, this.color = OmColors.fg2});

  final String keyLabel;
  final Color color;

  @override
  Widget build(BuildContext context) => Text(
    '⌘$keyLabel',
    style: OmType.mono(size: 10.5, height: 1.2, color: color),
  );
}
