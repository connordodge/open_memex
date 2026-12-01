// WI #250 (Spec #248 Req 12; ruling D3, Swift side): source contract for the
// native half of the in-repo `open_memex/links` channel, whose Dart side
// (#249, state/ios_links_channel.dart) is frozen as:
//   openUrl(String) -> bool, openSettings() -> bool,
//   takeInitialLink() -> String?, and native -> Dart link(String).
//
// XCTest is not gated and the gate cannot mutate Swift, so these tests read
// every Swift file under app/ios/Runner as text (comments removed) and pin
// the thin pass-through; the behaviour itself is the PR's `## Hand mutants`
// rows. Expected shape: one FlutterMethodChannel named "open_memex/links"
// whose handler switches on the method name with `case "<method>":` arms
// and a `default:` that answers FlutterMethodNotImplemented; the scene
// delegate buffers the cold-start link (connectionOptions.urlContexts) and
// later links (scene(_:openURLContexts:)) until takeInitialLink, then
// forwards with invokeMethod("link", ...).
//
// `flutter test` runs with `app/` as the working directory.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _runnerDir = 'ios/Runner';

/// Path → source of every Swift file under app/ios/Runner. Fails unless
/// AppDelegate.swift is among them (so an empty scan never passes).
Map<String, String> _swiftFiles() {
  final dir = Directory(_runnerDir);
  expect(dir.existsSync(), isTrue, reason: '$_runnerDir exists under app/');
  final out = <String, String>{};
  for (final e in dir.listSync(recursive: true, followLinks: false)) {
    if (e is File && e.path.endsWith('.swift')) {
      out[e.path] = e.readAsStringSync();
    }
  }
  expect(out.keys, contains('$_runnerDir/AppDelegate.swift'));
  return out;
}

/// [src] with every `//` and `/* */` comment removed (string literals are
/// kept), so a comment never satisfies (or trips) a pin.
String _stripComments(String src) {
  final out = StringBuffer();
  var inString = false;
  for (var i = 0; i < src.length; i++) {
    final c = src[i];
    if (inString) {
      out.write(c);
      if (c == r'\' && i + 1 < src.length) {
        out.write(src[++i]);
      } else if (c == '"') {
        inString = false;
      }
      continue;
    }
    if (src.startsWith('//', i)) {
      final nl = src.indexOf('\n', i);
      if (nl < 0) break;
      i = nl - 1;
      continue;
    }
    if (src.startsWith('/*', i)) {
      final end = src.indexOf('*/', i + 2);
      if (end < 0) break;
      i = end + 1;
      continue;
    }
    if (c == '"') inString = true;
    out.write(c);
  }
  return out.toString();
}

/// All Runner Swift sources, comments removed, joined.
String _swift() =>
    _swiftFiles().values.map(_stripComments).join('\n// ---- next file\n');

/// The body of `case "<method>":` up to the next `case`/`default:`.
String _case(String src, String method) {
  final start = src.indexOf('case "$method":');
  expect(start, isNonNegative, reason: 'a handler has case "$method":');
  final next = RegExp(r'\n\s*(?:case\s|default\s*:)')
      .allMatches(src)
      .map((m) => m.start)
      .where((i) => i > start)
      .toList();
  return src.substring(start, next.isEmpty ? src.length : next.first);
}

int _count(String src, Pattern p) => p.allMatches(src).length;

void main() {
  group('the open_memex/links channel (AC8, D3)', () {
    test('the Runner registers one method channel named open_memex/links', () {
      final src = _swift();
      expect(_count(src, '"open_memex/links"'), 1);
      expect(
        src,
        matches(
          RegExp(r'FlutterMethodChannel\s*\(\s*name:\s*"open_memex/links"'),
        ),
      );
      expect(src, contains('setMethodCallHandler'));
    });

    test('the channel answers openUrl, openSettings and takeInitialLink', () {
      final src = _swift();
      for (final m in ['openUrl', 'openSettings', 'takeInitialLink']) {
        expect(_count(src, 'case "$m":'), 1, reason: m);
      }
      expect(
        src,
        contains('FlutterMethodNotImplemented'),
        reason: 'an unknown method is not implemented',
      );
    });

    test('openUrl opens the URL and replies with the result', () {
      final body = _case(_swift(), 'openUrl');
      expect(
        body,
        matches(RegExp(r'\.open\s*\(')),
        reason: 'UIApplication open',
      );
      expect(body, contains('result('));
    });

    test('openSettings opens the app settings URL and replies', () {
      final body = _case(_swift(), 'openSettings');
      expect(body, contains('UIApplication.openSettingsURLString'));
      expect(body, matches(RegExp(r'\.open\s*\(')));
      expect(body, contains('result('));
    });

    test('takeInitialLink replies with the buffered link and then nil', () {
      final body = _case(_swift(), 'takeInitialLink');
      expect(body, contains('result('));
      expect(
        body,
        matches(RegExp(r'=\s*nil\b')),
        reason: 'the buffered link is cleared once it is taken',
      );
    });

    test(
      'cold-start and scene links are buffered and later ones sent as link',
      () {
        final src = _swift();
        expect(
          src,
          contains('.urlContexts'),
          reason: 'the cold-start link from connectionOptions.urlContexts',
        );
        expect(
          src,
          contains('openURLContexts'),
          reason: 'scene(_:openURLContexts:) receives later links',
        );
        expect(src, matches(RegExp(r'invokeMethod\s*\(\s*"link"\s*,')));
      },
    );
  });

  group('no logging (AC9, D3)', () {
    test('no Swift file under app/ios/Runner logs', () {
      final hits = <String>[];
      final banned = {
        'print(': RegExp(r'(?<![A-Za-z0-9_.])print\s*\('),
        'debugPrint(': RegExp(r'\bdebugPrint\s*\('),
        'dump(': RegExp(r'(?<![A-Za-z0-9_.])dump\s*\('),
        'NSLog': RegExp(r'\bNSLog\b'),
        'os_log': RegExp(r'\bos_log\b'),
        'Logger(': RegExp(r'\bLogger\s*\('),
        'OSLog': RegExp(r'\bOSLog\b'),
      };
      _swiftFiles().forEach((path, raw) {
        final src = _stripComments(raw);
        banned.forEach((name, re) {
          if (re.hasMatch(src)) hits.add('$path: $name');
        });
      });
      expect(hits, isEmpty);
    });
  });
}
