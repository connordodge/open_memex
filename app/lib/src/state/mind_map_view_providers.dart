// The desktop Map view's in-memory state (Spec #349 TD7, R43, L27; rulings
// D17, D18; WI #359): the per-tab Map/Text mode and the per-map viewport.
// Both live for the app session only (never persisted).

import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../mind_map/mind_map_layout.dart';
import 'tabs_state.dart';

/// Which view a mind map tab shows (TD7).
enum MindMapViewMode { map, text }

/// The key of [tab]'s Map/Text mode (TD7): a note tab's `tabId`; for a
/// canvas tab zoomed into a note, the canvas tab's `tabId` and that note, so
/// each map zoomed from one canvas tab has its own mode. Null for a tab that
/// shows no note.
String? mindMapModeKey(WorkspaceTab tab) => switch (tab) {
  NoteTab() => tab.tabId,
  CanvasTab(:final zoomedNoteId?) => '${tab.tabId}/$zoomedNoteId',
  _ => null,
};

/// The view mode of one tab, keyed by [mindMapModeKey] (TD7, D17): Map
/// until the person switches, in memory. A mode lasts while an open tab
/// shows that key: closing the tab, or moving it to another entry (a
/// navigate, Back, Forward, leaving a canvas zoom), resets it, so every
/// opening of a map lands in Map view (R23). Switching between open tabs
/// keeps it.
final mindMapViewModeProvider = StateProvider.family<MindMapViewMode, String>((
  ref,
  key,
) {
  ref.listen<bool>(
    tabsProvider.select((s) => s.tabs.any((t) => mindMapModeKey(t) == key)),
    (_, open) {
      if (!open) ref.invalidateSelf();
    },
  );
  return MindMapViewMode.map;
});

/// The zoom limits of the map (the canvas's, `canvas_view.dart`).
const kMindMapMinZoom = 0.1;
const kMindMapMaxZoom = 4.0;

/// One step of the cluster's `+` / `−` and the zoom keys (pack 359: ×1.25,
/// ÷1.25).
const kMindMapZoomStep = 1.25;

/// The space a fit leaves between the map's bounds and each edge of the map
/// area (lead default).
const kMindMapFitPadding = 48.0;

/// The least space kept between the selected node and the map area's edges
/// when a reflow would move it out of view (R37).
const kMindMapKeepInViewMargin = 24.0;

/// A map's pan and zoom. A map point `p` (layout coordinates, the central
/// card's top-left at the origin) shows at `offset + p * zoom` in the map
/// area's local coordinates (the area under the top bar, Key
/// `mind-map-canvas`).
class MindMapViewport {
  const MindMapViewport({this.offset = Offset.zero, this.zoom = 1});

  final Offset offset;
  final double zoom;

  /// Where map rect [r] shows in the map area.
  Rect toView(Rect r) => Rect.fromLTWH(
    offset.dx + r.left * zoom,
    offset.dy + r.top * zoom,
    r.width * zoom,
    r.height * zoom,
  );

  /// The map point under map-area point [p].
  Offset toMap(Offset p) => (p - offset) / zoom;

  @override
  bool operator ==(Object other) =>
      other is MindMapViewport && other.offset == offset && other.zoom == zoom;

  @override
  int get hashCode => Object.hash(offset, zoom);

  @override
  String toString() => 'MindMapViewport($offset, $zoom)';
}

/// [zoom] within [kMindMapMinZoom]..[kMindMapMaxZoom].
double clampMindMapZoom(double zoom) =>
    math.min(kMindMapMaxZoom, math.max(kMindMapMinZoom, zoom));

/// The viewport that shows all of [bounds] in a map area of [size], centred,
/// with [kMindMapFitPadding] around it, at most 100% (R43).
MindMapViewport mindMapFit(Size size, Rect bounds) {
  final room = Size(
    math.max(1, size.width - 2 * kMindMapFitPadding),
    math.max(1, size.height - 2 * kMindMapFitPadding),
  );
  var zoom = 1.0;
  if (bounds.width > 0) zoom = math.min(zoom, room.width / bounds.width);
  if (bounds.height > 0) zoom = math.min(zoom, room.height / bounds.height);
  zoom = clampMindMapZoom(zoom);
  return MindMapViewport(
    offset: size.center(Offset.zero) - bounds.center * zoom,
    zoom: zoom,
  );
}

