// The one mind map painter (Spec #349 R8, R11, R25, R26, R28, R38, R42, R45,
// R70; rulings D3, TD11; WI #357). Every map view (desktop A5, phone C2)
// and export (C7) paint through [paintMindMap]: "No second painter".
//
// Looks: design/348-mind-maps/packs/357.md and _common.md ("cards & elbows",
// decorations). Not painted here: the drag ghost, drop pill and slot bar
// (C5), the "+" handle (A6), menus and the edit field's caret and text.

import 'package:flutter/painting.dart';

import '../theme/colors.dart';
import 'mind_map_layout.dart';

/// The painter's colours, from theme tokens only.
class MindMapPaintStyle {
  const MindMapPaintStyle({
    required this.background,
    required this.centralFill,
    required this.centralBorder,
    required this.mainFillBase,
    required this.nodeFill,
    required this.nodeBorder,
    required this.text,
    required this.nodeText,
    required this.meta,
    required this.placeholder,
    required this.accent,
    required this.accentGlow,
    required this.shadow,
    required this.info,
    required this.infoBg,
    required this.agent,
    required this.badgeFill,
    required this.branchHues,
  });

  /// The app theme's style.
  static final standard = MindMapPaintStyle(
    background: OmColors.surface0,
    centralFill: OmColors.surface4,
    centralBorder: OmColors.lineStrong,
    mainFillBase: OmColors.surface2,
    nodeFill: OmColors.surface3,
    nodeBorder: OmColors.line3,
    text: OmColors.fg0,
    nodeText: OmColors.fg1,
    meta: OmColors.fg2,
    placeholder: OmColors.fg3,
    accent: OmColors.accent,
    accentGlow: OmColors.accentGlow,
    shadow: OmColors.dialogShadow,
    info: OmColors.info,
    infoBg: OmColors.infoBg,
    agent: OmColors.agent,
    badgeFill: OmColors.surface5,
    branchHues: OmColors.branchHues,
  );

  /// The map canvas behind the cards.
  final Color background;
  final Color centralFill;
  final Color centralBorder;

  /// A main-branch card is its hue at 16% over this.
  final Color mainFillBase;
  final Color nodeFill;
  final Color nodeBorder;

  /// Central and main-branch text, find outlines.
  final Color text;

  /// Node text.
  final Color nodeText;

  /// Done-task text, the note marker, the open task box, the editing border.
  final Color meta;

  /// An empty node's placeholder.
  final Color placeholder;
  final Color accent;
  final Color accentGlow;
  final Color shadow;
  final Color info;
  final Color infoBg;
  final Color agent;
  final Color badgeFill;

  /// The branch hues a node's colour index points into.
  final List<Color> branchHues;
}

/// View-only looks, behind flags so export (which passes [none]) never
/// shows them (D3, TD11). Nodes are named by index key (`c`, `0.2.1`).
class MindMapDecorations {
  const MindMapDecorations({
    this.selected,
    this.editing,
    this.findMatches = const {},
    this.currentMatch,
    this.matchRanges = const {},
    this.dimmed,
    this.glow = const {},
  });

  /// No decoration: what export paints.
  static const none = MindMapDecorations();

  /// The selected node: 2 px accent ring with glow, card lifted 2 px (R25).
  final String? selected;

  /// The node being edited: paper fill, 1 px border, no ring (R26).
  final String? editing;

  /// Find's other matches: a dashed neutral outline (R42; C6 supplies).
  final Set<String> findMatches;

  /// Find's current match: a solid neutral outline, its text on a chip.
  final String? currentMatch;

  /// The matched text range of a match, by node key; absent means the
  /// whole text.
  final Map<String, TextRange> matchRanges;

  /// The root of a dragged branch: it and its subtree, connectors included,
  /// dim in place (R70; C5 supplies).
  final String? dimmed;

  /// Nodes glowing after a live update (D3-16; A5 supplies).
  final Set<String> glow;
}

/// Paints [layout] onto [canvas] in map coordinates.
void paintMindMap(
  Canvas canvas,
  MindMapLayout layout,
  MindMapPaintStyle style, {
  MindMapDecorations decorations = MindMapDecorations.none,
}) {}

/// The measurer the map views and export use: each role's text style from
/// [metrics], scaled by [textScaler] (R91).
MindMapMeasurer mindMapTextMeasurer(
  MindMapMetrics metrics, {
  TextScaler textScaler = TextScaler.noScaling,
}) => MindMapMeasurer((text, role) => Size.zero);
