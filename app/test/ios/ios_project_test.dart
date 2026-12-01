// WI #250 (Spec #248 Req 1; ruling D5): the iOS Runner target, the files
// committed in their after-build state, and the app icon set.
//
// project.pbxproj is parsed (support/ios_files.dart), and each setting is
// read the way Xcode resolves it: the Runner target's own value, else the
// project-level value of the same configuration. The icon PNGs are read
// byte by byte (IHDR, chunk list, pixels), never through an image library
// that might add or drop an alpha channel.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'support/ios_files.dart';

const _bundleId = 'dev.openmemex.openMemexApp';
const _configs = ['Debug', 'Release', 'Profile'];

/// Built at run time so this file never names the setting it forbids.
final _teamSetting = ['DEVELOPMENT', 'TEAM'].join('_');
final _teamAttribute = ['Development', 'Team'].join();

/// Home-directory prefixes, built at run time (the gate's LEAK step scans
/// test files too).
final _homePrefixes = [
  ['', 'Users', ''].join('/'),
  ['', 'home', ''].join('/'),
];

Map<String, Object?> _appIconContents() {
  final raw = readIosText('$iosAppIconSetPath/Contents.json');
  return (jsonDecode(raw) as Map).cast<String, Object?>();
}

/// `"20x20"` and `"2x"` → 40; a missing scale is 1x.
int _pixels(Map<String, Object?> image) {
  final size = image['size']! as String;
  final points = double.parse(size.split('x').first);
  final scaleText = (image['scale'] as String?) ?? '1x';
  final scale = int.parse(scaleText.replaceAll('x', ''));
  return (points * scale).round();
}

