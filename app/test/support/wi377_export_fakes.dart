// WI #377 (C7, Spec #349 R56-R59, TD11): test doubles and byte readers for
// mind map export. A recording `MapExportSink`, a `FilePicker` fake that
// answers `saveFile`, PNG IHDR and pixel readers, a small PDF inspector, and
// the export size rules restated from TD11 (so tests compute what they
// expect without calling the composer).
//
// No real dialog, share sheet or file write outside a temp dir. Paths use
// `/vaults/My Vault`, never a home directory. Invented note text only.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/mind_map_export.dart';
import 'package:open_memex_app/src/state/mind_map_export_sink.dart';

import 'file_picker_fakes.dart';

/// Where the fake sink says it saved [fileName].
String wi377SavedPath(String fileName) => '/vaults/My Vault/Exports/$fileName';

/// A recording [MapExportSink]. Answers each save with [respond] (by
/// default: exported to [wi377SavedPath]); while [hold] is set, waits for it
/// first.
class Wi377FakeSink implements MapExportSink {
  /// Every request, in order.
  final List<MapExportRequest> requests = [];

  /// The answer to each save; may throw.
  MapExportOutcome Function(MapExportRequest request) respond = (r) =>
      MapExportOutcome.exported(wi377SavedPath(r.fileName));

  /// When set, each save waits for it before answering.
  Completer<void>? hold;

  /// How many saves have answered (returned or thrown).
  int answered = 0;

  @override
  Future<MapExportOutcome> save(MapExportRequest request) async {
    requests.add(request);
    try {
      final h = hold;
      if (h != null) await h.future;
      return respond(request);
    } finally {
      answered++;
    }
  }
}

/// One recorded `saveFile` call.
class Wi377SaveFileCall {
  Wi377SaveFileCall({
    required this.dialogTitle,
    required this.fileName,
    required this.type,
    required this.allowedExtensions,
  });

  final String? dialogTitle;
  final String? fileName;
  final FileType type;
  final List<String>? allowedExtensions;
}

/// A [FakeFilePicker] that also answers `saveFile` from [savePaths] (an
/// empty queue or a null entry: the person cancelled).
class Wi377SaveFilePicker extends FakeFilePicker {
  final List<String?> savePaths = [];
  final List<Wi377SaveFileCall> saveCalls = [];

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    saveCalls.add(
      Wi377SaveFileCall(
        dialogTitle: dialogTitle,
        fileName: fileName,
        type: type,
        allowedExtensions: allowedExtensions,
      ),
    );
    return savePaths.isEmpty ? null : savePaths.removeAt(0);
  }
}

/// Installs a fresh [Wi377SaveFilePicker] as `FilePicker.platform`.
Wi377SaveFilePicker installWi377SaveFilePicker() {
  final fake = Wi377SaveFilePicker();
  FilePicker.platform = fake;
  return fake;
}

// ------------------------------------------------------------------ sizes

/// TD11's PNG pixel ratio for a map whose bounds plus margin are [logical].
double wi377PixelRatio(ui.Size logical) =>
    math.min(2, 16384 / math.max(logical.width, logical.height));

/// The PNG size TD11 gives [logical] (rounded to whole px).
(int, int) wi377PixelSize(ui.Size logical) {
  final r = wi377PixelRatio(logical);
  return ((logical.width * r).round(), (logical.height * r).round());
}

// -------------------------------------------------------------------- PNG

/// The width and height in [png]'s IHDR chunk. Fails unless [png] starts
/// with the PNG signature and an IHDR chunk.
(int, int) pngIhdrSize(Uint8List png) {
  expect(png.length, greaterThan(24), reason: 'PNG bytes');
  expect(png.sublist(0, 8), [
    0x89,
    0x50,
    0x4E,
    0x47,
    0x0D,
    0x0A,
    0x1A,
    0x0A,
  ], reason: 'PNG signature');
  expect(ascii.decode(png.sublist(12, 16)), 'IHDR', reason: 'IHDR first');
  final data = ByteData.sublistView(png);
  return (data.getUint32(16), data.getUint32(20));
}

/// Decoded RGBA pixels of a PNG.
class Wi377Pixels {
  Wi377Pixels(this.width, this.height, this.rgba);

  final int width;
  final int height;
  final Uint8List rgba;

  /// The colour at ([x], [y]) as 0xRRGGBB.
  int at(num x, num y) {
    final i = 4 * (y.floor() * width + x.floor());
    return (rgba[i] << 16) | (rgba[i + 1] << 8) | rgba[i + 2];
  }

  /// Whether ([x], [y]) is within [tolerance] per channel of [color].
  bool near(num x, num y, ui.Color color, {int tolerance = 2}) {
    final c = at(x, y);
    final want = [
      (color.r * 255).round(),
      (color.g * 255).round(),
      (color.b * 255).round(),
    ];
    final got = [(c >> 16) & 0xff, (c >> 8) & 0xff, c & 0xff];
    for (var k = 0; k < 3; k++) {
      if ((want[k] - got[k]).abs() > tolerance) return false;
    }
    return true;
  }
}

/// Decodes [png] (call under real async: a plain `test`, or
/// `tester.runAsync` in a widget test).
Future<Wi377Pixels> decodeWi377Png(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  final frame = await codec.getNextFrame();
  final image = frame.image;
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  final out = Wi377Pixels(
    image.width,
    image.height,
    data!.buffer.asUint8List(),
  );
  image.dispose();
  codec.dispose();
  return out;
}

