// WI #375 (C5): pixel probes for the drag's target marks, shared by the
// desktop and the phone drag tests (review r1 F4).
//
// The marks (the slot bar, the move-into ring, the side zone) are a few
// hundred pixels, under the goldens' 0.5% bound, so a test reads the rendered
// frame itself: how many columns of a thin strip show the accent green.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show OffsetLayer;
import 'package:flutter/widgets.dart' show Color, Offset, Rect;
import 'package:flutter_test/flutter_test.dart';

import 'mind_map_drag_rig.dart';

/// The rendered pixels of a global rect, 1 px each.
class Wi375Pixels {
  Wi375Pixels(this.left, this.top, this.width, this.bytes);

  final int left;
  final int top;
  final int width;
  final Uint8List bytes;

  Color at(int x, int y) {
    final i = ((y - top) * width + (x - left)) * 4;
    return Color.fromARGB(bytes[i + 3], bytes[i], bytes[i + 1], bytes[i + 2]);
  }
}

Future<Wi375Pixels> wi375Grab(WidgetTester tester, Rect rect) async {
  final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
  final area = Rect.fromLTRB(
    rect.left.floorToDouble(),
    rect.top.floorToDouble(),
    rect.right.ceilToDouble(),
    rect.bottom.ceilToDouble(),
  );
  final bytes = await tester.runAsync(() async {
    final image = await layer.toImage(area);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  return Wi375Pixels(
    area.left.toInt(),
    area.top.toInt(),
    area.width.toInt(),
    bytes!,
  );
}

/// Whether [c] is the accent green (`OmColors.accent`, 7CFFB2) at 40% or more
/// over the dark map: green well over red and blue.
bool wi375Accentish(Color c) {
  final r = wi375Channel(c, 0);
  final g = wi375Channel(c, 1);
  final b = wi375Channel(c, 2);
  return g >= 100 && g - r >= 40 && g - b >= 20;
}

/// How much of the pixel strips [strips] (each a few rows tall, one column
/// per pixel) shows the accent green, over the columns no [overlays] rect
/// covers: (columns counted, columns with an accent pixel).
Future<(int, int)> wi375Ink(
  WidgetTester tester,
  List<Rect> strips,
  List<Rect> overlays,
) async {
  var all = strips.first;
  for (final s in strips.skip(1)) {
    all = all.expandToInclude(s);
  }
  final img = await wi375Grab(tester, all);
  var counted = 0;
  var inked = 0;
  for (final s in strips) {
    for (var x = s.left.floor(); x < s.right.floor(); x++) {
      final probe = Offset(x + 0.5, s.center.dy);
      if (overlays.any((o) => o.contains(probe))) continue;
      counted++;
      for (var y = s.top.floor(); y < s.bottom.ceil(); y++) {
        if (wi375Accentish(img.at(x, y))) {
          inked++;
          break;
        }
      }
    }
  }
  return (counted, inked);
}

/// A strip [rows] tall centred on row [y], from [x0] to [x1].
Rect wi375Strip(double x0, double x1, double y, {double rows = 3}) =>
    Rect.fromLTRB(x0, y - rows / 2, x1, y + rows / 2);
