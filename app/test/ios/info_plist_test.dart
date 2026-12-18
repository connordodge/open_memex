// WI #250 (Spec #248 Reqs 2, 12, 58, 59; rulings D3, D5, D6): the iOS
// Runner's Info.plist.
//
// The plist is parsed as a real XML property list (support/ios_files.dart),
// so a key in a comment or a string value never satisfies a pin, and a
// boolean must be <true/> or <false/>, not the string "NO".
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'support/ios_files.dart';

const _purposeStrings = <String, String>{
  'NSCameraUsageDescription':
      'Open Memex uses the camera to scan connect codes and to take photos '
      'for your notes.',
  'NSPhotoLibraryUsageDescription':
      'Open Memex adds the photos you choose to your notes.',
  // WI #377 (pack 377): the share sheet's Save Image on an exported map.
  'NSPhotoLibraryAddUsageDescription':
      'Open Memex saves the mind map images you export to your photos.',
  'NSLocalNetworkUsageDescription':
      'Open Memex connects to your vault server on your local network.',
  'NSAppleMusicUsageDescription': "Open Memex doesn't use your media library.",
  // #288: ITMS-90683. A bundled picker dependency references the location
  // API, so App Store Connect requires the key though the app never asks.
  'NSLocationWhenInUseUsageDescription':
      "Open Memex doesn't use your location.",
};

const _allOrientations = {
  'UIInterfaceOrientationPortrait',
  'UIInterfaceOrientationPortraitUpsideDown',
  'UIInterfaceOrientationLandscapeLeft',
  'UIInterfaceOrientationLandscapeRight',
};

