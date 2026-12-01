// WI #252 (A3, rulings D4, D5): the scanner is `mobile_scanner`, a direct
// dependency recorded in pubspec.lock, and the iOS lockfiles name no MLKit,
// Firebase or GoogleUtilities package (Apple Vision only). `app/ios` stays
// SwiftPM-only: no Podfile and no Podfile.lock appear. `flutter test` runs
// with `app/` as the working directory.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

final _packageResolved = p.join(
  'ios',
  'Runner.xcworkspace',
  'xcshareddata',
  'swiftpm',
  'Package.resolved',
);

/// The Google ML or Firebase names a lockfile must not hold (lower case).
const _forbidden = ['mlkit', 'firebase', 'googleutilities'];

/// The forbidden names [text] holds, case-insensitively.
List<String> _forbiddenIn(String text) {
  final lower = text.toLowerCase();
  return [
    for (final f in _forbidden)
      if (lower.contains(f)) f,
  ];
}

/// The dependency kind pubspec.lock records for [package], or null.
String? _lockKind(String lock, String package) => RegExp(
  '^  ${RegExp.escape(package)}:\n    dependency: "?([^"\n]+)"?',
  multiLine: true,
).firstMatch(lock)?.group(1);

void main() {
  test('the lockfile scan flags MLKit Firebase and GoogleUtilities names', () {
    expect(
      _forbiddenIn(
        '"identity" : "GoogleMLKit", "location" : "x/firebase-ios-sdk"',
      ),
      ['mlkit', 'firebase'],
    );
    expect(_forbiddenIn('"identity" : "GoogleUtilities"'), ['googleutilities']);
    expect(_forbiddenIn('"identity" : "sdwebimage"'), isEmpty);
  });

  test('mobile_scanner is a direct dependency and the iOS lockfiles name no MLKit Firebase or GoogleUtilities package', () {
    final lock = File('pubspec.lock').readAsStringSync();
    expect(_lockKind(lock, 'sqlite3'), 'direct main', reason: 'control');
    expect(_lockKind(lock, 'mobile_scanner'), 'direct main');

    final resolved = File(_packageResolved);
    expect(resolved.existsSync(), isTrue, reason: _packageResolved);
    final text = resolved.readAsStringSync();
    final pins = (jsonDecode(text) as Map<String, Object?>)['pins'];
    expect(pins, isA<List<Object?>>());
    expect(_forbiddenIn(text), isEmpty);
    for (final pin in pins! as List<Object?>) {
      final map = pin! as Map<String, Object?>;
      expect(_forbiddenIn('${map['identity']} ${map['location']}'), isEmpty);
    }

    expect(
      File(p.join('ios', 'Podfile')).existsSync(),
      isFalse,
      reason: 'app/ios stays SwiftPM only',
    );
    final podLock = File(p.join('ios', 'Podfile.lock'));
    if (podLock.existsSync()) {
      expect(_forbiddenIn(podLock.readAsStringSync()), isEmpty);
    }
  });
}
