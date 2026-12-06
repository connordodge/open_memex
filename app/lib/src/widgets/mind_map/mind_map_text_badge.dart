// The Text badge and its tooltip (Spec #349 R10, L26; board D3-14; pack
// 359; WI #359): a `Text` chip after the breadcrumb when the body holds text
// outside the list. Key `mind-map-text-badge`.

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../mind_map/mind_map_document.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import 'mind_map_glyph.dart';
import 'mind_map_pressable.dart';
import 'mind_map_reveal.dart';

/// The `Text` chip (pack 359: 22 high, r4, surface4, 1 accentSoft border,
/// 11 px `align-left` glyph, `Text` Mono 11 fg1). [onHover] reports the
/// pointer entering (true) and leaving (false); [onTap] opens Text view.
class MindMapTextBadge extends StatelessWidget {
  const MindMapTextBadge({
    super.key,
    required this.onTap,
    required this.onHover,
  });

  final VoidCallback onTap;
  final ValueChanged<bool> onHover;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: 'Text outside the list',
    excludeSemantics: true,
    onTap: onTap,
    child: MouseRegion(
      onEnter: (_) => onHover(true),
      onExit: (_) => onHover(false),
      child: MindMapPressable(
        key: const Key('mind-map-text-badge'),
        radius: 4,
        onTap: onTap,
        child: Container(
          // The board's 22 high at least (R91).
          constraints: const BoxConstraints(minHeight: 22),
          padding: const EdgeInsets.only(left: 7, right: 7),
          decoration: BoxDecoration(
            color: OmColors.surface4,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: OmColors.accentSoft),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const MindMapGlyph(
                LucideIcons.alignLeft,
                size: 11,
                color: OmColors.fg1,
              ),
              const SizedBox(width: 4),
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text(
                  'Text',
                  style: OmType.mono(
                    size: 11,
                    height: 1.2,
                    color: OmColors.fg1,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// The badge's tooltip card (pack 359: 292 wide, surface4, 1 line2, r6,
/// shadow, pad 11): what is off the map and the way to it.
class MindMapTextBadgeTooltip extends StatelessWidget {
  const MindMapTextBadgeTooltip({
    super.key,
    required this.offMap,
    required this.onShowText,
  });

  final MindMapOffMap offMap;
  final VoidCallback onShowText;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('mind-map-text-badge-tooltip'),
    width: 292,
    padding: const EdgeInsets.fromLTRB(10, 8, 10, 7),
    decoration: BoxDecoration(
      color: OmColors.surface4,
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: OmColors.line2),
      boxShadow: const [
        BoxShadow(
          color: OmColors.menuShadow,
          offset: Offset(0, 8),
          blurRadius: 20,
        ),
      ],
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'This note has text outside the list',
          style: OmType.sans(size: 12, height: 1.45, color: OmColors.fg0),
        ),
        const SizedBox(height: 4),
        Text(
          mindMapOffMapSentence(offMap),
          style: OmType.sans(size: 12, height: 1.45, color: OmColors.fg1),
        ),
        const SizedBox(height: 6),
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            key: const Key('mind-map-text-badge-show'),
            behavior: HitTestBehavior.opaque,
            onTap: onShowText,
            child: Text(
              'Show in Text view · ⌘2',
              style: OmType.sans(
                size: 12,
                height: 1.45,
                color: OmColors.accent,
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
