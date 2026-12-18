// The key-hint strip (Spec #349 R32; boards D1, D2; pack 360 "Key-hint
// strip"; WI #360), Key `mind-map-key-hints`, bottom-left of the map area:
// `Tab` child · `Return` sibling · `⌘Return` edit · `⌫` delete · `⌥.` fold
// | `⌘/` hide. It hides for good once Tab and Return have each added a
// node [kMindMapHintUses] times; ⌘/ toggles it. And the status bar's
// editing hint (D2).

import 'package:material_ui/material_ui.dart';

import '../../theme/colors.dart';
import '../../theme/typography.dart';

/// How many node-adding Tabs and Returns hide the strip for good (R32).
const kMindMapHintUses = 3;

/// The status bar's right-hand hint while a node is edited (D2, FA1).
const kMindMapEditingHint = 'editing · return or esc ends · tab adds a child';

/// The strip's distance from the map area's left edge and from the status
/// bar (pack 360).
const kMindMapKeyHintsLeft = 20.0;
const kMindMapKeyHintsBottom = 17.0;

/// The space between a label and the next key cap or the divider: the
/// pack's 13 is measured from the label's Sketch text frame, 1 px wider
/// than the text drawn (board D1: the strip is 522.31 wide).
const _gap = 14.0;

/// One hint: the key cap's text and its fixed width (pack 360), then the
/// label.
typedef _Hint = (String cap, double width, String label);

const _hints = <_Hint>[
  ('Tab', 33.2, 'child'),
  ('Return', 48.03, 'sibling'),
  ('⌘Return', 59.48, 'edit'),
  ('⌫', 28.03, 'delete'),
  ('⌥.', 28.56, 'fold'),
];

const _hide = ('⌘/', 29.17, 'hide');

/// The strip: surface2, 1 line2, r8, 35 high, pad-x 13; caps 19 high, r4,
/// 1 line3, Inter Tight 12 fg1, then 6 and the label (fg1; `hide` fg2);
/// [_gap] between items and a 1 x 16 line2 divider before `⌘/ hide`.
class MindMapKeyHints extends StatelessWidget {
  const MindMapKeyHints({super.key});

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    for (final hint in _hints) {
      if (children.isNotEmpty) children.add(const SizedBox(width: _gap));
      children.add(_item(hint, OmColors.fg1));
    }
    children
      ..add(const SizedBox(width: _gap))
      ..add(Container(width: 1, height: 16, color: OmColors.line2))
      ..add(const SizedBox(width: _gap))
      ..add(_item(_hide, OmColors.fg2));
    return Container(
      key: const Key('mind-map-key-hints'),
      height: 35,
      // Pad 13 from the outer edge, the 1 px border included.
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: OmColors.surface2,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: OmColors.line2),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    );
  }

  static Widget _item(_Hint hint, Color labelColor) {
    final (cap, width, label) = hint;
    final style = OmType.sans(size: 12, height: 1.2, color: OmColors.fg1);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          constraints: BoxConstraints(minWidth: width),
          height: 19,
          // Pad 7 from the outer edge, the 1 px border included.
          padding: const EdgeInsets.symmetric(horizontal: 6),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: OmColors.line3),
          ),
          child: Text(cap, style: style),
        ),
        const SizedBox(width: 6),
        Text(label, style: style.copyWith(color: labelColor)),
      ],
    );
  }
}

/// The status bar's editing hint, JetBrains Mono 11 fg2.
class MindMapEditingHint extends StatelessWidget {
  const MindMapEditingHint({super.key});

  @override
  Widget build(BuildContext context) => Text(
    kMindMapEditingHint,
    style: OmType.mono(size: 11, height: 1.2, color: OmColors.fg2),
  );
}
