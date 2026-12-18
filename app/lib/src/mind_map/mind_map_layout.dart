// Mind map layout (Spec #349 TD5, TD9, R34-R39, R91; ruling D3; WI #357):
// the one automatic layout every map view, the drop geometry and export read.
// Pure: no package:flutter, only dart:ui geometry and the model (AC 1).
//
// Design pack: design/348-mind-maps/packs/357.md and _common.md (desktop and
// phone numbers, spacing, connectors).

import 'dart:math' show max;
import 'dart:ui' show FontWeight, Offset, Rect, Size;

import 'mind_map_document.dart';
import 'mind_map_view_state.dart';

/// A card's role: it picks the card height, padding and text style.
enum MindMapRole { central, mainBranch, node }

/// The font family of a role's text (the painter maps it to the theme's
/// Newsreader / Inter Tight / JetBrains Mono).
enum MindMapFont { serif, sans, mono }

/// The card and text numbers of one [MindMapRole].
class MindMapRoleMetrics {
  const MindMapRoleMetrics({
    this.height = 0,
    this.padX = 0,
    this.padY = 0,
    this.radius = 0,
    this.font = MindMapFont.sans,
    this.fontSize = 0,
    this.fontWeight = FontWeight.w400,
    this.letterSpacing = 0,
  });

  /// The card height when the text fits: the card is
  /// `max(height, measured text height + 2 * padY)` tall.
  final double height;

  /// Horizontal padding on each side of the card's content.
  final double padX;

  /// Vertical padding used when the measured text outgrows [height].
  final double padY;

  /// The card's corner radius.
  final double radius;

  final MindMapFont font;
  final double fontSize;
  final FontWeight fontWeight;
  final double letterSpacing;
}

/// Every size the layout and the painter use (D3): [desktop] from boards
/// D1-D4, [phone] from P2/P4. Values at 100% zoom, text scale 1.
class MindMapMetrics {
  const MindMapMetrics({
    this.central = const MindMapRoleMetrics(),
    this.mainBranch = const MindMapRoleMetrics(),
    this.node = const MindMapRoleMetrics(),
    this.siblingGap = 0,
    this.mainBranchGap = 0,
    this.centralGap = 0,
    this.levelGap = 0,
    this.elbowRadius = 0,
    this.mainStroke = 0,
    this.stroke = 0,
    this.borderWidth = 0,
    this.taskIconSize = 0,
    this.taskGap = 0,
    this.markerIconSize = 0,
    this.markerGap = 0,
    this.chipHeight = 0,
    this.badgeHeight = 0,
    this.badgeRadius = 0,
    this.badgeFontSize = 0,
    this.badgeCharWidth = 0,
  });

  /// Boards D1-D4 at 100%.
  static const desktop = MindMapMetrics(
    central: MindMapRoleMetrics(
      height: 54,
      padX: 26.8,
      padY: 13.5,
      radius: 12,
      font: MindMapFont.serif,
      fontSize: 22,
      fontWeight: FontWeight.w500,
      letterSpacing: -0.3,
    ),
    mainBranch: MindMapRoleMetrics(
      height: 38,
      padX: 13,
      padY: 9.5,
      radius: 9,
      fontSize: 15,
      fontWeight: FontWeight.w600,
    ),
    node: MindMapRoleMetrics(
      height: 32,
      padX: 13,
      padY: 7.5,
      radius: 8,
      fontSize: 14,
    ),
    siblingGap: 12,
    mainBranchGap: 24,
    centralGap: 48,
    levelGap: 44,
    elbowRadius: 10,
    mainStroke: 2,
    stroke: 1.5,
    borderWidth: 1,
    taskIconSize: 15,
    taskGap: 7,
    markerIconSize: 13,
    markerGap: 6,
    chipHeight: 21,
    badgeHeight: 15,
    badgeRadius: 7.5,
    badgeFontSize: 10.5,
    badgeCharWidth: 6.3,
  );

