// Pure-Dart mind map view state: the `mind_map` frontmatter key (Spec #349
// R15, R17, TD3; ruling D4; WI #355). No Flutter imports, no dart:ui.
//
// SKELETON (test(#355)): signatures and neutral stubs only.

import 'mind_map_document.dart';

/// The map's layout style (R15). A3 owns the name `MindMapLayout`.
enum MindMapLayoutStyle { balanced, right }

/// A main branch's side override (R15).
enum MindMapSide { left, right }

/// A mind map's view state (TD3).
class MindMapViewState {
  const MindMapViewState({
    this.layout = MindMapLayoutStyle.balanced,
    this.collapsed = const [],
    this.sides = const {},
  });

  /// Reads the `mind_map` value leniently (D4): null or `{}` give the
  /// defaults, each malformed entry is ignored and the rest kept, unknown
  /// keys are ignored. Never throws.
  factory MindMapViewState.fromJson(Object? json) => const MindMapViewState();

  final MindMapLayoutStyle layout;

  /// Folded nodes as node-text paths; `[]` is the central node.
  final List<List<String>> collapsed;

  /// Side overrides keyed by main-branch text.
  final Map<String, MindMapSide> sides;

  /// Only the non-default keys (D4): `{}` for the defaults.
  Map<String, Object?> toJson() => const {};

  /// This state against [doc] (R17, D4): entries that match no node are
  /// dropped, a path matching repeated sibling texts applies to the first
  /// match, `collapsed` is in node body order and `sides` in main-branch
  /// body order.
  MindMapViewState forDocument(MindMapDocument doc) => this;

  /// Whether [node] is folded.
  bool isFolded(MindMapNode node) => false;

  /// The side override of [mainBranch], or null for the automatic side.
  MindMapSide? sideOverride(MindMapNode mainBranch) => null;
}
