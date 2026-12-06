// The desktop Map view's in-memory state (Spec #349 TD7, R43, L27; rulings
// D17, D18; WI #359): the per-tab Map/Text mode and the per-map viewport.
// Both live for the app session only (never persisted).

import 'dart:ui' show Offset, Size;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../mind_map/mind_map_layout.dart';

/// Which view a mind map tab shows (TD7).
enum MindMapViewMode { map, text }

/// The view mode of one tab, keyed by the tab's `tabId` (TD7, D17): Map
/// until the person switches, in memory.
final mindMapViewModeProvider = StateProvider.family<MindMapViewMode, String>(
  (ref, tabId) => MindMapViewMode.map,
);

/// The zoom limits of the map (the canvas's, `canvas_view.dart`).
const kMindMapMinZoom = 0.1;
const kMindMapMaxZoom = 4.0;

/// One step of the cluster's `+` / `−` and the zoom keys (pack 359: ×1.25,
/// ÷1.25).
const kMindMapZoomStep = 1.25;

/// A map's pan and zoom. A map point `p` (layout coordinates, the central
/// card's top-left at the origin) shows at `offset + p * zoom` in the map
/// area's local coordinates (the area under the top bar, Key
/// `mind-map-canvas`).
class MindMapViewport {
  const MindMapViewport({this.offset = Offset.zero, this.zoom = 1});

  final Offset offset;
  final double zoom;
}

/// One map's viewport (D17), with the API the zoom keys (#360) and Find in
/// map (#376) drive. Null until the map is first shown in this session; the
/// first show zooms to fit, capped at 100% (R43).
class MindMapViewportController extends StateNotifier<MindMapViewport?> {
  MindMapViewportController() : super(null);

  /// The view reports the map area's [size] and the [layout] it shows, so
  /// the commands below can fit, centre and keep nodes in view.
  void attach({required Size size, required MindMapLayout layout}) {}

  /// Sets the viewport (a pan or a zoom gesture), zoom clamped to
  /// [kMindMapMinZoom]..[kMindMapMaxZoom].
  void set(MindMapViewport viewport) {}

  /// Fits the whole map in the map area, capped at 100%.
  void zoomToFit() {}

  /// Centres the node at index path [path] (`[]` is the central node),
  /// keeping the zoom.
  void centreOn(List<int> path) {}

  /// 100%, keeping the map area's centre.
  void actualSize() {}

  /// One [kMindMapZoomStep] in, about the map area's centre.
  void zoomIn() {}

  /// One [kMindMapZoomStep] out, about the map area's centre.
  void zoomOut() {}
}

/// The viewport of one map, keyed by note id, in memory for the app session
/// (D17, L27; like `canvasViewportProvider`).
final mindMapViewportProvider =
    StateNotifierProvider.family<
      MindMapViewportController,
      MindMapViewport?,
      String
    >((ref, noteId) => MindMapViewportController());