  /// Boards P2/P4 at 100% (cards 34 tall, sibling gap 10: R39). Fonts,
  /// strokes, radii and icons as [desktop].
  static const phone = MindMapMetrics(
    central: MindMapRoleMetrics(
      height: 54,
      padX: 24.8,
      padY: 13.5,
      radius: 12,
      font: MindMapFont.serif,
      fontSize: 22,
      fontWeight: FontWeight.w500,
      letterSpacing: -0.3,
    ),
    mainBranch: MindMapRoleMetrics(
      height: 40,
      padX: 13,
      padY: 10.5,
      radius: 9,
      fontSize: 15,
      fontWeight: FontWeight.w600,
    ),
    node: MindMapRoleMetrics(
      height: 34,
      padX: 13,
      padY: 8.5,
      radius: 8,
      fontSize: 14,
    ),
    siblingGap: 10,
    mainBranchGap: 20,
    centralGap: 40,
    levelGap: 36,
    elbowRadius: 10,
    mainStroke: 2,
    stroke: 1.5,
    borderWidth: 1,
    taskIconSize: 15,
    taskGap: 7,
    markerIconSize: 13,
    markerGap: 6,
    chipHeight: 21,
    badgeHeight: 15,
    badgeRadius: 7.5,
    badgeFontSize: 10.5,
    badgeCharWidth: 6.3,
  );

  /// The metrics of [role].
  MindMapRoleMetrics of(MindMapRole role) => switch (role) {
    MindMapRole.central => central,
    MindMapRole.mainBranch => mainBranch,
    MindMapRole.node => node,
  };

  /// The fold badge `+[count]`'s width: its text plus a 6 inset each side.
  double badgeWidth(int count) =>
      badgeCharWidth * '+$count'.length + 2 * badgeInset;

  /// The link chip's width around a link run [textWidth] wide: inset, glyph,
  /// gap, text, inset (pack _common.md).
  double chipWidth(double textWidth) =>
      chipInset + markerIconSize + chipInset + textWidth + chipInset;

  final MindMapRoleMetrics central;
  final MindMapRoleMetrics mainBranch;
  final MindMapRoleMetrics node;

  /// The vertical gap between sibling subtrees below the main branches.
  final double siblingGap;

  /// The vertical gap between main-branch subtrees.
  final double mainBranchGap;

  /// The horizontal gap from the central card to a main branch.
  final double centralGap;

  /// The horizontal gap from a parent card to its children (depth >= 1).
  final double levelGap;

  /// The connector elbow's corner radius (at most half the vertical run).
  final double elbowRadius;

  /// Connector stroke width from the central node to a main branch.
  final double mainStroke;

  /// Connector stroke width below the main branches.
  final double stroke;

  /// A card's border width.
  final double borderWidth;

  final double taskIconSize;
  final double taskGap;
  final double markerIconSize;
  final double markerGap;

  /// The link chip's height.
  final double chipHeight;

  /// The fold badge `+N`.
  final double badgeHeight;
  final double badgeRadius;
  final double badgeFontSize;

  /// The badge font's advance per character (a monospace font).
  final double badgeCharWidth;

  /// The fold badge's text inset on each side.
  static const badgeInset = 6.0;

  /// The gap between a node's text and its fold badge.
  static const badgeGap = 7.0;

  /// The card's trailing pad after a fold badge.
  static const badgeTrailing = 14.0;

  /// The link chip's inset and glyph gap.
  static const chipInset = 5.0;

  /// The card's trailing pad after a link chip (pack: card = 13 + chip + 27).
  static const chipTrailing = 27.0;
}

/// Measures a node's display text in a role's style at the current text scale.
typedef MindMapTextMeasure = Size Function(String text, MindMapRole role);

/// The text-measuring Test Seam (TD5). The widget layer builds one with
/// `MediaQuery.textScalerOf` (R91) and keeps it while the text scale holds;
/// a new text scale means a new measurer. Layout never reads a `TextScaler`.
///
/// It caches by text and role (TD9): [measure] calls [measureText] only for
/// a text and role it has not measured before.
class MindMapMeasurer {
  MindMapMeasurer(this.measureText);

  final MindMapTextMeasure measureText;

  final _cache = <(String, MindMapRole), Size>{};

  /// The size of [text] in [role]'s style; cached.
  Size measure(String text, MindMapRole role) =>
      _cache[(text, role)] ??= measureText(text, role);
}

/// One visible node's place in a [MindMapLayout].
class MindMapNodeLayout {
  const MindMapNodeLayout({
    required this.node,
    required this.rect,
    this.role = MindMapRole.node,
    this.side = MindMapSide.right,
    this.depth = 0,
    this.colorIndex = -1,
    this.hiddenCount = 0,
    this.connector = const [],
    this.opacity = 1,
  });

  final MindMapNode node;

  /// The index path key (D14): `c` for the central node, else `0.2.1`.
  String get key => node.indexKey;

  /// The card (the padded box), unlifted: a selected card is drawn 2 px
  /// higher by the painter but keeps this slot.
  final Rect rect;

  final MindMapRole role;

  /// The side the node grows on; the central node reports right.
  final MindMapSide side;

  /// 0 for the central node, 1 for a main branch.
  final int depth;

