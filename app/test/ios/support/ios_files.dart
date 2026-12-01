// Readers for the committed iOS target (#250, Spec #248): the XML Info.plist,
// the OpenStep-style project.pbxproj, PNG headers and pixels, and the list of
// tracked files under app/ios.
//
// Pure Dart on purpose (no plutil, no sips), so the tests read the files the
// same way on any host. `flutter test` runs with `app/` as the working
// directory, so every path here is relative to the app package root.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

const iosInfoPlistPath = 'ios/Runner/Info.plist';
const iosPbxprojPath = 'ios/Runner.xcodeproj/project.pbxproj';
const iosAppIconSetPath = 'ios/Runner/Assets.xcassets/AppIcon.appiconset';
const iosPackageResolvedPath =
    'ios/Runner.xcworkspace/xcshareddata/swiftpm/Package.resolved';
const iosRunnerDir = 'ios/Runner';

/// Reads [path] and fails the test (by assertion) when it does not exist.
String readIosText(String path) {
  final f = File(path);
  expect(f.existsSync(), isTrue, reason: '$path exists under app/');
  return f.readAsStringSync();
}

// ---------------------------------------------------------------------------
// XML property lists.

/// The top-level dictionary of the XML plist at [path].
Map<String, Object?> readXmlPlist(String path) {
  final doc = XmlDocument.parse(readIosText(path));
  final root = doc.rootElement;
  expect(root.name.local, 'plist', reason: '$path is an XML plist');
  final top = root.childElements.toList();
  expect(top, hasLength(1), reason: '$path has one top-level value');
  final value = _plistValue(top.single);
  expect(value, isA<Map<String, Object?>>(), reason: '$path holds a dict');
  return value! as Map<String, Object?>;
}

Object? _plistValue(XmlElement e) {
  switch (e.name.local) {
    case 'dict':
      final kids = e.childElements.toList();
      final out = <String, Object?>{};
      for (var i = 0; i + 1 < kids.length; i += 2) {
        expect(kids[i].name.local, 'key', reason: 'dict entries are key/value');
        final key = kids[i].innerText;
        expect(out.containsKey(key), isFalse, reason: 'duplicate key $key');
        out[key] = _plistValue(kids[i + 1]);
      }
      expect(kids.length.isEven, isTrue, reason: 'dict has a value per key');
      return out;
    case 'array':
      return e.childElements.map(_plistValue).toList();
    case 'string':
      return e.innerText;
    case 'true':
      return true;
    case 'false':
      return false;
    case 'integer':
      return int.parse(e.innerText.trim());
    case 'real':
      return double.parse(e.innerText.trim());
    default:
      return '<${e.name.local}>${e.innerText}';
  }
}

// ---------------------------------------------------------------------------
// OpenStep property lists (project.pbxproj).

/// Parses an OpenStep ("old-style ASCII") plist: dicts, arrays, quoted and
/// bare strings, with `/* */` and `//` comments.
Object parseOpenStepPlist(String src) {
  final p = _OpenStepParser(src);
  final v = p.value();
  p.skip();
  return v;
}

class _OpenStepParser {
  _OpenStepParser(this.s);

  final String s;
  var i = 0;

  void skip() {
    while (i < s.length) {
      final c = s[i];
      if (c == ' ' || c == '\t' || c == '\n' || c == '\r') {
        i++;
      } else if (s.startsWith('//', i)) {
        final nl = s.indexOf('\n', i);
        i = nl < 0 ? s.length : nl + 1;
      } else if (s.startsWith('/*', i)) {
        final end = s.indexOf('*/', i + 2);
        if (end < 0) throw FormatException('unterminated comment at $i');
        i = end + 2;
      } else {
        return;
      }
    }
  }

  Object value() {
    skip();
    if (i >= s.length) throw const FormatException('unexpected end');
    final c = s[i];
    if (c == '{') return dict();
    if (c == '(') return array();
    if (c == '"') return quoted();
    return bare();
  }

  Map<String, Object> dict() {
    i++; // {
    final out = <String, Object>{};
    while (true) {
      skip();
      if (s[i] == '}') {
        i++;
        return out;
      }
      final key = value() as String;
      skip();
      if (s[i] != '=') throw FormatException('expected = at $i');
      i++;
      final v = value();
      skip();
      if (s[i] != ';') throw FormatException('expected ; at $i');
      i++;
      out[key] = v;
    }
  }

  List<Object> array() {
    i++; // (
    final out = <Object>[];
    while (true) {
      skip();
      if (s[i] == ')') {
        i++;
        return out;
      }
      out.add(value());
      skip();
      if (s[i] == ',') {
        i++;
      } else if (s[i] != ')') {
        throw FormatException('expected , or ) at $i');
      }
    }
  }

  String quoted() {
    i++; // "
    final out = StringBuffer();
    while (i < s.length && s[i] != '"') {
      if (s[i] == r'\' && i + 1 < s.length) {
        final n = s[i + 1];
        out.write(switch (n) {
          'n' => '\n',
          't' => '\t',
          _ => n,
        });
        i += 2;
      } else {
        out.write(s[i++]);
      }
    }
    i++; // "
    return out.toString();
  }

  String bare() {
    final start = i;
    while (i < s.length && RegExp(r'[A-Za-z0-9_$/:.\-+]').hasMatch(s[i])) {
      i++;
    }
    if (i == start) throw FormatException('unexpected "${s[i]}" at $i');
    return s.substring(start, i);
  }
}

/// The Xcode project: its objects, the project object and its targets.
class Pbxproj {
  Pbxproj(this.objects, this.project);

