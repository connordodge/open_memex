// Mind map export: the PNG and one-page PDF composer and the export file
// name (Spec #349 R56-R58, TD11; rulings D3, D16; WI #377; pack 377).
//
// The composer lays the map out with `layoutMindMap` and paints it with
// `paintMindMap(..., decorations: MindMapDecorations.none)` into a
// `PictureRecorder` (no mounted render tree): the whole map, bounds plus
// [kMindMapExportMargin] on every side, on the paint style's paper colour.
//
// WI #377 red-mode skeleton: signatures and neutral stubs only.

import 'dart:typed_data';

import 'package:flutter/painting.dart';

import 'mind_map_document.dart';
import 'mind_map_layout.dart';
import 'mind_map_paint.dart';
import 'mind_map_view_state.dart';

/// The export file formats: the file name extension and the word the save
/// dialog's title uses.
enum MapExportFormat {
  png('png', 'PNG'),
  pdf('pdf', 'PDF');

  const MapExportFormat(this.extension, this.label);

  /// `png` or `pdf`.
  final String extension;

  /// `PNG` or `PDF` (`Export “<title>” as PNG`).
  final String label;
}

/// The paper around the map bounds on every side, in logical px (pack 377).
const kMindMapExportMargin = 48.0;

/// The PNG pixel ratio, lowered so the longest side fits
/// [kMindMapExportMaxPixels] (TD11).
const kMindMapExportPixelRatio = 2.0;

/// The longest side of an exported PNG, in px (TD11).
const kMindMapExportMaxPixels = 16384.0;

/// The longest side of an exported PDF page, in pt (TD11).
const kMindMapExportMaxPoints = 14400.0;

/// A composed PNG.
class MindMapPngExport {
  const MindMapPngExport({
    required this.bytes,
    required this.width,
    required this.height,
    required this.pixelRatio,
    required this.logicalSize,
  });

  /// The PNG file.
  final Uint8List bytes;

  /// The image size in px (the PNG's IHDR).
  final int width;
  final int height;

  /// `min(2, 16384 / longest logical side)`.
  final double pixelRatio;

  /// The map bounds plus the margin, in logical px.
  final Size logicalSize;
}

/// A composed one-page PDF.
class MindMapPdfExport {
  const MindMapPdfExport({required this.bytes, required this.pageSize});

  /// The PDF file.
  final Uint8List bytes;

  /// The page box in pt: the bounds plus the margin (1 logical px = 1 pt),
  /// scaled down so neither side passes [kMindMapExportMaxPoints].
  final Size pageSize;
}

/// The PNG of [doc] under [viewState] (resolved against [doc] with
/// `forDocument`), laid out with [metrics] and [measurer] (by default
/// `mindMapTextMeasurer(metrics, textScaler: style.textScaler)`) and painted
/// in [style] (by default `MindMapPaintStyle.standard`) with no decorations.
Future<MindMapPngExport> composeMindMapPng({
  required MindMapDocument doc,
  required MindMapViewState viewState,
  MindMapMetrics metrics = MindMapMetrics.desktop,
  MindMapPaintStyle? style,
  MindMapMeasurer? measurer,
}) async => MindMapPngExport(
  bytes: Uint8List(0),
  width: 0,
  height: 0,
  pixelRatio: 0,
  logicalSize: Size.zero,
);

/// A one-page PDF of the same map as [composeMindMapPng]: the page is the
/// bounds plus the margin in pt (scaled so neither side passes 14,400 pt)
/// and holds the PNG rendering, filling the page.
Future<MindMapPdfExport> composeMindMapPdf({
  required MindMapDocument doc,
  required MindMapViewState viewState,
  MindMapMetrics metrics = MindMapMetrics.desktop,
  MindMapPaintStyle? style,
  MindMapMeasurer? measurer,
}) async => MindMapPdfExport(bytes: Uint8List(0), pageSize: Size.zero);

/// The export file name of a map titled [title]: `<title>.png` or
/// `<title>.pdf`, `/` and `:` replaced by `-`, `Mind map` for an empty title
/// (pack 377).
String mindMapExportFileName(String title, MapExportFormat format) => '';