  /// Index into the branch hues (`OmColors.branchHues`): the main branch's
  /// body index modulo 5, inherited by its descendants; -1 for the central
  /// node (R38).
  final int colorIndex;

  /// The number of hidden descendants when folded (nested ones once); 0
  /// when not folded (R39).
  final int hiddenCount;

  /// The elbow from the parent: `[start, elbowStart, elbowEnd, end]`, where
  /// start is the parent's outer-edge midpoint, end this card's inner-edge
  /// midpoint, and the elbow runs vertically at the gap's middle x. Empty
  /// for the central node.
  final List<Offset> connector;

  /// 1, except for a node fading in during [lerpLayout].
  final double opacity;
}

/// The laid-out map: every visible node and the map bounds.
class MindMapLayout {
  const MindMapLayout({
    this.nodes = const {},
    this.bounds = Rect.zero,
    this.style = MindMapLayoutStyle.balanced,
    this.metrics = const MindMapMetrics(),
  });

  /// The visible nodes by index key, in body order (the central node first).
  final Map<String, MindMapNodeLayout> nodes;

  /// The union of every card.
  final Rect bounds;

  final MindMapLayoutStyle style;

  /// The metrics the layout used (the painter reads radii and strokes here).
  final MindMapMetrics metrics;

  /// The node with index key [key], or null when it is not visible.
  MindMapNodeLayout? operator [](String key) => nodes[key];
}

/// The new map's central card width while it is empty (pack 361, D3-01:
/// 184.8 x 54).
const mindMapNewCardWidth = 184.8;

/// The placeholder an empty node shows, faint (R28): the central node's is
/// the new-map placeholder `Central idea`, any other node's is `Empty` (the
/// same word #360's edit field shows).
String mindMapPlaceholder(MindMapRole role) =>
    role == MindMapRole.central ? 'Central idea' : 'Empty';

/// Whether [node] has no text to show (it shows [mindMapPlaceholder]).
bool mindMapIsEmpty(MindMapNode node) => mindMapText(node).trim().isEmpty;

/// [node]'s text as drawn: link runs by their display text.
String mindMapText(MindMapNode node) => node.displayRuns.isEmpty
    ? node.text
    : node.displayRuns.map((r) => r.text).join();

/// The text the layout measures and the painter draws for [node] in [role]:
/// its text, or the placeholder when it is empty.
String mindMapDisplayText(MindMapNode node, MindMapRole role) =>
    mindMapIsEmpty(node) ? mindMapPlaceholder(role) : mindMapText(node);

/// The index key of [node]'s parent; null for the central node.
String? mindMapParentKey(MindMapNode node) {
  final path = node.indexPath;
  if (path.isEmpty) return null;
  if (path.length == 1) return 'c';
  return path.sublist(0, path.length - 1).join('.');
}

/// The number of link runs in [node]'s text (each drawn as a chip).
int mindMapLinkRuns(MindMapNode node) =>
    node.displayRuns.where((r) => r.kind == MindMapRunKind.link).length;

/// One node while it is laid out.
class _Item {
  _Item(this.node, this.role, this.depth, this.colorIndex, this.side);

  final MindMapNode node;
  final MindMapRole role;
  final int depth;
  final int colorIndex;
  final MindMapSide side;
  Size size = Size.zero;
  int hidden = 0;
  List<_Item> children = const [];

  /// The height of this card's band: max(card, children block).
  double band = 0;
}

class _Builder {
  _Builder(this.viewState, this.metrics, this.measurer);

  final MindMapViewState viewState;
  final MindMapMetrics metrics;
  final MindMapMeasurer measurer;
  final placed = <String, MindMapNodeLayout>{};

  _Item build(
    MindMapNode node,
    int depth,
    int colorIndex,
    MindMapSide side, {
    List<MindMapSide>? mainSides,
  }) {
    final role = switch (depth) {
      0 => MindMapRole.central,
      1 => MindMapRole.mainBranch,
      _ => MindMapRole.node,
    };
    final item = _Item(node, role, depth, colorIndex, side);
    final folded = node.children.isNotEmpty && viewState.isFolded(node);
    if (folded) item.hidden = _descendants(node);
    final text = measurer.measure(mindMapDisplayText(node, role), role);
    final roleMetrics = metrics.of(role);
    item.size = Size(
      _cardWidth(node, role, text.width, item.hidden),
      max(roleMetrics.height, text.height + 2 * roleMetrics.padY),
    );
    if (!folded) {
      item.children = [
        for (var i = 0; i < node.children.length; i++)
          build(
            node.children[i],
            depth + 1,
            depth == 0 ? i % 5 : colorIndex,
            mainSides == null ? side : mainSides[i],
          ),
      ];
    }
    item.band = max(item.size.height, _block(item.children));
    return item;
  }

