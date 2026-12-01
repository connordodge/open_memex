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

/// The brace-balanced body of the first declaration whose text starts with
/// [header] (for example `func receive`), without the outer braces.
String _body(String src, String header) {
  final start = src.indexOf(header);
  expect(start, isNonNegative, reason: 'a declaration starts with $header');
  final open = src.indexOf('{', start);
  expect(open, isNonNegative, reason: '$header has a body');
  var depth = 0;
  for (var i = open; i < src.length; i++) {
    if (src[i] == '{') depth++;
    if (src[i] == '}') {
      depth--;
      if (depth == 0) return src.substring(open + 1, i);
    }
  }
  fail('$header has an unbalanced body');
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
        matches(
          RegExp(r'default\s*:\s*result\(\s*FlutterMethodNotImplemented\s*\)'),
        ),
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
      // The reply is the value read from the buffer before the clear.
      final read = RegExp(r'(?:let|var)\s+(\w+)\s*=\s*pendingLink\b')
          .firstMatch(body);
      expect(read, isNotNull, reason: 'the buffer is read into a local');
      final local = read!.group(1)!;
      final clear = RegExp(r'pendingLink\s*=\s*nil\b').firstMatch(body)!;
      final reply = RegExp('result\\(\\s*$local\\s*\\)').firstMatch(body);
      expect(reply, isNotNull, reason: 'it replies with the value it read');
      expect(read.start, lessThan(clear.start));
      expect(clear.start, lessThan(reply!.start));
      expect(
        body,
        isNot(matches(RegExp(r'result\s*\(\s*(?:nil|pendingLink)\s*\)'))),
        reason: 'never replies nil or the already cleared buffer',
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

  group('the buffer and the forwarding (AC8, D3)', () {
    test('takeInitialLink tells the channel that Dart now listens', () {
      final body = _case(_swift(), 'takeInitialLink');
      expect(body, matches(RegExp(r'dartListens\s*=\s*true\b')));
    });

    test('takeInitialLink clears the buffer before it replies', () {
      final body = _case(_swift(), 'takeInitialLink');
      final clear = RegExp(r'pendingLink\s*=\s*nil\b').firstMatch(body);
      expect(clear, isNotNull);
      expect(
        clear!.start,
        lessThan(body.indexOf('result(')),
        reason: 'the link is taken before the reply is sent',
      );
    });

    test('a new engine starts with Dart not listening', () {
      final body = _body(_swift(), 'func attach');
      expect(body, matches(RegExp(r'dartListens\s*=\s*false\b')));
    });

    test('a link goes to Dart once it listens and is buffered before', () {
      final body = _body(_swift(), 'func receive');
      expect(body, matches(RegExp(r'if\s+dartListens\b')));
      final send = RegExp(r'invokeMethod\s*\(\s*"link"\s*,\s*arguments:\s*link')
          .firstMatch(body);
      expect(send, isNotNull, reason: 'the listening branch sends the link');
      final buffer = RegExp(r'pendingLink\s*=\s*link\b').firstMatch(body);
      expect(buffer, isNotNull, reason: 'the other branch buffers the link');
      expect(send!.start, lessThan(buffer!.start));
      expect(body, matches(RegExp(r'\}\s*else\s*\{')));
    });

    test('a link Dart did not take goes back into the buffer', () {
      final receive = _body(_swift(), 'func receive');
      expect(
        receive,
        matches(
          RegExp(
            r'invokeMethod\s*\(\s*"link"\s*,\s*arguments:\s*link\s*\)\s*\{'
            r'[^}]*linkSent\s*\(\s*link\s*,\s*reply:\s*reply\s*\)',
          ),
        ),
        reason: 'the reply to the link call is checked',
      );
      final body = _body(_swift(), 'func linkSent');
      expect(
        body,
        matches(RegExp(r'===\s*FlutterMethodNotImplemented')),
        reason: 'a not-implemented reply means Dart had no handler',
      );
      expect(body, matches(RegExp(r'reply\s+is\s+FlutterError')));
      expect(body, matches(RegExp(r'\|\|')), reason: 'either miss re-buffers');
      expect(body, matches(RegExp(r'if\s+missed\b')));
      expect(body, matches(RegExp(r'pendingLink\s*=\s*link\b')));
      expect(body, matches(RegExp(r'dartListens\s*=\s*false\b')));
      expect(
        body,
        isNot(matches(RegExp(r'dartListens\s*=\s*true\b'))),
        reason: 'a missed link never marks Dart as listening',
      );
    });

    test('a link is sent as its absolute string', () {
      final body = _body(_swift(), 'func receive');
      expect(body, contains('url.absoluteString'));
    });

    test('openUrl and openSettings reply with whether the URL opened', () {
      for (final m in ['openUrl', 'openSettings']) {
        final body = _case(_swift(), m);
        expect(
          body,
          matches(RegExp(r'\{\s*opened\s+in\s+result\s*\(\s*opened\s*\)')),
          reason: '$m replies with the open result',
        );
        expect(
          body,
          matches(RegExp(r'result\s*\(\s*false\s*\)')),
          reason: '$m replies false when there is no URL to open',
        );
      }
    });

    test('openUrl replies false for an argument that is not a URL string', () {
      final body = _case(_swift(), 'openUrl');
      expect(body, contains('call.arguments as? String'));
      expect(body, matches(RegExp(r'URL\s*\(\s*string:\s*text\s*\)')));
    });

    test('the scene delegate forwards the cold-start and later links', () {
      final scene = _stripComments(
        _swiftFiles()['$_runnerDir/SceneDelegate.swift']!,
      );
      final forward = RegExp(
        r'LinksChannel\.shared\.receive\s*\(\s*context\.url\s*\)',
      );
      final connect = _body(scene, 'willConnectTo session');
      final reopen = _body(scene, 'openURLContexts URLContexts');
      expect(connect, matches(forward));
      expect(connect, contains('for context in connectionOptions.urlContexts'));
      expect(reopen, matches(forward));
      expect(reopen, contains('for context in URLContexts'));
      expect(connect, contains('super.scene('));
      expect(reopen, contains('super.scene('));
    });

    test('the app delegate attaches the channel to the implicit engine', () {
      final app = _stripComments(
        _swiftFiles()['$_runnerDir/AppDelegate.swift']!,
      );
      final body = _body(app, 'func didInitializeImplicitFlutterEngine');
      expect(body, contains('LinksChannel.shared.attach('));
      expect(body, contains('applicationRegistrar.messenger()'));
      expect(body, contains('GeneratedPluginRegistrant.register('));
    });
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
