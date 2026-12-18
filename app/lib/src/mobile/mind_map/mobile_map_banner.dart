// The phone map's conflict banner (WI #372, Spec #349 R52; board D3-17, the
// look shared with the desktop; pack 372 "Conflict banner", phone fit), Key
// `mobile-map-conflict`, with `Resolve in Text view`
// (`mobile-map-conflict-resolve`) and `Reload` (`mobile-map-conflict-reload`).
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/colors.dart';
import '../../theme/typography.dart';

/// The banner naming [name], the node another device changed (dangerBg,
/// 1 dangerLine, r6, pad 13). Its buttons sit side by side and wrap to two
/// rows when the width or the text scale leaves no room.
class MobileMapBanner extends StatelessWidget {
  const MobileMapBanner({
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
    key: const Key('mobile-map-conflict'),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: OmColors.dangerBg,
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: OmColors.dangerLine),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 2),
          child: Icon(
            LucideIcons.triangleAlert,
            size: 14,
            color: OmColors.danger,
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
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _BannerButton(
                    key: const Key('mobile-map-conflict-resolve'),
                    label: 'Resolve in Text view',
                    onTap: onResolve,
                  ),
                  _BannerButton(
                    key: const Key('mobile-map-conflict-reload'),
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
  );
}

/// A banner button: 36 high for touch, r6, 1 `line3`, 12.5 `fg0`.
class _BannerButton extends StatelessWidget {
  const _BannerButton({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    label: label,
    excludeSemantics: true,
    onTap: onTap,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 36),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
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