// -------------------------------------------------------------------- PDF

/// What a PDF's bytes say about its pages and images: read from the raw
/// bytes plus every small, non-image stream inflated (object streams and
/// content streams), so it works whether or not dictionaries are
/// compressed.
class Wi377Pdf {
  Wi377Pdf._(this.header, this.text);

  factory Wi377Pdf.parse(Uint8List bytes) {
    final raw = latin1.decode(bytes);
    final parts = StringBuffer(raw);
    final streamStart = RegExp(r'stream\r?\n');
    var from = 0;
    while (true) {
      final m = streamStart.firstMatch(raw.substring(from));
      if (m == null) break;
      final start = from + m.end;
      final end = raw.indexOf('endstream', start);
      if (end < 0) break;
      final dict = raw.substring(
        math.max(0, from + m.start - 400),
        from + m.start,
      );
      final dictStart = dict.lastIndexOf('<<');
      final own = dictStart < 0 ? dict : dict.substring(dictStart);
      final length = end - start;
      if (!own.contains('/Image') && length < 64 * 1024) {
        try {
          final inflated = zlib.decode(bytes.sublist(start, end));
          parts.write('\n');
          parts.write(latin1.decode(inflated, allowInvalid: true));
        } on FormatException {
          // not deflated
        } on Exception {
          // not deflated
        }
      }
      from = end + 'endstream'.length;
    }
    return Wi377Pdf._(
      raw.substring(0, math.min(8, raw.length)),
      parts.toString(),
    );
  }

  /// The pixel data of every image XObject in [bytes]: the stream bytes,
  /// inflated when the dictionary says `/FlateDecode`, in file order.
  static List<Uint8List> imageStreams(Uint8List bytes) {
    final raw = latin1.decode(bytes);
    final streamStart = RegExp(r'stream\r?\n');
    final out = <Uint8List>[];
    var from = 0;
    while (true) {
      final m = streamStart.firstMatch(raw.substring(from));
      if (m == null) break;
      final start = from + m.end;
      final end = raw.indexOf('endstream', start);
      if (end < 0) break;
      final dict = raw.substring(
        math.max(0, from + m.start - 400),
        from + m.start,
      );
      final own = dict.substring(math.max(0, dict.lastIndexOf('<<')));
      if (RegExp(r'/Subtype\s*/Image(?![A-Za-z])').hasMatch(own)) {
        var data = bytes.sublist(start, end);
        if (own.contains('/FlateDecode')) {
          data = Uint8List.fromList(zlib.decode(data));
        }
        out.add(data);
      }
      from = end + 'endstream'.length;
    }
    return out;
  }

  /// The first bytes (`%PDF-1.x`).
  final String header;

  /// The raw text plus inflated streams.
  final String text;

  static final _num = r'(-?[\d.]+)';

  /// Every `/MediaBox [x0 y0 x1 y1]` as a size.
  List<ui.Size> get mediaBoxes => [
    for (final m in RegExp(
      '/MediaBox\\s*\\[\\s*$_num\\s+$_num\\s+$_num\\s+$_num\\s*\\]',
    ).allMatches(text))
      ui.Size(
        double.parse(m.group(3)!) - double.parse(m.group(1)!),
        double.parse(m.group(4)!) - double.parse(m.group(2)!),
      ),
  ];

  /// The number of page objects (`/Type /Page`, not `/Pages`).
  int get pageCount =>
      RegExp(r'/Type\s*/Page(?![A-Za-z])').allMatches(text).length;

  /// The number of image XObjects.
  int get imageObjects =>
      RegExp(r'/Subtype\s*/Image(?![A-Za-z])').allMatches(text).length;

  /// The number of XObjects drawn (`/<name> Do`) in content streams.
  int get drawnObjects =>
      RegExp(r'/[A-Za-z0-9_.]+\s+Do(?![A-Za-z])').allMatches(text).length;

  /// The `/Width` and `/Height` of every image XObject dictionary.
  List<(int, int)> get imageSizes {
    final out = <(int, int)>[];
    for (final m in RegExp(r'/Subtype\s*/Image(?![A-Za-z])').allMatches(text)) {
      final dictStart = text.lastIndexOf('<<', m.start);
      final dictEnd = text.indexOf('>>', m.end);
      if (dictStart < 0 || dictEnd < 0) continue;
      final dict = text.substring(dictStart, dictEnd);
      final w = RegExp(r'/Width\s+(\d+)').firstMatch(dict);
      final h = RegExp(r'/Height\s+(\d+)').firstMatch(dict);
      if (w != null && h != null) {
        out.add((int.parse(w.group(1)!), int.parse(h.group(1)!)));
      }
    }
    return out;
  }

  /// The scale parts (a, d) of every `a b c d e f cm` with b = c = 0.
  List<(double, double)> get scaleMatrices => [
    for (final m in RegExp(
      '$_num\\s+0(?:\\.0+)?\\s+0(?:\\.0+)?\\s+$_num\\s+$_num\\s+$_num\\s+cm',
    ).allMatches(text))
      (double.parse(m.group(1)!).abs(), double.parse(m.group(2)!).abs()),
  ];
}
