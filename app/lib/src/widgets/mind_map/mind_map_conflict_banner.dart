// The conflict banner over the map (Spec #349 R52; board D3-17; pack 359;
// WI #359), Key `mind-map-conflict-banner`, with `Resolve in Text view`
// (`mind-map-conflict-resolve`) and `Reload` (`mind-map-conflict-reload`).

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/colors.dart';
import '../../theme/typography.dart';
import 'mind_map_glyph.dart';
import 'mind_map_pressable.dart';

/// The banner naming [name], the node (or the map title) another device
/// changed (pack 359: dangerBg, 1 dangerLine, r6, pad 13).
class MindMapConflictBanner extends StatelessWidget {
  const MindMapConflictBanner({
    super.key,
    required this.name,
    required this.onResolve,
    required this.onReload,
  });

  final String name;
  final VoidCallback onResolve;
  final VoidCallback onReload;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('mind-map-conflict-banner'),
    // The board's 96.13 high at least; the lines wrap and the banner grows
    // with a long name, a narrow window or a larger text scale (R91).
    constraints: const BoxConstraints(minHeight: 96.13),
    padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
    decoration: BoxDecoration(
      color: OmColors.dangerBg,
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: OmColors.dangerLine),
    ),
    child: IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 3),
            child: Align(
              alignment: Alignment.topLeft,
              widthFactor: 1,
              child: MindMapGlyph(
                LucideIcons.triangleAlert,
                color: OmColors.danger,
              ),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Not saved: “$name” changed on another device',
                  style: OmType.sans(
                    size: 13,
                    height: 1.4,
                    color: OmColors.danger,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Both edits touched the same line. Your change is kept here '
                  'until you choose.',
                  style: OmType.sans(
                    size: 12.5,
                    height: 1.4,
                    color: OmColors.fg1,
                  ),
                ),
                const SizedBox(height: 8),
                const Spacer(),
                Row(
                  children: [
                    _BannerButton(
                      key: const Key('mind-map-conflict-resolve'),
                      label: 'Resolve in Text view',
                      onTap: onResolve,
                    ),
                    const SizedBox(width: 8),
                    _BannerButton(
                      key: const Key('mind-map-conflict-reload'),
                      label: 'Reload',
                      onTap: onReload,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _BannerButton extends StatelessWidget {
  const _BannerButton({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    onTap: onTap,
    child: MindMapPressable(
      radius: 5,
      onTap: onTap,
      child: Container(
        // The board's 28 high at least (R91).
        constraints: const BoxConstraints(minHeight: 28),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: OmColors.line3),
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Text(
            label,
            style: OmType.sans(size: 12.5, height: 1.2, color: OmColors.fg0),
          ),
        ),
      ),
    ),
  );
}
