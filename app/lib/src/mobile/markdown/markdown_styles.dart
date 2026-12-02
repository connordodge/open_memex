// WI #301 (Spec #299 Req 3, D12): the read view's markdown styles and
// metrics, in one place that the read view and the live-preview editor
// (#304-#306) both draw with.
import 'package:material_ui/material_ui.dart';

import '../read/read_blocks.dart' show ReadSpanKind;

/// The markdown styles of the mobile read view, for iPhone and iPad and
/// for the 100% and 200% ("large") text layouts. Every colour is a theme
/// token.
///
/// SKELETON (red mode): the implementer moves the read view's values here.
class MobileMarkdownStyles {
  const MobileMarkdownStyles({required this.large, this.wide = false});

  /// The styles for [context]: `large` from `mobileLargeText`, `wide` when
  /// the window is at least `mobileTwoColumnMinWidth` wide (iPad).
  factory MobileMarkdownStyles.of(BuildContext context) =>
      const MobileMarkdownStyles(large: false);

  /// The 200% text layouts' sizes.
  final bool large;

  /// The iPad (two-column) layout.
  final bool wide;

  /// The body text style: Inter Tight 17, `fg0`.
  TextStyle get body => const TextStyle();

  /// The style of a heading of [level] (1-6; 4-6 share one style).
  TextStyle heading(int level) => const TextStyle();

  /// The marker of a bullet item.
  static const String bulletGlyph = '';

  /// The marker text of numbered item [number].
  static String numberedMarker(int number) => '';

  /// The style of a bullet or numbered marker: the body in `fg2`.
  TextStyle get marker => const TextStyle();

  /// The style the span of [kind] adds over its block's style; null for
  /// plain text. [resolved] is a wikilink's resolution.
  static TextStyle? span(ReadSpanKind kind, {bool resolved = true}) =>
      const TextStyle();

  /// The text style of a task row's text.
  TextStyle taskText({required bool done}) => const TextStyle();

  /// The text style of a quote's text: the body in `fg1`.
  TextStyle get quoteText => const TextStyle();

  /// The text style of a fenced code block's text.
  TextStyle get codeBlockText => const TextStyle();

  /// A list item's left inset for [indent] columns of indentation.
  static double listInset(int indent) => 0;

  /// The gap between a bullet or numbered marker and its text.
  double get markerGap => 0;

  /// The minimum width of a marker's box.
  static const double markerBoxWidth = 0;

  /// A task row's minimum height.
  static const double taskRowHeight = 0;

  /// The gap between a task's checkbox and its text.
  static const double taskGap = 0;

  /// The width of a quote's left bar.
  static const double quoteBarWidth = 0;

  /// The inset between a quote's bar and its text.
  static const double quoteInset = 0;

  /// The decoration of a quote: the left bar in `line3`.
  static BoxDecoration get quoteDecoration => const BoxDecoration();

  /// The padding inside a fenced code block's box.
  static const double codeBlockPadding = 0;

  /// The decoration of a fenced code block's box.
  static BoxDecoration get codeBlockDecoration => const BoxDecoration();
}

/// A task's checkbox: a 22 px circle, unchecked a 1.75 `fg2` ring, checked
/// filled `accentSoft` with a 16 px `accentFg` check.
class MarkdownCheckbox extends StatelessWidget {
  const MarkdownCheckbox({super.key, required this.done});

  final bool done;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