void main() {
  group('Runner target (AC1, D5, Req 1)', () {
    test('the Runner target uses the bundle id dev.openmemex.openMemexApp', () {
      final pbx = Pbxproj.read();
      final runner = pbx.target('Runner');
      expect(runner, isNotNull, reason: 'a native target named Runner');
      expect(pbx.configs(runner!).keys.toSet(), containsAll(_configs));
      for (final c in _configs) {
        expect(
          pbx.effective(runner, c, 'PRODUCT_BUNDLE_IDENTIFIER'),
          _bundleId,
          reason: c,
        );
        expect(
          pbx.effective(runner, c, 'INFOPLIST_FILE'),
          'Runner/Info.plist',
          reason: c,
        );
      }
      final plist = readXmlPlist(iosInfoPlistPath);
      expect(plist['CFBundleIdentifier'], r'$(PRODUCT_BUNDLE_IDENTIFIER)');
    });

    test('the Runner target deploys to iOS 17.0 in every configuration', () {
      final pbx = Pbxproj.read();
      final runner = pbx.target('Runner');
      expect(runner, isNotNull);
      for (final c in _configs) {
        expect(
          pbx.effective(runner!, c, 'IPHONEOS_DEPLOYMENT_TARGET'),
          '17.0',
          reason: c,
        );
      }
    });

    test('the Runner target builds for iPhone and iPad', () {
      final pbx = Pbxproj.read();
      final runner = pbx.target('Runner');
      expect(runner, isNotNull);
      for (final c in _configs) {
        expect(
          pbx.effective(runner!, c, 'TARGETED_DEVICE_FAMILY'),
          '1,2',
          reason: c,
        );
      }
    });

    test(
      'no tracked file under app/ios names a development team or a home path',
      () async {
        final files = await trackedIosFiles();
        expect(
          files,
          contains(iosPbxprojPath),
          reason: 'the project is tracked',
        );
        expect(
          files,
          contains(iosInfoPlistPath),
          reason: 'Info.plist is tracked',
        );
        final hits = <String>[];
        for (final path in files) {
          final String text;
          try {
            text = File(path).readAsStringSync();
          } on FileSystemException {
            continue; // binary
          } on FormatException {
            continue; // binary
          }
          for (final needle in [
            _teamSetting,
            _teamAttribute,
            ..._homePrefixes,
          ]) {
            if (text.contains(needle)) hits.add('$path: $needle');
          }
        }
        expect(hits, isEmpty);
      },
    );
  });

  group('after-build state (AC1, D5, D16)', () {
    test('the project integrates the Flutter Swift package', () {
      final pbx = readIosText(iosPbxprojPath);
      expect(pbx, contains('FlutterGeneratedPluginSwiftPackage'));
      expect(pbx, contains('XCLocalSwiftPackageReference'));
    });

    test(
      'Package.resolved is tracked and pins every package it lists',
      () async {
        final files = await trackedIosFiles();
        expect(files, contains(iosPackageResolvedPath));
        final json = (jsonDecode(readIosText(iosPackageResolvedPath)) as Map)
            .cast<String, Object?>();
        final pins = json['pins'];
        expect(pins, isA<List<Object?>>());
        expect(pins! as List<Object?>, isNotEmpty);
        for (final pin in pins as List<Object?>) {
          final p = (pin! as Map).cast<String, Object?>();
          final state = (p['state']! as Map).cast<String, Object?>();
          expect(state['revision'], isA<String>(), reason: '${p['identity']}');
          expect(
            (state['revision']! as String).length,
            40,
            reason: '${p['identity']} pins a commit',
          );
        }
      },
    );

    test('Podfile.lock is tracked exactly when a Podfile is', () async {
      final files = await trackedIosFiles();
      expect(files, contains(iosPbxprojPath), reason: 'control');
      expect(files.contains('ios/Podfile.lock'), files.contains('ios/Podfile'));
    });
  });

  group('app icon (AC7, D5)', () {
    test('the AppIcon set has a 1024 PNG with no alpha channel', () {
      final images = (_appIconContents()['images']! as List)
          .cast<Map<String, Object?>>();
      final big = images.where((i) => _pixels(i) == 1024).toList();
      expect(big, isNotEmpty, reason: 'Contents.json names a 1024 icon');
      for (final image in big) {
        final name = image['filename'];
        expect(name, isA<String>(), reason: 'the 1024 slot names a file');
        final png = PngInfo.read('$iosAppIconSetPath/$name');
        expect([png.width, png.height], [1024, 1024], reason: '$name');
        expect(png.colorType, 2, reason: '$name is RGB, IHDR colour type 2');
        expect(png.bitDepth, 8, reason: '$name');
        expect(
          png.chunks,
          isNot(contains('tRNS')),
          reason: '$name has no transparency chunk',
        );
      }
    });

    test('every size the AppIcon Contents.json names is an opaque PNG of that size', () {
      final images = (_appIconContents()['images']! as List)
          .cast<Map<String, Object?>>();
      expect(images, isNotEmpty);
      for (final image in images) {
        final name = image['filename'];
        expect(name, isA<String>(), reason: 'slot $image names a file');
        final px = _pixels(image);
        final png = PngInfo.read('$iosAppIconSetPath/$name');
        expect([png.width, png.height], [px, px], reason: '$name');
        expect(png.colorType, 2, reason: '$name is RGB with no alpha');
        expect(png.chunks, isNot(contains('tRNS')), reason: '$name');
      }
    });

    test(
      'the 1024 icon is the design pack art: full bleed, brackets and dot',
      () {
        final images = (_appIconContents()['images']! as List)
            .cast<Map<String, Object?>>();
        final big = images.firstWhere((i) => _pixels(i) == 1024);
        final png = PngInfo.read('$iosAppIconSetPath/${big['filename']}');
        final rgb = png.rgb();
        List<int> at(int x, int y) {
          final o = (y * png.width + x) * 3;
          return rgb.sublist(o, o + 3);
        }

        void near(List<int> got, List<int> want, String where) {
          for (var k = 0; k < 3; k++) {
            expect(
              (got[k] - want[k]).abs(),
              lessThanOrEqualTo(3),
              reason: '$where: got $got, want $want',
            );
          }
        }

        // Design pack 250: surface2 #11151A full bleed (no rounded tile, no
        // transparent margin), fg0 #F4F1EA bracket stroke at x = 249 (300
        // scaled 1.24x about 512), accent #7CFFB2 dot at the centre.
        const surface2 = [0x11, 0x15, 0x1A];
        near(at(0, 0), surface2, 'top-left corner');
        near(at(1023, 1023), surface2, 'bottom-right corner');
        near(at(60, 512), surface2, 'left margin');
        near(at(249, 512), const [0xF4, 0xF1, 0xEA], 'left bracket stroke');
        near(at(1023 - 249, 512), const [0xF4, 0xF1, 0xEA], 'right bracket');
        near(at(512, 512), const [0x7C, 0xFF, 0xB2], 'centre dot');
      },
    );
  });
}