  double _cardWidth(
    MindMapNode node,
    MindMapRole role,
    double text,
    int hidden,
  ) {
    final pad = metrics.of(role).padX;
    var width = pad + text;
    var trailing = pad;
    if (node.task != MindMapTask.none) {
      width += metrics.taskIconSize + metrics.taskGap;
    }
    final links = mindMapLinkRuns(node);
    if (links > 0) {
      width += links * metrics.chipWidth(0);
      trailing = MindMapMetrics.chipTrailing;
    }
    if (node.hasNote) {
      width += metrics.markerGap + metrics.markerIconSize;
      trailing = pad;
    }
    if (hidden > 0) {
      width += MindMapMetrics.badgeGap + metrics.badgeWidth(hidden);
      trailing = MindMapMetrics.badgeTrailing;
    }
    // An empty central node (a new map, before its title) is the new-map
    // card at least (#361, D3-01).
    // On the phone its padding is narrower by the same amount (pack 373:
    // 180.8).
    if (role == MindMapRole.central && mindMapIsEmpty(node)) {
      final narrower = 2 * (MindMapMetrics.desktop.central.padX - pad);
      return max(width + trailing, mindMapNewCardWidth - narrower);
    }
    return width + trailing;
  }

  /// The stacked height of [items]' bands with the gaps between them.
  double _block(List<_Item> items) {
    if (items.isEmpty) return 0;
    var total = 0.0;
    for (final item in items) {
      total += item.band;
    }
    return total + _gap(items.first) * (items.length - 1);
  }

  double _gap(_Item child) =>
      child.depth == 1 ? metrics.mainBranchGap : metrics.siblingGap;

  void placeCentral(_Item central) {
    final rect = Offset.zero & central.size;
    _add(central, rect, const []);
    for (final side in MindMapSide.values) {
      _placeStack(
        [
          for (final c in central.children)
            if (c.side == side) c,
        ],
        rect,
        side,
        metrics.centralGap,
      );
    }
  }

  void _place(_Item item, double inner, double top, Rect parent) {
    final right = item.side == MindMapSide.right;
    final rect = Rect.fromLTWH(
      right ? inner : inner - item.size.width,
      top + (item.band - item.size.height) / 2,
      item.size.width,
      item.size.height,
    );
    final start = right ? parent.centerRight : parent.centerLeft;
    final end = right ? rect.centerLeft : rect.centerRight;
    final midX = (start.dx + end.dx) / 2;
    _add(item, rect, [
      start,
      Offset(midX, start.dy),
      Offset(midX, end.dy),
      end,
    ]);
    _placeStack(item.children, rect, item.side, metrics.levelGap);
  }

  /// Places [stack] (children on one side) top to bottom, the block
  /// centred on [parent].
  void _placeStack(
    List<_Item> stack,
    Rect parent,
    MindMapSide side,
    double gap,
  ) {
    if (stack.isEmpty) return;
    final inner = side == MindMapSide.right
        ? parent.right + gap
        : parent.left - gap;
    var y = parent.center.dy - _block(stack) / 2;
    final between = _gap(stack.first);
    for (final child in stack) {
      _place(child, inner, y, parent);
      y += child.band + between;
    }
  }

  void _add(_Item item, Rect rect, List<Offset> connector) {
    placed[item.node.indexKey] = MindMapNodeLayout(
      node: item.node,
      rect: rect,
      role: item.role,
      side: item.side,
      depth: item.depth,
      colorIndex: item.colorIndex,
      hiddenCount: item.hidden,
      connector: connector,
    );
  }
}

/// The number of descendants under [node], nested ones once.
int _descendants(MindMapNode node) {
  var n = 0;
  for (final child in node.children) {
    n += 1 + _descendants(child);
  }
  return n;
}

