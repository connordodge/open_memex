import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/colors.dart';
import '../../theme/typography.dart';

/// The ring of fields and secondary buttons (pack common.md: hairline at
/// alpha 31).
final connectRing = const Color(0xFFFFFCF0).withAlpha(31);

/// The page route the connect screens push: a short slide in from the
/// right.
Route<T> connectRoute<T>(Widget page) => PageRouteBuilder<T>(
  transitionDuration: const Duration(milliseconds: 200),
  reverseTransitionDuration: const Duration(milliseconds: 200),
  pageBuilder: (context, animation, secondary) => page,
  transitionsBuilder: (context, animation, secondary, child) => SlideTransition(
    position: Tween(
      begin: const Offset(1, 0),
      end: Offset.zero,
    ).chain(CurveTween(curve: Curves.easeOutCubic)).animate(animation),
    child: child,
  ),
);

/// Pushes [page] over the route [context] is in, only while that route is
/// the current one: a second press in the same frame pushes nothing.
void pushConnect(BuildContext context, Widget page) {
  if (!(ModalRoute.isCurrentOf(context) ?? true)) return;
  Navigator.of(context).push(connectRoute<void>(page));
}

/// Replaces the route [context] is in with [page], only while that route is
/// the current one.
void replaceConnect(BuildContext context, Widget page) {
  if (!(ModalRoute.isCurrentOf(context) ?? true)) return;
  Navigator.of(context).pushReplacement(connectRoute<void>(page));
}

/// The connect screens' nav bar (pack common.md): 44 high, [leading] at the
/// left, the centred [title], [trailing] at the right.
class ConnectNavBar extends StatelessWidget {
  const ConnectNavBar({super.key, this.leading, this.title, this.trailing});

  final Widget? leading;
  final String? title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 44),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: leading ?? const SizedBox.shrink(),
            ),
          ),
          if (title case final title?)
            Flexible(
              flex: 2,
              child: Semantics(
                header: true,
                child: Text(
                  title,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: OmType.sans(
                    size: 17,
                    height: 1.2,
                    weight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: trailing ?? const SizedBox.shrink(),
            ),
          ),
        ],
      ),
    ),
  );
}

/// A nav bar text button (or an icon-only [child]): at least 44×44, read as
/// a button named [label].
/// With [busy] it shows a 16 px spinner in place of its label and ignores
/// taps. A null [onTap] ignores taps.
class ConnectNavButton extends StatelessWidget {
  const ConnectNavButton({
    super.key,
    required this.label,
    required this.onTap,
    this.color = OmColors.accent,
    this.bold = false,
    this.icon,
    this.busy = false,
    this.child,
  });

  final String label;
  final VoidCallback? onTap;
  final Color color;
  final bool bold;
  final IconData? icon;
  final bool busy;

  /// Drawn in place of the label (an icon-only control); [label] is still
  /// what VoiceOver reads.
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final tap = busy ? null : onTap;
    final Widget content = busy
        ? SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(strokeWidth: 2, color: color),
          )
        : child ??
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon case final icon?) Icon(icon, size: 22, color: color),
                  Flexible(
                    child: Text(
                      label,
                      style: OmType.sans(
                        size: 17,
                        height: 1.2,
                        color: color,
                        weight: bold ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                  ),
                ],
              );
    return Semantics(
      button: true,
      label: label,
      onTap: tap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: tap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: icon == null ? 10 : 6),
            child: Center(widthFactor: 1, child: content),
          ),
        ),
      ),
    );
  }
}

