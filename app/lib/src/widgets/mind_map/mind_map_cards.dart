// The Map view's small floating cards (Spec #349 R8, R53, L37; boards
// D3-09, D3-16; pack 359; WI #359): the note marker's hover card and the
// live-update label.

import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/colors.dart';
import '../../theme/typography.dart';
import 'mind_map_glyph.dart';

/// The width of [MindMapNoteCard] (pack 359).
const kMindMapNoteCardWidth = 282.0;

/// The card a node's note marker shows on hover (D3-09): `NOTE`, the note
/// lines and `Edit in Text view · ⌘2`.
class MindMapNoteCard extends StatelessWidget {
  const MindMapNoteCard({super.key, required this.lines});

  final List<String> lines;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('mind-map-note-card'),
    width: kMindMapNoteCardWidth,
    padding: const EdgeInsets.fromLTRB(10, 7, 10, 8),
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
          'NOTE',
          style: OmType.mono(
            size: 11,
            height: 1.4,
            color: OmColors.fg2,
            letterSpacing: 1,
          ),
        ),
        const SizedBox(height: 5),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 260),
          child: Text(
            lines.join('\n'),
            style: OmType.sans(size: 12, height: 1.45, color: OmColors.fg0),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Edit in Text view · ⌘2',
          style: OmType.sans(size: 12, height: 1.45, color: OmColors.fg2),
        ),
      ],
    ),
  );
}

/// The label next to a node a live change added (D3-16, L37: no author):
/// `updated · just now` on the agent colours.
class MindMapLiveLabel extends StatelessWidget {
  const MindMapLiveLabel({super.key});

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('mind-map-live-label'),
    height: 20,
    padding: const EdgeInsets.symmetric(horizontal: 7),
    decoration: BoxDecoration(
      color: OmColors.agentBg,
      borderRadius: BorderRadius.circular(4),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const MindMapGlyph(
          LucideIcons.refreshCw,
          size: 11,
          color: OmColors.agent,
        ),
        const SizedBox(width: 5),
        Text(
          'updated · just now',
          style: OmType.mono(size: 10.5, height: 1.2, color: OmColors.agent),
        ),
      ],
    ),
  );
}