/// The side of each main branch (R35, R36). Balanced: each main branch
/// weighs 1 plus its descendants (folded ones included); overrides stay on
/// their side and count there; the rest fill the right side in body order,
/// then the left, split where |right - left| is least, a tie giving the
/// right side more. Right: every branch on the right, overrides ignored.
List<MindMapSide> _mainSides(MindMapDocument doc, MindMapViewState viewState) {
  final mains = doc.mainBranches;
  final sides = List.filled(mains.length, MindMapSide.right);
  if (viewState.layout == MindMapLayoutStyle.right) return sides;
  var pinnedRight = 0;
  var pinnedLeft = 0;
  final free = <int>[];
  final weights = [for (final m in mains) 1 + _descendants(m)];
  for (var i = 0; i < mains.length; i++) {
    switch (viewState.sideOverride(mains[i])) {
      case MindMapSide.right:
        pinnedRight += weights[i];
      case MindMapSide.left:
        pinnedLeft += weights[i];
        sides[i] = MindMapSide.left;
      case null:
        free.add(i);
    }
  }
  var freeTotal = 0;
  for (final i in free) {
    freeTotal += weights[i];
  }
  var bestSplit = 0;
  int? bestDiff;
  var bestRight = 0;
  var prefix = 0;
  for (var k = 0; k <= free.length; k++) {
    if (k > 0) prefix += weights[free[k - 1]];
    final right = pinnedRight + prefix;
    final diff = (right - (pinnedLeft + freeTotal - prefix)).abs();
    if (bestDiff == null ||
        diff < bestDiff ||
        (diff == bestDiff && right > bestRight)) {
      bestSplit = k;
      bestDiff = diff;
      bestRight = right;
    }
  }
  for (var k = bestSplit; k < free.length; k++) {
    sides[free[k]] = MindMapSide.left;
  }
  return sides;
}

/// Lays out [doc] under [viewState] (R34-R39). The central card's top-left
/// is the origin; each side's main-branch block is centred on it, every
/// parent on its children block, left-side branches mirrored.
MindMapLayout layoutMindMap(
  MindMapDocument doc,
  MindMapViewState viewState,
  MindMapMetrics metrics,
  MindMapMeasurer measurer,
) {
  final builder = _Builder(viewState, metrics, measurer);
  final central = builder.build(
    doc.central,
    0,
    -1,
    MindMapSide.right,
    mainSides: _mainSides(doc, viewState),
  );
  builder.placeCentral(central);
  final nodes = <String, MindMapNodeLayout>{};
  var bounds = builder.placed['c']!.rect;
  for (final node in [doc.central, ...doc.nodes]) {
    final card = builder.placed[node.indexKey];
    if (card == null) continue;
    nodes[node.indexKey] = card;
    bounds = bounds.expandToInclude(card.rect);
  }
  return MindMapLayout(
    nodes: nodes,
    bounds: bounds,
    style: viewState.layout,
    metrics: metrics,
  );
}

/// The layout between [a] and [b] at [t] in 0..1, nodes matched by index
/// path (R37). A node only in [b] grows from its parent's outer-edge
/// midpoint and fades in; a node only in [a] is dropped for t > 0.
MindMapLayout lerpLayout(MindMapLayout a, MindMapLayout b, double t) {
  if (t <= 0) return a;
  if (t >= 1) return b;
  final nodes = <String, MindMapNodeLayout>{};
  for (final MapEntry(:key, value: to) in b.nodes.entries) {
    final from = a.nodes[key] ?? _seed(to, nodes);
    nodes[key] = MindMapNodeLayout(
      node: to.node,
      rect: Rect.lerp(from.rect, to.rect, t)!,
      role: to.role,
      side: to.side,
      depth: to.depth,
      colorIndex: to.colorIndex,
      hiddenCount: to.hiddenCount,
      connector: _lerpPoints(from.connector, to.connector, t),
      opacity: from.opacity + (to.opacity - from.opacity) * t,
    );
  }
  return MindMapLayout(
    nodes: nodes,
    bounds: Rect.lerp(a.bounds, b.bounds, t)!,
    style: b.style,
    metrics: b.metrics,
  );
}

/// Where a node only in the target layout starts: a zero-size card at its
/// (already interpolated) parent's outer-edge midpoint, transparent.
MindMapNodeLayout _seed(
  MindMapNodeLayout to,
  Map<String, MindMapNodeLayout> lerped,
) {
  final parentKey = mindMapParentKey(to.node);
  final parent = parentKey == null ? null : lerped[parentKey];
  if (parent == null) {
    return MindMapNodeLayout(node: to.node, rect: to.rect, opacity: 0);
  }
  final at = to.side == MindMapSide.right
      ? parent.rect.centerRight
      : parent.rect.centerLeft;
  return MindMapNodeLayout(
    node: to.node,
    rect: Rect.fromLTWH(at.dx, at.dy, 0, 0),
    connector: [at, at, at, at],
    opacity: 0,
  );
}

List<Offset> _lerpPoints(List<Offset> a, List<Offset> b, double t) {
  if (a.length != b.length) return b;
  return [for (var i = 0; i < b.length; i++) Offset.lerp(a[i], b[i], t)!];
}