/// Every text file under app/ios that git tracks or that sits in the source
/// tree (generated build output excluded), read as text; binary files are
/// skipped. Fails unless the scan read Info.plist and project.pbxproj.
Map<String, String> _iosTextFiles() {
  final dir = Directory('ios');
  expect(dir.existsSync(), isTrue, reason: 'app/ios exists');
  final out = <String, String>{};
  const skipped = ['/Pods/', '/.symlinks/', '/ephemeral/', '/build/'];
  for (final e in dir.listSync(recursive: true, followLinks: false)) {
    if (e is! File) continue;
    final path = e.path.replaceAll(r'\', '/');
    if (skipped.any(('$path/').contains)) continue;
    try {
      out[path] = e.readAsStringSync();
    } on FileSystemException {
      continue; // binary
    } on FormatException {
      continue; // binary
    }
  }
  expect(out.keys, contains(iosInfoPlistPath), reason: 'the scan read it');
  expect(out.keys, contains(iosPbxprojPath), reason: 'the scan read it');
  return out;
}

void main() {
  group('App Transport Security (AC2, D6)', () {
    test('NSAppTransportSecurity is exactly NSAllowsLocalNetworking true', () {
      final plist = readXmlPlist(iosInfoPlistPath);
      expect(plist['NSAppTransportSecurity'], {
        'NSAllowsLocalNetworking': true,
      });
    });

    test('no file under app/ios names NSAllowsArbitraryLoads or NSExceptionDomains', () {
      final hits = <String>[];
      _iosTextFiles().forEach((path, text) {
        for (final key in ['NSAllowsArbitraryLoads', 'NSExceptionDomains']) {
          if (text.contains(key)) hits.add('$path: $key');
        }
      });
      expect(hits, isEmpty);
    });
  });

  group('links (AC3, D3, Req 12)', () {
    test('FlutterDeepLinkingEnabled is the boolean false', () {
      final plist = readXmlPlist(iosInfoPlistPath);
      expect(plist.containsKey('FlutterDeepLinkingEnabled'), isTrue);
      expect(plist['FlutterDeepLinkingEnabled'], same(false));
    });

    test('CFBundleURLTypes holds one entry with the openmemex scheme only', () {
      final plist = readXmlPlist(iosInfoPlistPath);
      final types = plist['CFBundleURLTypes'];
      expect(types, isA<List<Object?>>());
      final list = types! as List<Object?>;
      expect(list, hasLength(1));
      final entry = list.single;
      expect(entry, isA<Map<String, Object?>>());
      expect((entry! as Map<String, Object?>)['CFBundleURLSchemes'], [
        'openmemex',
      ]);
    });
  });

  group('export compliance and purpose strings (AC4, D5, Req 59)', () {
    test('ITSAppUsesNonExemptEncryption is the boolean false', () {
      final plist = readXmlPlist(iosInfoPlistPath);
      expect(plist.containsKey('ITSAppUsesNonExemptEncryption'), isTrue);
      expect(plist['ITSAppUsesNonExemptEncryption'], same(false));
    });

    test('Info.plist holds exactly the six purpose strings, verbatim', () {
      final plist = readXmlPlist(iosInfoPlistPath);
      final usage = {
        for (final e in plist.entries)
          if (e.key.endsWith('UsageDescription')) e.key: e.value,
      };
      expect(usage, _purposeStrings);
    });

    // WI #377 (AC 19): iOS terminates an app that saves to Photos without
    // this key; the share sheet offers Save Image for an exported PNG.
    test('Info.plist has the photo library add purpose string', () {
      final plist = readXmlPlist(iosInfoPlistPath);
      final add = plist['NSPhotoLibraryAddUsageDescription'];
      expect(add, isA<String>());
      expect((add! as String).trim(), isNotEmpty);
    });
  });

  group('iPad multitasking (AC5, D5)', () {
    test('the iPad orientations list all four orientations', () {
      final plist = readXmlPlist(iosInfoPlistPath);
      final ipad = plist['UISupportedInterfaceOrientations~ipad'];
      expect(ipad, isA<List<Object?>>());
      expect((ipad! as List<Object?>).toSet(), _allOrientations);
      expect((ipad as List<Object?>).length, 4, reason: 'no duplicates');
    });

    test('UIRequiresFullScreen appears nowhere under app/ios', () {
      final plist = readXmlPlist(iosInfoPlistPath);
      expect(plist.containsKey('UIRequiresFullScreen'), isFalse);
      final hits = [
        for (final e in _iosTextFiles().entries)
          if (e.value.contains('UIRequiresFullScreen')) e.key,
      ];
      expect(hits, isEmpty, reason: 'nor as an INFOPLIST_KEY build setting');
    });
  });

  group('scene manifest (AC8, D3)', () {
    test('the window scene is created by the custom SceneDelegate', () {
      final plist = readXmlPlist(iosInfoPlistPath);
      final manifest = plist['UIApplicationSceneManifest'];
      expect(manifest, isA<Map<String, Object?>>());
      final m = manifest! as Map<String, Object?>;
      expect(m['UIApplicationSupportsMultipleScenes'], same(false));
      final configs = m['UISceneConfigurations'];
      expect(configs, isA<Map<String, Object?>>());
      final roles = configs! as Map<String, Object?>;
      final window = roles['UIWindowSceneSessionRoleApplication'];
      expect(window, isA<List<Object?>>());
      final list = window! as List<Object?>;
      expect(list, hasLength(1));
      final entry = list.single! as Map<String, Object?>;
      expect(
        entry['UISceneDelegateClassName'],
        r'$(PRODUCT_MODULE_NAME).SceneDelegate',
      );
      expect(entry['UISceneClassName'], 'UIWindowScene');
    });
  });

  group('version (AC6, Req 2)', () {
    test('the bundle version strings come from the pubspec version', () {
      final plist = readXmlPlist(iosInfoPlistPath);
      expect(plist['CFBundleShortVersionString'], r'$(FLUTTER_BUILD_NAME)');
      expect(plist['CFBundleVersion'], r'$(FLUTTER_BUILD_NUMBER)');
    });
  });
}
