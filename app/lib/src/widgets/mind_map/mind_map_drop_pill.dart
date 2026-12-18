// The drop outcome pill of a mind map drag (Spec #349 R71; WI #375; pack
// 375, _common.md): a glyph and the outcome's words, the node names in
// weight 600. The words are A3's `DropOutcome.label`, so both platforms
// read the same text. It imports nothing from `widgets/editor/`,
// `widgets/note_editor.dart` or `screens/`: the phone shows it.

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../mind_map/mind_map_drop.dart';
import '../../mind_map/mind_map_layout.dart';
import '../../theme/colors.dart';
import '../../theme/typography.dart';
import 'mind_map_glyph.dart';

/// The pill's box per platform (pack 375): height, radius, text size.
class MindMapDropPillMetrics {
  const MindMapDropPillMetrics._(this.height, this.radius, this.textSize);

  /// Desktop: 30 high, r14, text 12.5.
  static const desktop = MindMapDropPillMetrics._(30, 14, 12.5);

  /// Phone: 34 high, r16, text 13.5.
  static const phone = MindMapDropPillMetrics._(34, 16, 13.5);

  final double height;
  final double radius;
  final double textSize;
}

/// The glyph's size, its leading pad, the gap to the text and the trailing
/// pad (pack 375).
const _glyphSize = 14.0;
const _lead = 13.0;
const _gap = 7.0;
const _trail = 13.0;

/// The pill for [outcome].
class MindMapDropPill extends StatelessWidget {
  const MindMapDropPill({
    super.key,
    required this.outcome,
    this.metrics = MindMapDropPillMetrics.desktop,
  });

  final DropOutcome outcome;
  final MindMapDropPillMetrics metrics;

  @override
  Widget build(BuildContext context) {
    final refused = outcome is DropRefused;
    return Container(
      height: metrics.height,
      decoration: BoxDecoration(
        color: OmColors.surface4,
        borderRadius: BorderRadius.circular(metrics.radius),
        border: Border.all(
          color: refused ? OmColors.dangerLine : OmColors.line3,
        ),
        boxShadow: const [
          BoxShadow(
            color: OmColors.toastShadow,
            offset: Offset(0, 8),
            blurRadius: 20,
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(width: _lead - 1),
          MindMapGlyph(_glyph(outcome), size: _glyphSize, color: _ink(outcome)),
          const SizedBox(width: _gap),
          Flexible(
            child: Text.rich(
              TextSpan(children: _spans(outcome, metrics.textSize)),
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: _trail - 1),
        ],
      ),
    );
  }

  /// The Lucide glyph per outcome (pack 375, inferred from the boards).
  static IconData _glyph(DropOutcome outcome) => switch (outcome) {
    DropInto() => LucideIcons.cornerDownRight,
    DropBetween() => LucideIcons.list,
    DropToSide() => LucideIcons.arrowLeftRight,
    DropRefused() => LucideIcons.ban,
    DropCancel() => LucideIcons.x,
  };

  /// The glyph's colour as the boards draw it: accent for a valid drop,
  /// danger for the refusal, the secondary text colour for cancel.
  static Color _ink(DropOutcome outcome) => switch (outcome) {
    DropRefused() => OmColors.danger,
    DropCancel() => OmColors.fg1,
    _ => OmColors.accent,
  };

  /// [outcome]'s label as spans, the node names in weight 600.
  static List<InlineSpan> _spans(DropOutcome outcome, double size) {
    final plain = OmType.sans(size: size, height: 1.2);
    final bold = OmType.sans(size: size, weight: FontWeight.w600, height: 1.2);
    TextSpan word(String text) => TextSpan(text: text, style: plain);
    TextSpan name(String text) => TextSpan(text: text, style: bold);
    return switch (outcome) {
      DropInto(:final target) => [
        word('Move into '),
        name(mindMapText(target)),
      ],
      DropBetween(above: final a?, below: final b?) => [
        word('Between '),
        name(mindMapText(a)),
        word(' and '),
        name(mindMapText(b)),
      ],
      DropBetween(below: final b?) => [word('Above '), name(mindMapText(b))],
      DropBetween(above: final a?) => [word('Below '), name(mindMapText(a))],
      _ => [word(outcome.label)],
    };
  }
}
