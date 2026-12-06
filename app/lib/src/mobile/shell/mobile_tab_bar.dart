import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/mobile/mobile_selection.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import 'mobile_chrome.dart';

/// A tab's label, sentence case (A1.9).
String mobileTabLabel(MobileTab tab) => switch (tab) {
  MobileTab.today => 'Today',
  MobileTab.days => 'Days',
  MobileTab.topics => 'Topics',
  MobileTab.notes => 'Notes',
  MobileTab.tags => 'Tags',
  // WI #371 skeleton: the implementer gives Maps its label.
  MobileTab.maps => '',
};

/// A tab's icon (pack 258).
IconData mobileTabIcon(MobileTab tab) => switch (tab) {
  MobileTab.today => LucideIcons.sun,
  MobileTab.days => LucideIcons.calendar,
  MobileTab.topics => LucideIcons.folderTree,
  MobileTab.notes => LucideIcons.fileText,
  MobileTab.tags => LucideIcons.hash,
  // WI #371 skeleton: the implementer gives Maps the map icon.
  MobileTab.maps => const IconData(0),
};

/// The robot Key of [tab]'s item, in the tab bar or the iPad's tab pill.
Key mobileTabKey(MobileTab tab) => Key('mobile-tab-${tab.name}');

/// Selects [tab] through `MobileSelection`.
void _select(WidgetRef ref, MobileTab tab) =>
    unawaited(ref.read(mobileSelectionProvider.notifier).selectTab(tab));

/// The bottom tab bar (one column, A1.9): `surface2` with a top hairline,
/// padded h4, five items 49 high with a 3 pt gap, then the bottom safe-area
/// inset. Each item: icon 22 and its label (Inter Tight 500 11/1.2),
/// `accent` when selected, else `fg2`. In the 200% layouts: icons only (26),
/// each still labelled for VoiceOver.
class MobileTabBar extends ConsumerWidget {
  const MobileTabBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(mobileSelectionProvider.select((s) => s.tab));
    final large = mobileLargeText(context);
    final inset = MediaQuery.paddingOf(context).bottom;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: OmColors.surface2,
        border: Border(
          top: BorderSide(color: const Color(0xFFFFFCF0).withAlpha(26)),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(4, 0, 4, inset),
        child: Row(
          children: [
            for (final (i, tab) in MobileTab.values.indexed) ...[
              if (i > 0) const SizedBox(width: 3),
              Expanded(
                child: _TabBarItem(
                  tab: tab,
                  selected: tab == selected,
                  iconOnly: large,
                  onTap: () => _select(ref, tab),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TabBarItem extends StatelessWidget {
  const _TabBarItem({
    required this.tab,
    required this.selected,
    required this.iconOnly,
    required this.onTap,
  });

  final MobileTab tab;
  final bool selected;
  final bool iconOnly;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ink = selected ? OmColors.accent : OmColors.fg2;
    final label = mobileTabLabel(tab);
    return Semantics(
      key: mobileTabKey(tab),
      container: true,
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: 49,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(mobileTabIcon(tab), size: iconOnly ? 26 : 22, color: ink),
              if (!iconOnly) ...[
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: OmType.sans(
                    size: 11,
                    height: 1.2,
                    weight: FontWeight.w500,
                    color: ink,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The iPad's floating tab pill (A5.1): 44 high, `surface3`, r22, ringed
/// `line2`, padded 4, five tabs 36 high padded h16 with a 6 pt gap: icon 16
/// and the label (Inter Tight 500 15/1.2), `fg1`, the selected one on
/// `surface5` in `accent`. Where the full pill doesn't fit (or in the 200%
/// layouts) the tabs show their icons only, each still labelled for
/// VoiceOver. Each tab's tap target takes in the pill's padding and half of
/// each gap, so it is the pill's full 44 high and at least 46 wide (Req 56)
/// while the tab draws as the board does.
class MobileTabPill extends ConsumerWidget {
  const MobileTabPill({super.key});

  static TextStyle _labelStyle(Color color) =>
      OmType.sans(size: 15, height: 1.2, weight: FontWeight.w500, color: color);

  /// The full pill's width at [context]'s text scale.
  static double _fullWidth(BuildContext context) {
    var width = 8.0 + 6.0 * (MobileTab.values.length - 1);
    for (final tab in MobileTab.values) {
      width +=
          32 +
          16 +
          6 +
          mobileTextWidth(
            context,
            mobileTabLabel(tab),
            _labelStyle(OmColors.fg1),
          );
    }
    return width;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(mobileSelectionProvider.select((s) => s.tab));
    return LayoutBuilder(
      builder: (context, constraints) {
        final iconOnly =
            mobileLargeText(context) ||
            constraints.maxWidth < _fullWidth(context);
        final last = MobileTab.values.length - 1;
        // The ring is painted inside the pill and takes no layout space.
        return SizedBox(
          height: 44,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: OmColors.surface3,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: OmColors.line2),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (i, tab) in MobileTab.values.indexed)
                  _PillTab(
                    tab: tab,
                    selected: tab == selected,
                    iconOnly: iconOnly,
                    hitPadding: EdgeInsets.fromLTRB(
                      i == 0 ? 4 : 3,
                      4,
                      i == last ? 4 : 3,
                      4,
                    ),
                    onTap: () => _select(ref, tab),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PillTab extends StatelessWidget {
  const _PillTab({
    required this.tab,
    required this.selected,
    required this.iconOnly,
    required this.hitPadding,
    required this.onTap,
  });

  final MobileTab tab;
  final bool selected;
  final bool iconOnly;

  /// The tap target's room around the drawn tab: the pill's padding and
  /// half of each gap.
  final EdgeInsets hitPadding;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ink = selected ? OmColors.accent : OmColors.fg1;
    final label = mobileTabLabel(tab);
    return Semantics(
      key: mobileTabKey(tab),
      container: true,
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: hitPadding,
          child: Container(
            height: 36,
            padding: EdgeInsets.symmetric(horizontal: iconOnly ? 12 : 16),
            decoration: BoxDecoration(
              color: selected ? OmColors.surface5 : null,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(mobileTabIcon(tab), size: 16, color: ink),
                if (!iconOnly) ...[
                  const SizedBox(width: 6),
                  Text(
                    label,
                    maxLines: 1,
                    softWrap: false,
                    style: MobileTabPill._labelStyle(ink),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