  final Map<String, Object> objects;
  final Map<String, Object> project;

  static Pbxproj read() {
    final root =
        parseOpenStepPlist(readIosText(iosPbxprojPath)) as Map<String, Object>;
    final objects = (root['objects']! as Map).cast<String, Object>();
    final project = (objects[root['rootObject']]! as Map)
        .cast<String, Object>();
    expect(project['isa'], 'PBXProject');
    return Pbxproj(objects, project);
  }

  Map<String, Object> object(Object id) =>
      (objects[id]! as Map).cast<String, Object>();

  /// The named native target, or null.
  Map<String, Object>? target(String name) {
    for (final id in (project['targets']! as List)) {
      final t = object(id);
      if (t['isa'] == 'PBXNativeTarget' && t['name'] == name) return t;
    }
    return null;
  }

  /// Build configuration name → build settings, for [owner]'s list.
  Map<String, Map<String, Object>> configs(Map<String, Object> owner) {
    final list = object(owner['buildConfigurationList']!);
    final out = <String, Map<String, Object>>{};
    for (final id in (list['buildConfigurations']! as List)) {
      final c = object(id);
      out[c['name']! as String] = (c['buildSettings']! as Map)
          .cast<String, Object>();
    }
    return out;
  }

  /// The value [setting] takes for [target] in configuration [config]: the
  /// target's own value, else the project-level one.
  Object? effective(Map<String, Object> target, String config, String setting) {
    final own = configs(target)[config];
    if (own != null && own.containsKey(setting)) return own[setting];
    return configs(project)[config]?[setting];
  }
}

// ---------------------------------------------------------------------------
// PNG.

/// One PNG file's chunk list and IHDR fields.
class PngInfo {
  PngInfo(
    this.width,
    this.height,
    this.bitDepth,
    this.colorType,
    this.interlace,
    this.chunks,
    this.idat,
  );

  final int width;
  final int height;
  final int bitDepth;

  /// IHDR colour type: 2 is RGB (no alpha), 6 is RGBA.
  final int colorType;
  final int interlace;

  /// Chunk types in file order.
  final List<String> chunks;
  final Uint8List idat;

  static PngInfo read(String path) {
    final f = File(path);
    expect(f.existsSync(), isTrue, reason: '$path exists under app/');
    final b = f.readAsBytesSync();
    const sig = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
    expect(b.length, greaterThan(33), reason: '$path is a PNG');
    expect(b.sublist(0, 8), sig, reason: '$path has the PNG signature');
    final view = ByteData.sublistView(b);
    final chunks = <String>[];
    final idat = BytesBuilder(copy: false);
    var off = 8;
    int? w, h, depth, type, interlace;
    while (off + 8 <= b.length) {
      final len = view.getUint32(off);
      final kind = ascii.decode(b.sublist(off + 4, off + 8));
      final data = b.sublist(off + 8, off + 8 + len);
      chunks.add(kind);
      if (kind == 'IHDR') {
        final d = ByteData.sublistView(data);
        w = d.getUint32(0);
        h = d.getUint32(4);
        depth = data[8];
        type = data[9];
        interlace = data[12];
      } else if (kind == 'IDAT') {
        idat.add(data);
      }
      off += 12 + len;
      if (kind == 'IEND') break;
    }
    expect(
      chunks.isNotEmpty ? chunks.first : null,
      'IHDR',
      reason: '$path starts with IHDR',
    );
    return PngInfo(w!, h!, depth!, type!, interlace!, chunks, idat.takeBytes());
  }

  /// The RGB bytes (3 per pixel, row-major) of an 8-bit, non-interlaced,
  /// colour type 2 image.
  Uint8List rgb() {
    expect(colorType, 2);
    expect(bitDepth, 8);
    expect(interlace, 0);
    final raw = Uint8List.fromList(zlib.decode(idat));
    const bpp = 3;
    final stride = width * bpp;
    final out = Uint8List(stride * height);
    for (var y = 0; y < height; y++) {
      final filter = raw[y * (stride + 1)];
      final src = y * (stride + 1) + 1;
      final row = y * stride;
      for (var x = 0; x < stride; x++) {
        final a = x >= bpp ? out[row + x - bpp] : 0;
        final up = y > 0 ? out[row - stride + x] : 0;
        final ul = (y > 0 && x >= bpp) ? out[row - stride + x - bpp] : 0;
        final v = raw[src + x];
        final int pred;
        switch (filter) {
          case 0:
            pred = 0;
          case 1:
            pred = a;
          case 2:
            pred = up;
          case 3:
            pred = (a + up) >> 1;
          case 4:
            final p = a + up - ul;
            final pa = (p - a).abs();
            final pb = (p - up).abs();
            final pc = (p - ul).abs();
            pred = (pa <= pb && pa <= pc) ? a : (pb <= pc ? up : ul);
          default:
            fail('unknown PNG filter $filter on row $y');
        }
        out[row + x] = (v + pred) & 0xFF;
      }
    }
    return out;
  }
}

// ---------------------------------------------------------------------------
// Tracked files.

/// The files git tracks under app/ios (paths relative to app/), with a
/// control that the listing works.
Future<List<String>> trackedIosFiles() async {
  final r = await Process.run('git', ['ls-files', '--', 'ios']);
  expect(r.exitCode, 0, reason: 'git ls-files: ${r.stderr}');
  return const LineSplitter()
      .convert(r.stdout as String)
      .where((l) => l.isNotEmpty)
      .toList();
}
