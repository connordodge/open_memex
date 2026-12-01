// WI #251 (A2; COORDINATION "Released-client compatibility"): the released
// desktop never handles the `openmemex://connect` link. The macOS app
// declares no URL types, so a connect code opened on a Mac opens nothing
// (the iPad app's scheme is turned off for Macs by "Mac availability off").
//
// `flutter test` runs with `app/` as the working directory.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _plistPath = 'macos/Runner/Info.plist';

void main() {
  test('the macOS Info.plist declares no CFBundleURLTypes', () {
    final plist = File(_plistPath);
    expect(plist.existsSync(), isTrue, reason: '$_plistPath exists');
    final text = plist.readAsStringSync();
    expect(text, contains('<key>CFBundleIdentifier</key>'), reason: 'read');
    expect(text, isNot(contains('CFBundleURLTypes')));
    expect(text, isNot(contains('CFBundleURLSchemes')));
    expect(text, isNot(contains('openmemex')));
  });
}
