// Mind map layout (Spec #349 TD5, TD9, R34-R39, R91; ruling D3; WI #357):
// the one automatic layout every map view, the drop geometry and export read.
// Pure: no package:flutter, only dart:ui geometry and the model (AC 1).
//
// Design pack: design/348-mind-maps/packs/357.md and _common.md (desktop and
// phone numbers, spacing, connectors).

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
  static const desktop = MindMapMetrics();

  /// Boards P2/P4 at 100% (cards 34 tall, sibling gap 10: R39).
  static const phone = MindMapMetrics();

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

  /// The size of [text] in [role]'s style; cached.
  Size measure(String text, MindMapRole role) => Size.zero;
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

/// Lays out [doc] under [viewState] (R34-R39).
MindMapLayout layoutMindMap(
  MindMapDocument doc,
  MindMapViewState viewState,
  MindMapMetrics metrics,
  MindMapMeasurer measurer,
) => const MindMapLayout();

/// The layout between [a] and [b] at [t] in 0..1, nodes matched by index
/// path (R37). A node only in [b] grows from its parent's outer-edge
/// midpoint and fades in; a node only in [a] is dropped for t > 0.
MindMapLayout lerpLayout(MindMapLayout a, MindMapLayout b, double t) =>
    const MindMapLayout();
