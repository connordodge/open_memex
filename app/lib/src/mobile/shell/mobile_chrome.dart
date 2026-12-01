import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/vault_state.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import 'mobile_slots.dart';

/// The text scale from which the shell uses its 200% layouts (pack 258,
/// lead ruling 2026-11-30): icon-only tabs, 52 pt nav bar controls, no
/// vault chip, a chevron-only back button and no "Edit".
const mobileLargeTextScale = 1.75;

/// The window width from which the shell shows two columns (Req 24).
const mobileTwoColumnMinWidth = 700.0;

/// Whether [context]'s text scale asks for the 200% layouts.
bool mobileLargeText(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(100) / 100 >= mobileLargeTextScale;

/// Note body text: Inter Tight 17/1.53 in `fg0` (Req 55). The shell sets it
/// as the default text style of every slot it hosts.
TextStyle mobileBodyStyle() =>
    OmType.sans(size: 17, height: 1.53, color: OmColors.fg0);

/// A nav bar text button's style: Inter Tight 17/1.2 in `accent`, 600 for a
/// bold one ("Done"), else 400 ("Edit", a back label).
TextStyle mobileNavTextStyle({bool bold = false}) => OmType.sans(
  size: 17,
  height: 1.2,
  weight: bold ? FontWeight.w600 : FontWeight.w400,
  color: OmColors.accent,
);

/// A nav bar's height: 44, or 52 in the 200% layouts.
double mobileNavBarHeight(BuildContext context) =>
    mobileLargeText(context) ? 52 : 44;

/// A square icon button of a nav bar or top bar: 44x44 (52x52 in the 200%
/// layouts), its icon 22 (28) in [color], one VoiceOver button labelled
/// [label].
class MobileIconButton extends StatelessWidget {
  const MobileIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.color = OmColors.fg0,
    this.background,
  });

  final IconData icon;

  /// The VoiceOver label, sentence case.
  final String label;
  final VoidCallback onTap;
  final Color color;

  /// A 44 pt circle drawn behind the icon (an open menu's button), if any.
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final large = mobileLargeText(context);
    final side = large ? 52.0 : 44.0;
    final bg = background;
    return Semantics(
      container: true,
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: side,
          height: side,
          child: DecoratedBox(
            decoration: bg == null
                ? const BoxDecoration()
                : BoxDecoration(color: bg, shape: BoxShape.circle),
            child: Center(
              child: Icon(icon, size: large ? 28 : 22, color: color),
            ),
          ),
        ),
      ),
    );
  }
}

/// An `accent` text button of a nav bar ("Edit", "Done"): Inter Tight 17,
/// 600 when [bold], padded h10, at least 44x44.
class MobileNavTextButton extends StatelessWidget {
  const MobileNavTextButton({
    super.key,
    required this.label,
    required this.onTap,
    this.bold = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool bold;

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
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: 44,
          minHeight: mobileNavBarHeight(context),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Center(
            widthFactor: 1,
            child: Text(
              label,
              maxLines: 1,
              style: mobileNavTextStyle(bold: bold),
            ),
          ),
        ),
      ),
    ),
  );
}

/// The search button every list and note nav bar has (Req 22): `search`
/// 22 `fg0`, VoiceOver "Search", Key `mobile-search-button`. It opens the
/// search route ([mobileSearchSlotProvider]).
class MobileSearchButton extends StatelessWidget {
  const MobileSearchButton({super.key});

  @override
  Widget build(BuildContext context) => MobileIconButton(
    key: const Key('mobile-search-button'),
    icon: LucideIcons.search,
    label: 'Search',
    onTap: () => openMobileSearch(context),
  );
}

/// Pushes the search route: the search slot over the whole window.
Future<void> openMobileSearch(BuildContext context) =>
    Navigator.of(context).push<void>(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 200),
        reverseTransitionDuration: const Duration(milliseconds: 200),
        pageBuilder: (_, _, _) => const _MobileSearchPage(),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );

class _MobileSearchPage extends ConsumerWidget {
  const _MobileSearchPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final slot = ref.watch(mobileSearchSlotProvider);
    return Material(
      color: OmColors.surface1,
      child: SafeArea(
        child: DefaultTextStyle(
          style: mobileBodyStyle(),
          child: Builder(builder: slot),
        ),
      ),
    );
  }
}

/// A nav bar (Key `mobile-nav-bar`): 44 high (52 in the 200% layouts),
/// padded h8, its [children] in one row.
class MobileNavBar extends StatelessWidget {
  const MobileNavBar({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SizedBox(
    key: const Key('mobile-nav-bar'),
    height: mobileNavBarHeight(context),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(children: children),
    ),
  );
}

/// The nav bar's vault chip slot (Key `mobile-vault-chip-slot`): A7's chip
/// once [mobileVaultChipSlotProvider] is filled, else the open vault's name
/// in a chip-shaped label. Absent in the 200% layouts (A7.1) and with no
/// vault open.
class MobileVaultChipSlot extends ConsumerWidget {
  const MobileVaultChipSlot({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (mobileLargeText(context)) return const SizedBox.shrink();
    final slot = ref.watch(mobileVaultChipSlotProvider);
    if (slot != null) {
      return KeyedSubtree(
        key: const Key('mobile-vault-chip-slot'),
        child: Builder(builder: slot),
      );
    }
    final vault = ref.watch(currentVaultProvider);
    final name = switch (vault) {
      HostedVaultRef(:final vaultName) => vaultName,
      _ => null,
    };
    if (name == null) return const SizedBox.shrink();
    return Container(
      key: const Key('mobile-vault-chip-slot'),
      height: 32,
      constraints: const BoxConstraints(maxWidth: 200),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: OmColors.surface3,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: OmColors.line2),
      ),
      child: Center(
        widthFactor: 1,
        child: Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: OmType.mono(
            size: 14,
            height: 1.2,
            weight: FontWeight.w500,
            color: OmColors.fg0,
          ),
        ),
      ),
    );
  }
}

/// A list tab's large title (Days, Topics, Notes, Tags): Newsreader 500
/// 34/1.21, letter spacing -0.4, `fg0` (or [style], a sub-page's),
/// padded [top, 20, 8, 20]. Its text grows to 52 at most (the 200% board),
/// never with the full text scale.
class MobileLargeTitle extends StatelessWidget {
  const MobileLargeTitle(this.title, {super.key, this.top = 0, this.style});

  final String title;
  final double top;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(20, top, 20, 8),
    child: MediaQuery.withClampedTextScaling(
      maxScaleFactor: 52 / 34,
      child: Text(
        title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style:
            style ??
            OmType.serif(
              size: 34,
              height: 1.21,
              letterSpacing: -0.4,
              weight: FontWeight.w500,
              color: OmColors.fg0,
            ),
      ),
    ),
  );
}

/// The width of [label] laid out on one line in [style] at [context]'s
/// text scale.
double mobileTextWidth(BuildContext context, String label, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(text: label, style: style),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}
