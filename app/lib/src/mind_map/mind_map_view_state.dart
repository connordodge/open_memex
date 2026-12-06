// Pure-Dart mind map view state: the `mind_map` frontmatter key (Spec #349
// R15, R17, TD3; ruling D4; WI #355). No Flutter imports, no dart:ui.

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
  }) : _folded = null,
       _sideNodes = null;

  const MindMapViewState._resolved(
    this._folded,
    this._sideNodes, {
    required this.layout,
    required this.collapsed,
    required this.sides,
  });

  /// Reads the `mind_map` value leniently (D4): null or `{}` give the
  /// defaults, each malformed entry is ignored and the rest kept, unknown
  /// keys are ignored. Never throws.
  ///
  /// A `collapsed` path holding any non-string is dropped whole; a `sides`
  /// map with any non-string key is ignored whole.
  factory MindMapViewState.fromJson(Object? json) {
    if (json is! Map) return const MindMapViewState();
    final layout = json['layout'] == MindMapLayoutStyle.right.name
        ? MindMapLayoutStyle.right
        : MindMapLayoutStyle.balanced;
    final collapsed = <List<String>>[];
    final rawCollapsed = json['collapsed'];
    if (rawCollapsed is List) {
      for (final path in rawCollapsed) {
        if (path is List && path.every((text) => text is String)) {
          collapsed.add(List<String>.unmodifiable(path));
        }
      }
    }
    final sides = <String, MindMapSide>{};
    final rawSides = json['sides'];
    if (rawSides is Map && rawSides.keys.every((key) => key is String)) {
      for (final MapEntry(:key, :value) in rawSides.entries) {
        final side = _sideByName[value];
        if (side != null) sides[key as String] = side;
      }
    }
    return MindMapViewState(
      layout: layout,
      collapsed: List.unmodifiable(collapsed),
      sides: Map.unmodifiable(sides),
    );
  }

  final MindMapLayoutStyle layout;

  /// Folded nodes as node-text paths; `[]` is the central node.
  final List<List<String>> collapsed;

  /// Side overrides keyed by main-branch text.
  final Map<String, MindMapSide> sides;

  /// The folded nodes, after [forDocument]; null before.
  final Set<MindMapNode>? _folded;

  /// The overridden main branches, after [forDocument]; null before.
  final Map<MindMapNode, MindMapSide>? _sideNodes;

  /// Only the non-default keys (D4): `{}` for the defaults. `collapsed` and
  /// `sides` keep their order.
  Map<String, Object?> toJson() => {
    if (layout != MindMapLayoutStyle.balanced) 'layout': layout.name,
    if (collapsed.isNotEmpty)
      'collapsed': [for (final path in collapsed) List<String>.of(path)],
    if (sides.isNotEmpty)
      'sides': {
        for (final MapEntry(:key, :value) in sides.entries) key: value.name,
      },
  };

  /// This state against [doc] (R17, D4): entries that match no node are
  /// dropped, a path matching repeated sibling texts applies to the first
  /// match, `collapsed` is in node body order (the central node first) and
  /// `sides` in main-branch body order.
  MindMapViewState forDocument(MindMapDocument doc) {
    final folded = Set<MindMapNode>.identity();
    for (final path in collapsed) {
      final node = doc.nodeAtTextPath(path);
      if (node != null) folded.add(node);
    }
    final overridden = Map<MindMapNode, MindMapSide>.identity();
    for (final MapEntry(:key, :value) in sides.entries) {
      final node = doc.nodeAtTextPath([key]);
      if (node != null) overridden[node] = value;
    }
    final orderedFolded = [
      for (final node in [doc.central, ...doc.nodes])
        if (folded.contains(node)) node,
    ];
    final orderedSides = {
      for (final node in doc.mainBranches)
        if (overridden.containsKey(node)) node: overridden[node]!,
    };
    return MindMapViewState._resolved(
      folded,
      overridden,
      layout: layout,
      collapsed: List.unmodifiable([
        for (final node in orderedFolded) node.textPath,
      ]),
      sides: Map.unmodifiable({
        for (final MapEntry(:key, :value) in orderedSides.entries)
          key.text: value,
      }),
    );
  }

  /// Whether [node] is folded. After [forDocument] only the first of
  /// repeated sibling texts matches; before, any node whose text path is in
  /// [collapsed].
  bool isFolded(MindMapNode node) {
    final folded = _folded;
    if (folded != null) return folded.contains(node);
    return collapsed.any((path) => _samePath(path, node.textPath));
  }

  /// The side override of [mainBranch], or null for the automatic side.
  /// After [forDocument] only the first of repeated main-branch texts
  /// matches; before, any main branch with that text.
  MindMapSide? sideOverride(MindMapNode mainBranch) {
    final sideNodes = _sideNodes;
    if (sideNodes != null) return sideNodes[mainBranch];
    if (mainBranch.indexPath.length != 1) return null;
    return sides[mainBranch.text];
  }
}

const _sideByName = {'left': MindMapSide.left, 'right': MindMapSide.right};

bool _samePath(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