/// One map's viewport (D17), with the API the zoom keys (#360) and Find in
/// map (#376) drive. Null until the map is first shown in this session; the
/// first show zooms to fit, capped at 100% (R43).
class MindMapViewportController extends StateNotifier<MindMapViewport?> {
  MindMapViewportController() : super(null);

  Size? _size;
  MindMapLayout? _layout;

  /// The view reports the map area's [size] and the [layout] it shows, so
  /// the commands below can fit, centre and keep nodes in view.
  void attach({required Size size, required MindMapLayout layout}) {
    _size = size;
    _layout = layout;
  }

  /// The fit of the attached layout, or null before the view attached.
  MindMapViewport? get fitted {
    final size = _size;
    final layout = _layout;
    if (size == null || layout == null) return null;
    return mindMapFit(size, layout.bounds);
  }

  /// The map's first show in this session: zooms to fit (R43). Nothing once
  /// the map has a viewport.
  void showFirst() {
    if (state == null) zoomToFit();
  }

  /// Sets the viewport (a pan or a zoom gesture), zoom clamped to
  /// [kMindMapMinZoom]..[kMindMapMaxZoom].
  void set(MindMapViewport viewport) {
    state = MindMapViewport(
      offset: viewport.offset,
      zoom: clampMindMapZoom(viewport.zoom),
    );
  }

  /// Fits the whole map in the map area, capped at 100%.
  void zoomToFit() {
    final fit = fitted;
    if (fit != null) state = fit;
  }

  /// Centres the node at index path [path] (`[]` is the central node),
  /// keeping the zoom. Nothing for a node that is not shown.
  void centreOn(List<int> path) {
    final size = _size;
    final card = _layout?.nodes[_key(path)];
    final now = state ?? fitted;
    if (size == null || card == null || now == null) return;
    state = MindMapViewport(
      offset: size.center(Offset.zero) - card.rect.center * now.zoom,
      zoom: now.zoom,
    );
  }

  /// 100%, keeping the map area's centre.
  void actualSize() => _zoomAboutCentre((_) => 1);

  /// One [kMindMapZoomStep] in, about the map area's centre.
  void zoomIn() => _zoomAboutCentre((z) => z * kMindMapZoomStep);

  /// One [kMindMapZoomStep] out, about the map area's centre.
  void zoomOut() => _zoomAboutCentre((z) => z / kMindMapZoomStep);

  /// Zooms to [zoom] (clamped) keeping map-area point [focal] on the same
  /// map point.
  void zoomAt(Offset focal, double zoom) {
    final now = state ?? fitted;
    if (now == null) return;
    final next = clampMindMapZoom(zoom);
    state = MindMapViewport(
      offset: focal - now.toMap(focal) * next,
      zoom: next,
    );
  }

  /// Pans the least needed to bring map rect [target] inside the map area
  /// with [kMindMapKeepInViewMargin] around it (R37). Nothing when it is
  /// already inside.
  void keepInView(Rect target) {
    final size = _size;
    final now = state;
    if (size == null || now == null) return;
    final shown = now.toView(target);
    final dx = _shift(shown.left, shown.right, size.width);
    final dy = _shift(shown.top, shown.bottom, size.height);
    if (dx == 0 && dy == 0) return;
    state = MindMapViewport(
      offset: now.offset + Offset(dx, dy),
      zoom: now.zoom,
    );
  }

  /// The least move along one axis that brings [lo]..[hi] inside
  /// `margin..extent - margin`; the leading edge wins when it does not fit.
  static double _shift(double lo, double hi, double extent) {
    const m = kMindMapKeepInViewMargin;
    if (lo < m) return m - lo;
    if (hi > extent - m) return math.max(m - lo, extent - m - hi);
    return 0;
  }

  void _zoomAboutCentre(double Function(double zoom) next) {
    final size = _size;
    final now = state ?? fitted;
    if (size == null || now == null) return;
    zoomAt(size.center(Offset.zero), next(now.zoom));
  }

  static String _key(List<int> path) => path.isEmpty ? 'c' : path.join('.');
}

/// The viewport of one map, keyed by note id, in memory for the app session
/// (D17, L27; like `canvasViewportProvider`).
final mindMapViewportProvider =
    StateNotifierProvider.family<
      MindMapViewportController,
      MindMapViewport?,
      String
    >((ref, noteId) => MindMapViewportController());