/// A full-width primary or secondary button (pack common.md): at least 52
/// high, r12, an optional 22 px [icon] before the [label].
class ConnectButton extends StatelessWidget {
  const ConnectButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.primary = false,
    this.fillAlpha = 255,
  });

  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final bool primary;

  /// The secondary fill's alpha (the scan screen's sits at 90% over the
  /// camera).
  final int fillAlpha;

  @override
  Widget build(BuildContext context) {
    final fg = primary ? OmColors.accentFg : OmColors.fg0;
    return Semantics(
      button: true,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          // The label is centred; the slim side padding leaves it the most room
          // before it wraps at large text sizes.
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          decoration: BoxDecoration(
            color: primary
                ? OmColors.accent
                : OmColors.surface3.withAlpha(fillAlpha),
            borderRadius: BorderRadius.circular(12),
            border: primary ? null : Border.all(color: connectRing),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon case final icon?) ...[
                Icon(icon, size: 22, color: fg),
                const SizedBox(width: 10),
              ],
              Flexible(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: OmType.sans(
                    size: 17,
                    height: 1.2,
                    color: fg,
                    weight: primary ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The danger box of an error (pack 252, A3.5/A3.6): [title] in `danger`
/// and each of [lines] under it.
class ConnectErrorBox extends StatelessWidget {
  const ConnectErrorBox({
    super.key,
    required this.title,
    this.lines = const [],
  });

  final String title;
  final List<String> lines;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 51),
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
    decoration: BoxDecoration(
      color: OmColors.dangerBg,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: OmColors.dangerLine),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const ExcludeSemantics(
          child: Icon(
            LucideIcons.triangleAlert,
            size: 22,
            color: OmColors.danger,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: OmType.sans(
                  size: 16,
                  height: 1.38,
                  weight: FontWeight.w600,
                  color: OmColors.danger,
                ),
              ),
              for (final (i, line) in lines.indexed) ...[
                SizedBox(height: i == 0 ? 2 : 6),
                Text(line, style: OmType.sans(size: 15, height: 1.4)),
              ],
            ],
          ),
        ),
      ],
    ),
  );
}

/// A danger banner with no button (pack common.md Banner): the scan
/// screen's wrong-QR notice and the vault list's open errors.
class ConnectBanner extends StatelessWidget {
  const ConnectBanner({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 56),
    padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
    decoration: BoxDecoration(
      color: Color.alphaBlend(OmColors.dangerBg, OmColors.surface1),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: OmColors.dangerLine),
    ),
    child: Row(
      children: [
        const ExcludeSemantics(
          child: Icon(
            LucideIcons.triangleAlert,
            size: 22,
            color: OmColors.danger,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Semantics(
            liveRegion: true,
            child: Text(text, style: OmType.sans(size: 15, height: 1.33)),
          ),
        ),
      ],
    ),
  );
}

/// The Open Memex mark on its 104 px tile (pack 252, A3.1): two `fg0`
/// brackets and an `accent` dot, drawn from the app icon's glyph.
class ConnectAppMark extends StatelessWidget {
  const ConnectAppMark({super.key});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      width: 104,
      height: 104,
      decoration: BoxDecoration(
        color: OmColors.surface2,
        borderRadius: BorderRadius.circular(23),
        border: Border.all(color: OmColors.line2),
      ),
      child: const CustomPaint(painter: _MarkPainter()),
    ),
  );
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final bone = Paint()..color = OmColors.fg0;
    const bar = 9.0;
    const cap = 13.0;
    const half = 28.0;
    for (final side in [-1.0, 1.0]) {
      // The bracket's outer edge sits 27 px from the centre.
      final outer = c.dx + side * 27;
      final left = side < 0 ? outer : outer - cap;
      final barLeft = side < 0 ? outer : outer - bar;
      canvas
        ..drawRect(Rect.fromLTWH(barLeft, c.dy - half, bar, half * 2), bone)
        ..drawRect(Rect.fromLTWH(left, c.dy - half, cap, bar), bone)
        ..drawRect(Rect.fromLTWH(left, c.dy + half - bar, cap, bar), bone);
    }
    canvas.drawCircle(c, 10, Paint()..color = OmColors.accent);
  }

  @override
  bool shouldRepaint(_MarkPainter oldDelegate) => false;
}
