// WI #265 (B8) AC11 (rulings D4, D5): the picker is `image_picker_ios` plus
// `image_picker_platform_interface` as direct dependencies (registering on
// iOS only), never the app-facing federated `image_picker`; the image codec
// is `image` 4.x. The macOS build gains no picker plugin, and no tracked
// app/ios file names the picker outside the regenerated Package.resolved.
//
// File scans only; `flutter test` runs with `app/` as the working directory
// (after `flutter pub get`, which writes `.flutter-plugins-dependencies` and
// the gitignored macOS GeneratedPluginRegistrant.swift).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

import '../../ios/support/ios_files.dart' show trackedIosFiles;

Map<String, Object?> _yaml(String path) {
  final f = File(path);
  expect(f.existsSync(), isTrue, reason: '$path exists under app/');
  return (loadYaml(f.readAsStringSync()) as YamlMap).cast<String, Object?>();
}

void main() {
  group('AC11 picker dependencies', () {
    test('image_picker_ios and image_picker_platform_interface are direct dependencies and image_picker is not', () {
      final pubspec = _yaml('pubspec.yaml');
      final deps = (pubspec['dependencies']! as YamlMap).keys.toSet();
      final dev = (pubspec['dev_dependencies']! as YamlMap).keys.toSet();
      expect(deps, contains('image_picker_ios'));
      expect(deps, contains('image_picker_platform_interface'));
      expect(deps, contains('image'));
      expect(deps, isNot(contains('image_picker')));
      expect(dev, isNot(contains('image_picker')));

      final lock = _yaml('pubspec.lock');
      final packages = (lock['packages']! as YamlMap).cast<String, YamlMap>();
      for (final name in [
        'image_picker_ios',
        'image_picker_platform_interface',
        'image',
      ]) {
        expect(packages[name]?['dependency'], 'direct main', reason: name);
      }
      expect(
        packages.keys,
        isNot(contains('image_picker')),
        reason: 'not even transitively',
      );
      final image = packages['image']!['version'] as String;
      expect(image, startsWith('4.'), reason: 'image 4.x');
    });

    test('no app code imports the app facing image_picker package', () {
      for (final f in Directory('lib').listSync(recursive: true)) {
        if (f is! File || !f.path.endsWith('.dart')) continue;
        expect(
          f.readAsStringSync(),
          isNot(contains('package:image_picker/')),
          reason: f.path,
        );
      }
    });

    test('the macOS build gains no picker plugin', () {
      final deps = File('.flutter-plugins-dependencies');
      expect(deps.existsSync(), isTrue, reason: 'flutter pub get ran');
      final json = jsonDecode(deps.readAsStringSync()) as Map<String, Object?>;
      final plugins = (json['plugins']! as Map).cast<String, Object?>();
      String names(String platform) => [
        for (final p in (plugins[platform] as List? ?? const []))
          (p as Map)['name'],
      ].join(' ');
      expect(names('ios'), contains('image_picker_ios'));
      expect(names('macos'), isNot(contains('image_picker')));

      final registrant = File('macos/Flutter/GeneratedPluginRegistrant.swift');
      if (registrant.existsSync()) {
        final body = registrant.readAsStringSync().toLowerCase();
        expect(body, isNot(contains('image_picker')));
        expect(body, isNot(contains('imagepicker')));
      }
    });

    test(
      'no tracked app/ios file names the picker outside Package.resolved',
      () async {
        for (final path in await trackedIosFiles()) {
          if (path.endsWith('Package.resolved')) continue;
          final f = File(path);
          if (!f.existsSync()) continue;
          final String text;
          try {
            text = f.readAsStringSync();
          } on FileSystemException {
            continue; // A binary file (an icon).
          }
          expect(
            text.toLowerCase(),
            isNot(contains('image_picker')),
            reason: path,
          );
        }
      },
    );
  });
}
