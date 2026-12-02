// WI #301 (Spec #299 Req 3, D12): the read view's markdown styles and
// metrics, in one place that the read view and the live-preview editor
// (#304-#306) both draw with.
import 'dart:math' show min;

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/colors.dart';
import '../../theme/typography.dart';
import '../read/read_blocks.dart' show ReadSpanKind;
import '../shell/mobile_chrome.dart';

/// The markdown styles of the mobile read view, for iPhone and iPad and
/// for the 100% and 200% ("large") text layouts. Every colour is a theme
/// token.
class MobileMarkdownStyles {
  const MobileMarkdownStyles({required this.large, this.wide = false});

  /// The styles for [context]: `large` from `mobileLargeText`, `wide` when
  /// the window is at least `mobileTwoColumnMinWidth` wide (iPad).
  factory MobileMarkdownStyles.of(BuildContext context) => MobileMarkdownStyles(
    large: mobileLargeText(context),
    wide: MediaQuery.sizeOf(context).width >= mobileTwoColumnMinWidth,
  );

  /// The 200% text layouts' sizes.
  final bool large;

  /// The iPad (two-column) layout.
  final bool wide;

  /// The body text style: Inter Tight 17, `fg0`. Sizes are the 100% boards'
  /// (the system text scale scales them); the 200% layouts set body 34/1.35
  /// over a 2x scale.
  TextStyle get body => OmType.sans(
    size: 17,
    height: large
        ? 1.35
        : wide
        ? 1.59
        : 1.53,
  );

  /// The style of a heading of [level] (1-6; 4-6 share one style): Inter
  /// Tight 600, h2 21/1.24 (20/1.2 in the 200% layouts), h1 larger, h3 and
  /// below smaller.
  TextStyle heading(int level) {
    final size = switch (level) {
      1 => 25.0,
      2 => large ? 20.0 : 21.0,
      3 => 19.0,
      _ => 17.0,
    };
    return OmType.sans(
      size: size,
      height: large ? 1.2 : 1.24,
      weight: FontWeight.w600,
    );
  }

  /// The marker of a bullet item.
  static const String bulletGlyph = '•';

  /// The marker text of numbered item [number]: an int, or the digits as
  /// written in the note (a leading zero stays).
  static String numberedMarker(Object number) => '$number.';

  /// The style of a bullet or numbered marker: the body in `fg2`.
  TextStyle get marker => body.copyWith(color: OmColors.fg2);

  /// The style the span of [kind] adds over its block's style; null for
  /// plain text. [resolved] is a wikilink's resolution.
  static TextStyle? span(ReadSpanKind kind, {bool resolved = true}) {
    switch (kind) {
      case ReadSpanKind.wikilink:
        return resolved
            ? const TextStyle(color: OmColors.accent)
            : const TextStyle(
                color: OmColors.fg2,
                decoration: TextDecoration.underline,
                decorationColor: OmColors.fg2,
              );
      case ReadSpanKind.link:
        return const TextStyle(
          color: OmColors.info,
          decoration: TextDecoration.underline,
          decorationColor: OmColors.info,
        );
      case ReadSpanKind.code:
        return OmType.mono(
          size: 15,
          color: OmColors.fg1,
        ).copyWith(backgroundColor: OmColors.surface3);
      case ReadSpanKind.bold:
        return const TextStyle(fontWeight: FontWeight.w700);
      case ReadSpanKind.italic:
        return const TextStyle(fontStyle: FontStyle.italic);
      case ReadSpanKind.boldItalic:
        return const TextStyle(
          fontWeight: FontWeight.w700,
          fontStyle: FontStyle.italic,
        );
      case ReadSpanKind.strike:
        return const TextStyle(decoration: TextDecoration.lineThrough);
      case ReadSpanKind.tag:
        return const TextStyle(color: OmColors.accent);
      case ReadSpanKind.text:
        return null;
    }
  }

  /// The text style of a task row's text: `fg0`, `fg2` once [done].
  TextStyle taskText({required bool done}) =>
      body.copyWith(color: done ? OmColors.fg2 : OmColors.fg0);

  /// The text style of a quote's text: the body in `fg1`.
  TextStyle get quoteText => body.copyWith(color: OmColors.fg1);

  /// The text style of a fenced code block's text: mono 14/1.43, `fg1`.
  TextStyle get codeBlockText =>
      OmType.mono(size: 14, height: 1.43, color: OmColors.fg1);

  /// A list item's left inset for [indent] columns of indentation: 22 per
  /// two columns, at most 4 levels.
  static double listInset(int indent) => min(indent ~/ 2, 4) * 22.0;

  /// The gap between a bullet or numbered marker and its text.
  double get markerGap => large ? 14 : 10;

  /// The minimum width of a marker's box.
  static const double markerBoxWidth = 12;

  /// A task row's minimum height.
  static const double taskRowHeight = 44;

  /// The gap between a task's checkbox and its text.
  static const double taskGap = 12;

  /// The width of a quote's left bar.
  static const double quoteBarWidth = 3;

  /// The inset between a quote's bar and its text.
  static const double quoteInset = 12;

  /// The decoration of a quote: the left bar in `line3`.
  static BoxDecoration get quoteDecoration => BoxDecoration(
    border: Border(
      left: BorderSide(color: OmColors.line3, width: quoteBarWidth),
    ),
  );

  /// The padding inside a fenced code block's box.
  static const double codeBlockPadding = 12;

  /// The decoration of a fenced code block's box: `surface3`, r8, ring
  /// `line2`.
  static BoxDecoration get codeBlockDecoration => BoxDecoration(
    color: OmColors.surface3,
    borderRadius: BorderRadius.circular(8),
    border: Border.all(color: OmColors.line2),
  );
}

/// A task's checkbox: a 22 px circle, unchecked a 1.75 `fg2` ring, checked
/// filled `accentSoft` with a 16 px `accentFg` check.
class MarkdownCheckbox extends StatelessWidget {
  const MarkdownCheckbox({super.key, required this.done});

  final bool done;

  @override
  Widget build(BuildContext context) => Container(
    width: 22,
    height: 22,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: done ? OmColors.accentSoft : null,
      border: done ? null : Border.all(color: OmColors.fg2, width: 1.75),
    ),
    child: done
        ? const Icon(LucideIcons.check, size: 16, color: OmColors.accentFg)
        : null,
  );
}
