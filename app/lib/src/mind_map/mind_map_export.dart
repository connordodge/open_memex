// Mind map export: the PNG and one-page PDF composer and the export file
// name (Spec #349 R56-R58, TD11; rulings D3, D16; WI #377; pack 377).
//
// The composer lays the map out with `layoutMindMap` and paints it with
// `paintMindMap(..., decorations: MindMapDecorations.none)` into a
// `PictureRecorder` (no mounted render tree): the whole map, bounds plus
// [kMindMapExportMargin] on every side, on the paint style's paper colour.
// The PDF holds that same raster, drawn to fill one page of the bounds plus
// margin in pt (1 logical px = 1 pt), scaled down when a side passes
// [kMindMapExportMaxPoints].

import 'dart:math' show max, min;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:pdf/pdf.dart';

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
}) async {
  final raster = await _render(doc, viewState, metrics, style, measurer);
  try {
    final data = await raster.image.toByteData(format: ui.ImageByteFormat.png);
    return MindMapPngExport(
      bytes: data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      width: raster.image.width,
      height: raster.image.height,
      pixelRatio: raster.pixelRatio,
      logicalSize: raster.logicalSize,
    );
  } finally {
    raster.image.dispose();
  }
}

/// A one-page PDF of the same map as [composeMindMapPng]: the page is the
/// bounds plus the margin in pt (scaled so neither side passes 14,400 pt)
/// and holds the PNG rendering, filling the page.
Future<MindMapPdfExport> composeMindMapPdf({
  required MindMapDocument doc,
  required MindMapViewState viewState,
  MindMapMetrics metrics = MindMapMetrics.desktop,
  MindMapPaintStyle? style,
  MindMapMeasurer? measurer,
}) async {
  final raster = await _render(doc, viewState, metrics, style, measurer);
  final Uint8List rgb;
  final int width;
  final int height;
  try {
    final data = await raster.image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    );
    rgb = _packedRgb(
      data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
    width = raster.image.width;
    height = raster.image.height;
  } finally {
    raster.image.dispose();
  }
  final logical = raster.logicalSize;
  final scale = min(
    1.0,
    kMindMapExportMaxPoints / max(logical.width, logical.height),
  );
  final page = Size(logical.width * scale, logical.height * scale);
  final pdf = PdfDocument();
  // The paper is opaque: no soft mask, one image XObject. `alpha: false`
  // reads the buffer as packed RGB, 3 bytes a pixel.
  final image = PdfImage(
    pdf,
    image: rgb,
    width: width,
    height: height,
    alpha: false,
  );
  PdfPage(
    pdf,
    pageFormat: PdfPageFormat(page.width, page.height),
  ).getGraphics().drawImage(image, 0, 0, page.width, page.height);
  return MindMapPdfExport(bytes: await pdf.save(), pageSize: page);
}

/// [rgba] (4 bytes a pixel) with the alpha bytes dropped: 3 bytes a pixel.
/// The export paints opaque paper first, so no alpha is lost.
Uint8List _packedRgb(Uint8List rgba) {
  final pixels = rgba.length ~/ 4;
  final rgb = Uint8List(pixels * 3);
  for (var i = 0, o = 0; i < pixels * 4; i += 4, o += 3) {
    rgb[o] = rgba[i];
    rgb[o + 1] = rgba[i + 1];
    rgb[o + 2] = rgba[i + 2];
  }
  return rgb;
}

/// The whole map rasterised at the export pixel ratio.
typedef _Raster = ({ui.Image image, double pixelRatio, Size logicalSize});

Future<_Raster> _render(
  MindMapDocument doc,
  MindMapViewState viewState,
  MindMapMetrics metrics,
  MindMapPaintStyle? style,
  MindMapMeasurer? measurer,
) async {
  final paintStyle = style ?? MindMapPaintStyle.standard;
  final layout = layoutMindMap(
    doc,
    viewState.forDocument(doc),
    metrics,
    measurer ?? mindMapTextMeasurer(metrics, textScaler: paintStyle.textScaler),
  );
  final bounds = layout.bounds;
  final logical = Size(
    bounds.width + 2 * kMindMapExportMargin,
    bounds.height + 2 * kMindMapExportMargin,
  );
  final ratio = min(
    kMindMapExportPixelRatio,
    kMindMapExportMaxPixels / max(logical.width, logical.height),
  );
  final width = max(
    1,
    min(kMindMapExportMaxPixels, logical.width * ratio).round(),
  );
  final height = max(
    1,
    min(kMindMapExportMaxPixels, logical.height * ratio).round(),
  );

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    // paintMindMap fills no background: the paper first, over every pixel.
    ..drawRect(
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      Paint()..color = paintStyle.background,
    )
    ..scale(ratio)
    ..translate(
      kMindMapExportMargin - bounds.left,
      kMindMapExportMargin - bounds.top,
    );
  paintMindMap(
    canvas,
    layout,
    paintStyle,
    decorations: MindMapDecorations.none,
  );
  final picture = recorder.endRecording();
  try {
    return (
      image: await picture.toImage(width, height),
      pixelRatio: ratio,
      logicalSize: logical,
    );
  } finally {
    picture.dispose();
  }
}

/// The export file name of a map titled [title]: `<title>.png` or
/// `<title>.pdf`, `/` and `:` replaced by `-`, `Mind map` for an empty title
/// (pack 377).
String mindMapExportFileName(String title, MapExportFormat format) {
  final name = mindMapExportTitle(title).replaceAll(RegExp('[/:]'), '-');
  return '$name.${format.extension}';
}

/// The name an export gives a map titled [title]: [title], or `Mind map`
/// when it is blank (pack 377).
String mindMapExportTitle(String title) =>
    title.trim().isEmpty ? 'Mind map' : title;
