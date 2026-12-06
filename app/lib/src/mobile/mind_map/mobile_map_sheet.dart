// The phone map's one-row selection sheet (WI #372, Spec #349 R61; boards P2,
// P7; pack 372 "Selection sheet"), Key `mobile-map-sheet`: the selected
// node's branch dot, name and `in <parent>` (`central idea` on the central
// node), then `+ Child`, `+ Sibling`, `Fold` and `⋯`. While it is up the
// shell hides its tab bar ([mobileMapSheetsUpProvider]).
import 'dart:async' show scheduleMicrotask;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/mobile/mobile_map_chrome.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';

/// The sheet's height above the home-indicator safe area (pack 372: 95 at
/// y749 with the board's 34 safe area).
const kMobileMapSheetHeight = 61.0;

/// The sheet's whole height in [context]: [kMobileMapSheetHeight] plus the
/// bottom safe area.
double mobileMapSheetHeight(BuildContext context) =>
    kMobileMapSheetHeight + MediaQuery.paddingOf(context).bottom;

/// Each button's size and the gap between them (pack 372: 56×48, 6 apart,
/// the last 12 from the right edge, their tops 11 below the sheet's).
const _buttonWidth = 56.0;
const _buttonHeight = 48.0;
const _buttonGap = 6.0;
const _rightInset = 12.0;
const _buttonTop = 11.0;

/// The selection sheet of one node. A null action draws its button
/// disabled (glyph and label `fg3`, announced disabled) and a tap on it
/// does nothing.
class MobileMapSheet extends ConsumerStatefulWidget {
  const MobileMapSheet({
    super.key,
    required this.name,
    required this.parent,
    required this.dot,
    required this.folded,
    this.onChild,
    this.onSibling,
    this.onFold,
    this.onMore,
  });

  /// The node's text.
  final String name;

  /// `in <parent>`, or `central idea` on the central node.
  final String parent;

  /// The node's branch hue (`fg0` on the central node).
  final Color dot;

  /// The node is folded: the Fold button reads `Unfold`.
  final bool folded;

  final VoidCallback? onChild;
  final VoidCallback? onSibling;
  final VoidCallback? onFold;
  final VoidCallback? onMore;

  @override
  ConsumerState<MobileMapSheet> createState() => _MobileMapSheetState();
}

class _MobileMapSheetState extends ConsumerState<MobileMapSheet> {
  late final MobileMapSheetsUp _up;

  @override
  void initState() {
    super.initState();
    // The shell's tab bar hides while the sheet is up: counted in and out
    // after the tree's work, never inside it.
    _up = ref.read(mobileMapSheetsUpProvider.notifier);
    scheduleMicrotask(_up.up);
  }

  @override
  void dispose() {
    scheduleMicrotask(_up.down);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const buttonsWidth = 4 * _buttonWidth + 3 * _buttonGap;
    return SizedBox(
      key: const Key('mobile-map-sheet'),
      height: mobileMapSheetHeight(context),
      // The 1 pt `line3` top border shows round the inner card's top.
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: OmColors.line3,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
          boxShadow: const [
            BoxShadow(
              color: OmColors.toastShadow,
              offset: Offset(0, -10),
              blurRadius: 30,
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.only(top: 1),
          child: DecoratedBox(
            decoration: const BoxDecoration(
              color: OmColors.surface3,
              borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
            ),
            child: Stack(
              children: [
                Positioned(
                  left: 16,
                  top: 21.5,
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: widget.dot,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Positioned(
                  left: 30,
                  top: 17,
                  right: _rightInset + buttonsWidth + _buttonGap,
                  child: Text(
                    widget.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: OmType.sans(
                      size: 14.5,
                      height: 1.2,
                      weight: FontWeight.w600,
                      color: OmColors.fg0,
                    ),
                  ),
                ),
                Positioned(
                  left: 30,
                  top: 36,
                  right: _rightInset + buttonsWidth + _buttonGap,
                  child: Text(
                    widget.parent,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: OmType.sans(
                      size: 12,
                      height: 1.2,
                      color: OmColors.fg2,
                    ),
                  ),
                ),
                Positioned(
                  top: _buttonTop - 1,
                  right: _rightInset,
                  child: Row(
                    children: [
                      _SheetButton(
                        key: const Key('mobile-map-sheet-child'),
                        icon: LucideIcons.cornerDownRight,
                        label: '+ Child',
                        onTap: widget.onChild,
                      ),
                      const SizedBox(width: _buttonGap),
                      _SheetButton(
                        key: const Key('mobile-map-sheet-sibling'),
                        icon: LucideIcons.arrowDown,
                        label: '+ Sibling',
                        onTap: widget.onSibling,
                      ),
                      const SizedBox(width: _buttonGap),
                      _SheetButton(
                        key: const Key('mobile-map-sheet-fold'),
                        icon: LucideIcons.chevronsDownUp,
                        label: widget.folded ? 'Unfold' : 'Fold',
                        onTap: widget.onFold,
                      ),
                      const SizedBox(width: _buttonGap),
                      _SheetButton(
                        key: const Key('mobile-map-sheet-more'),
                        icon: LucideIcons.ellipsis,
                        label: null,
                        semanticsLabel: 'More actions',
                        onTap: widget.onMore,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One 56×48 sheet button (r11, `surface4`, 1 `line2`): a 17 pt glyph over
/// its [label] (Inter Tight 11), or only a 20 pt glyph with no label.
class _SheetButton extends StatelessWidget {
  const _SheetButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.semanticsLabel,
  });

  final IconData icon;
  final String? label;
  final String? semanticsLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final ink = enabled ? OmColors.fg0 : OmColors.fg3;
    final label = this.label;
    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      label: semanticsLabel ?? label,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: _buttonWidth,
          height: _buttonHeight,
          decoration: BoxDecoration(
            color: OmColors.surface4,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: OmColors.line2),
          ),
          child: label == null
              ? Center(child: Icon(icon, size: 20, color: ink))
              : Stack(
                  children: [
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 6.5,
                      child: Center(child: Icon(icon, size: 17, color: ink)),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 25.5,
                      child: Text(
                        label,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.visible,
                        textAlign: TextAlign.center,
                        style: OmType.sans(size: 11, height: 1.2, color: ink),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
