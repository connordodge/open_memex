// The Map view's top bar (Spec #349 R10, R24, R36, L32; board D1; pack 359;
// WI #359): the breadcrumb and Text badge, the Map/Text toggle, the Layout
// menu, the Find and Export mounts (#376, #377) and the map's More menu.

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../db.dart';
import '../../mind_map/mind_map_view_state.dart';
import '../../state/mind_map_view_providers.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../editor/note_menu.dart';
import 'mind_map_glyph.dart';
import 'mind_map_mode_toggle.dart';

/// The top bar over the map (pack 359: 44 high, surface1, 1 line1 bottom
/// border).
class MindMapTopBar extends StatelessWidget {
  const MindMapTopBar({
    super.key,
    required this.title,
    required this.note,
    required this.badge,
    required this.layoutStyle,
    required this.canWrite,
    required this.onLayout,
    required this.onMode,
    this.actions = const [],
  });

  final String title;

  /// The note the More menu acts on (null while it is not loaded).
  final Note? note;

  /// The Text badge, when the body has text outside the list (R10).
  final Widget? badge;
  final MindMapLayoutStyle layoutStyle;

  /// False on a vault that can't be written: the Layout menu is disabled.
  final bool canWrite;
  final ValueChanged<MindMapLayoutStyle> onLayout;
  final ValueChanged<MindMapViewMode> onMode;

  /// Buttons between Layout and More (Find #376, Export #377), each 28×28.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('mind-map-top-bar'),
    height: 44,
    decoration: BoxDecoration(
      color: OmColors.surface1,
      border: Border(bottom: BorderSide(color: OmColors.line1)),
    ),
    padding: const EdgeInsets.only(left: 20, right: 14),
    child: Row(
      children: [
        Flexible(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: 'mind maps / ',
                  style: OmType.mono(
                    size: 12,
                    height: 1.2,
                    color: OmColors.fg2,
                  ),
                ),
                TextSpan(
                  text: title,
                  style: OmType.mono(
                    size: 12,
                    height: 1.2,
                    color: OmColors.fg0,
                  ),
                ),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (badge case final badge?) ...[const SizedBox(width: 8), badge],
        const Spacer(),
        const SizedBox(width: 12),
        MindMapModeToggle(mode: MindMapViewMode.map, onChanged: onMode),
        const SizedBox(width: 8),
        MindMapLayoutButton(
          style: layoutStyle,
          enabled: canWrite,
          onChanged: onLayout,
        ),
        for (final action in actions) ...[const SizedBox(width: 8), action],
        const SizedBox(width: 8),
        NoteMenuButton(note: note, mindMap: true),
      ],
    ),
  );
}

/// `Layout · Balanced` / `Layout · Right` (Key `mind-map-layout-button`):
/// opens a menu with `Balanced` and `Right` (Keys `mind-map-layout-balanced`
/// and `mind-map-layout-right`), the active one checked (R36).
class MindMapLayoutButton extends StatelessWidget {
  const MindMapLayoutButton({
    super.key,
    required this.style,
    required this.enabled,
    required this.onChanged,
  });

  final MindMapLayoutStyle style;
  final bool enabled;
  final ValueChanged<MindMapLayoutStyle> onChanged;

  static String nameOf(MindMapLayoutStyle style) => switch (style) {
    MindMapLayoutStyle.balanced => 'Balanced',
    MindMapLayoutStyle.right => 'Right',
  };

  @override
  Widget build(BuildContext context) => MenuAnchor(
    alignmentOffset: const Offset(0, 4),
    style: MenuStyle(
      backgroundColor: const WidgetStatePropertyAll(OmColors.surface3),
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 4)),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(9),
          side: BorderSide(color: OmColors.line3),
        ),
      ),
    ),
    menuChildren: [
      for (final option in MindMapLayoutStyle.values)
        MenuItemButton(
          key: Key('mind-map-layout-${option.name}'),
          style: const ButtonStyle(
            minimumSize: WidgetStatePropertyAll(Size(232, 30)),
          ),
          trailingIcon: option == style
              ? const Icon(LucideIcons.check, size: 14, color: OmColors.accent)
              : null,
          onPressed: () => onChanged(option),
          child: Text(
            nameOf(option),
            style: OmType.sans(size: 12.5, height: 1.2, color: OmColors.fg0),
          ),
        ),
    ],
    builder: (context, controller, _) => _button(controller),
  );

  Widget _button(MenuController controller) {
    final VoidCallback? toggle = enabled
        ? () => controller.isOpen ? controller.close() : controller.open()
        : null;
    return Semantics(
      key: const Key('mind-map-layout-button'),
      container: true,
      button: true,
      enabled: enabled,
      onTap: toggle,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: toggle,
          child: Container(
            height: 28,
            padding: const EdgeInsets.only(left: 9, right: 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: OmColors.line2),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Layout · ${nameOf(style)}',
                  style: OmType.sans(
                    size: 12.5,
                    height: 1.2,
                    color: enabled ? OmColors.fg1 : OmColors.fg3,
                  ),
                ),
                const SizedBox(width: 6),
                MindMapGlyph(
                  LucideIcons.chevronDown,
                  size: 12,
                  color: enabled ? OmColors.fg1 : OmColors.fg3,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
