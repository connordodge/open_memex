// WI #251 (A2; Spec #248 Req 12; rulings D7 (1)-(2)): the connect code
// module. `openmemex://connect?server=<url-encoded>&name=<url-encoded>&token=`
// round trips through encode and parse; the parser rejects each bad input
// with its own ConnectCodeError and never throws; unknown params are
// ignored; the name falls back to the server host, loses control and bidi
// characters and is capped at 64; no toString, error or thrown message
// carries the token. Invented values only.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/connect_code.dart';

const _server = 'http://100.101.102.103:7878';
const _encodedServer = 'http%3A%2F%2F100.101.102.103%3A7878';

/// A distinctive token the leak scans grep for.
const _planted = 'tok-QZX7-251-planted-9f3c';

/// The parse of [input], which must be a code.
ConnectCode _code(String input) {
  final r = ConnectCode.parse(input);
  expect(r, isA<ConnectCode>(), reason: 'parses: $input');
  return r as ConnectCode;
}

/// A valid link for [server] with [token] and the extra [query] appended.
String _link({
  String server = _encodedServer,
  String token = 'tok-1',
  String query = '',
}) => 'openmemex://connect?server=$server&name=nas&token=$token$query';

void main() {
  group('encode and parse (AC1)', () {
    test('encode gives the exact openmemex connect link and parse gives back an equal code', () {
      const code = ConnectCode(server: _server, name: 'nas', token: 'tok-1');
      final link = code.encode();
      expect(
        link,
        'openmemex://connect?server=http%3A%2F%2F100.101.102.103%3A7878'
        '&name=nas&token=tok-1',
      );
      final back = _code(link);
      expect(back, code);
      expect(back.server, _server);
      expect(back.name, 'nas');
      expect(back.token, 'tok-1');
      expect(back.hashCode, code.hashCode);
    });

    for (final (label, name) in [
      ('spaces', 'my home nas'),
      ('non-ASCII letters', 'Zoë Synology ナス'),
      ('query characters', 'café & bar=1+2?#'),
    ]) {
      test('a name with $label round trips through encode and parse', () {
        final code = ConnectCode(
          server: 'https://nas.tail1234.ts.net',
          name: name,
          token: '9f3c' * 16,
        );
        final link = code.encode();
        expect(link, startsWith('openmemex://connect?'));
        expect(link, isNot(contains(' ')), reason: 'the name is url-encoded');
        expect(_code(link), code);
      });
    }

    test('codes built at run time compare by server, name and token', () {
      final parts = ['http://', '100.101.102.103', ':7878'];
      final a = ConnectCode(server: parts.join(), name: 'nas', token: 'a');
      final b = ConnectCode(server: parts.join(), name: 'nas', token: 'a');
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(
        a,
        isNot(ConnectCode(server: parts.join(), name: 'nas', token: 'b')),
      );
      expect(
        a,
        isNot(ConnectCode(server: parts.join(), name: 'mini', token: 'a')),
      );
      expect(
        a,
        isNot(
          ConnectCode(server: 'http://nas.local:7878', name: 'nas', token: 'a'),
        ),
      );
    });
  });

  group('rejects (AC2)', () {
    // One case per rule; each input breaks exactly one rule.
    final cases = <(String, String, ConnectCodeError)>[
      (
        'a wrong scheme',
        'https://connect?server=$_encodedServer&token=tok-1',
        ConnectCodeError.wrongScheme,
      ),
      (
        'another app scheme',
        'memex://connect?server=$_encodedServer&token=tok-1',
        ConnectCodeError.wrongScheme,
      ),
      (
        'a host other than connect',
        'openmemex://open?server=$_encodedServer&token=tok-1',
        ConnectCodeError.wrongTarget,
      ),
      (
        'a path after connect',
        'openmemex://connect/extra?server=$_encodedServer&token=tok-1',
        ConnectCodeError.wrongTarget,
      ),
      (
        'a missing token',
        'openmemex://connect?server=$_encodedServer&name=nas',
        ConnectCodeError.missingToken,
      ),
      (
        'an empty token',
        'openmemex://connect?server=$_encodedServer&name=nas&token=',
        ConnectCodeError.missingToken,
      ),
      (
        'an ftp server',
        _link(server: Uri.encodeQueryComponent('ftp://nas.local')),
        ConnectCodeError.serverNotHttp,
      ),
      (
        'a javascript server',
        _link(server: Uri.encodeQueryComponent('javascript:alert(1)')),
        ConnectCodeError.serverNotHttp,
      ),
      (
        'a server with no scheme',
        _link(server: Uri.encodeQueryComponent('nas.local:7878')),
        ConnectCodeError.serverNotHttp,
      ),
      (
        'a server with an empty host',
        _link(server: Uri.encodeQueryComponent('http://')),
        ConnectCodeError.emptyHost,
      ),
      (
        'a server with only a port',
        _link(server: Uri.encodeQueryComponent('http://:7878')),
        ConnectCodeError.emptyHost,
      ),
      (
        'a server with userinfo',
        _link(server: Uri.encodeQueryComponent('http://nas@evil')),
        ConnectCodeError.userinfo,
      ),
      (
        'a server with a user and password',
        _link(
          server: Uri.encodeQueryComponent('http://u:p@100.101.102.103:7878'),
        ),
        ConnectCodeError.userinfo,
      ),
      (
        'input over 1 KB',
        _link(query: '&pad=${'x' * 1100}'),
        ConnectCodeError.tooLong,
      ),
    ];

    for (final (label, input, error) in cases) {
      test('the parser rejects $label with its own error', () {
        late final ConnectCodeParseResult r;
        expect(() => r = ConnectCode.parse(input), returnsNormally);
        expect(r, error, reason: input);
      });
    }

    test('each reject rule has its own error value and none throws', () {
      final seen = <ConnectCodeError>{};
      for (final (_, input, _) in cases) {
        final r = ConnectCode.parse(input);
        expect(r, isA<ConnectCodeError>(), reason: input);
        seen.add(r as ConnectCodeError);
      }
      expect(seen, {
        ConnectCodeError.wrongScheme,
        ConnectCodeError.wrongTarget,
        ConnectCodeError.missingToken,
        ConnectCodeError.serverNotHttp,
        ConnectCodeError.emptyHost,
        ConnectCodeError.userinfo,
        ConnectCodeError.tooLong,
      });
    });

    test('input of exactly 1 KB parses and one more character is too long', () {
      final base = _link();
      final at = '$base&pad=${'x' * (1024 - base.length - 5)}';
      expect(at.length, 1024);
      expect(
        _code(at),
        const ConnectCode(server: _server, name: 'nas', token: 'tok-1'),
      );
      expect(ConnectCode.parse('${at}x'), ConnectCodeError.tooLong);
    });

    test('a missing server is rejected without throwing', () {
      final r = ConnectCode.parse('openmemex://connect?name=nas&token=tok-1');
      expect(r, ConnectCodeError.missingServer);
    });

    test('an https server parses', () {
      final link =
          'openmemex://connect?server='
          '${Uri.encodeQueryComponent('https://nas.tail1234.ts.net')}'
          '&name=nas&token=tok-1';
      expect(_code(link).server, 'https://nas.tail1234.ts.net');
    });
  });

  group('params and name (AC3)', () {
    test('unknown params are ignored wherever they appear', () {
      const want = ConnectCode(server: _server, name: 'nas', token: 'tok-1');
      expect(_code(_link(query: '&v=2&future=yes')), want);
      expect(
        _code(
          'openmemex://connect?v=2&token=tok-1&x=&name=nas'
          '&server=$_encodedServer&y=%E2%9C%93',
        ),
        want,
      );
    });

    test('a missing or empty name falls back to the server host', () {
      expect(
        _code('openmemex://connect?server=$_encodedServer&token=tok-1').name,
        '100.101.102.103',
      );
      expect(
        _code('openmemex://connect?server=$_encodedServer&name=&token=tok-1')
            .name,
        '100.101.102.103',
      );
      final ts = Uri.encodeQueryComponent('https://nas.tail1234.ts.net:8443');
      expect(
        _code('openmemex://connect?server=$ts&token=tok-1').name,
        'nas.tail1234.ts.net',
      );
    });

    test('control and bidi characters are stripped from the name', () {
      for (final (raw, want) in [
        ('na\u202Es', 'nas'),
        ('\u2066nas\u2069', 'nas'),
        ('n\u200Fa\u200Es\u061C', 'nas'),
        ('\u202A\u202B\u202C\u202Dnas\u2067\u2068', 'nas'),
        ('nas\u0000\u0007\u001B\u007F\u0085\u009F', 'nas'),
        ('my\nhome\tnas\r', 'myhomenas'),
        ('Zoë ナス', 'Zoë ナス'),
      ]) {
        final link =
            'openmemex://connect?server=$_encodedServer'
            '&name=${Uri.encodeQueryComponent(raw)}&token=tok-1';
        expect(_code(link).name, want, reason: raw.runes.toList().toString());
      }
    });

    test(
      'a name of only stripped characters falls back to the server host',
      () {
        final link =
            'openmemex://connect?server=$_encodedServer'
            '&name=${Uri.encodeQueryComponent('\u202E\u0007\n')}&token=tok-1';
        expect(_code(link).name, '100.101.102.103');
      },
    );

    test(
      'the stripped ranges end exactly where the control and bidi blocks do',
      () {
        String nameOf(String raw) => _code(
          'openmemex://connect?server=$_encodedServer'
          '&name=${Uri.encodeQueryComponent(raw)}&token=tok-1',
        ).name;
        // Stripped: the first and last of each range.
        for (final cp in [
          0x00, 0x1F, 0x7F, 0x80, 0x9F, 0x061C, 0x200E, 0x200F, 0x202A, 0x202E,
          0x2066, 0x2069, //
        ]) {
          final c = String.fromCharCode(cp);
          expect(nameOf('a${c}b'), 'ab', reason: 'U+${cp.toRadixString(16)}');
        }
        // Kept: the neighbours just outside each range.
        for (final cp in [
          0x20, 0x7E, 0xA0, 0x061B, 0x061D, 0x200D, 0x2010, 0x2029, 0x202F,
          0x2065, 0x206A, //
        ]) {
          final c = String.fromCharCode(cp);
          expect(
            nameOf('a${c}b'),
            'a${c}b',
            reason: 'U+${cp.toRadixString(16)}',
          );
        }
        // A name of only spaces is no name.
        expect(nameOf('   '), '100.101.102.103');
      },
    );

    test('the name is capped at 64 characters after stripping', () {
      String nameOf(String raw) => _code(
        'openmemex://connect?server=$_encodedServer'
        '&name=${Uri.encodeQueryComponent(raw)}&token=tok-1',
      ).name;
      expect(nameOf('n' * 80), 'n' * 64);
      expect(nameOf('n' * 64), 'n' * 64);
      expect(nameOf('n' * 63), 'n' * 63);
      expect(nameOf('\u202E${'a' * 64}\u0007'), 'a' * 64);
    });
  });

  group('no token text (AC4)', () {
    test('toString of a code and of every error and any thrown message carry no token text', () {
      const code = ConnectCode(server: _server, name: 'nas', token: _planted);
      final text = code.toString();
      expect(text, isNot(contains(_planted)));
      expect(text, contains('nas'), reason: 'names the server');
      expect(text, contains('100.101.102.103'), reason: 'names the URL');

      for (final e in ConnectCodeError.values) {
        expect(e.toString(), isNot(contains(_planted)));
      }

      // Every reject and a few malformed inputs, each carrying the token:
      // parse returns, its result names no token, and nothing is printed.
      final inputs = [
        'https://connect?server=$_encodedServer&token=$_planted',
        'openmemex://open?server=$_encodedServer&token=$_planted',
        _link(server: 'ftp%3A%2F%2Fnas', token: _planted),
        _link(server: 'http%3A%2F%2F', token: _planted),
        _link(server: 'http%3A%2F%2Fnas%40evil', token: _planted),
        _link(token: _planted, query: '&pad=${'x' * 1100}'),
        'openmemex://connect?server=%ZZ&token=$_planted',
        'openmemex://connect?server=$_encodedServer&token=$_planted%',
        'openmemex://connect?server=$_encodedServer&name=%E2%28&token=$_planted',
        '::$_planted::',
        'openmemex://[::1$_planted?token=$_planted',
        '',
      ];
      final printed = <String>[];
      for (final input in inputs) {
        runZoned(
          () {
            Object? result;
            try {
              result = ConnectCode.parse(input);
            } catch (e, st) {
              fail(
                'parse threw for input #${inputs.indexOf(input)}: '
                '${e.runtimeType}; message has token: '
                '${'$e$st'.contains(_planted)}',
              );
            }
            expect(result.toString(), isNot(contains(_planted)));
          },
          zoneSpecification: ZoneSpecification(
            print: (_, _, _, line) => printed.add(line),
          ),
        );
      }
      expect(
        printed.where((l) => l.contains(_planted)),
        isEmpty,
        reason: 'nothing printed carries the token',
      );
      // A parsed code's toString also redacts.
      final parsed = ConnectCode.parse(_link(token: _planted));
      expect(parsed, isA<ConnectCode>());
      expect(parsed.toString(), isNot(contains(_planted)));
    });
  });

  group('tokens with reserved characters and the public server check', () {
    test('a token with reserved characters survives encode and parse', () {
      const exact = ConnectCode(server: _server, name: 'nas', token: 'a+b&c');
      expect(
        exact.encode(),
        'openmemex://connect?server=$_encodedServer&name=nas&token=a%2Bb%26c',
      );

      for (final token in [
        'a+b&c',
        '100%',
        'a=b#c?d',
        'two words',
        'ünï-ナス',
        'a%2Fb',
        'x/y;z',
      ]) {
        final code = ConnectCode(server: _server, name: 'nas', token: token);
        final link = code.encode();
        expect(
          link.split('&'),
          hasLength(3),
          reason: 'only the two separators are raw & for "$token"',
        );
        expect(link, isNot(contains('#')), reason: 'no raw # for "$token"');
        expect(_code(link), code, reason: 'round trip of "$token"');
        expect(_code(link).token, token);
      }
    });

    test('serverError accepts an http or https url with a host', () {
      for (final ok in [
        'http://nas.local:7878',
        'https://nas.tail1234.ts.net',
        'HTTP://NAS:7878',
        'http://100.101.102.103:7878/',
        'http://[::1]:7878',
      ]) {
        expect(ConnectCode.serverError(ok), isNull, reason: ok);
      }
    });

    test('serverError names each rejection with its own error', () {
      const cases = <String, ConnectCodeError>{
        'ftp://nas': ConnectCodeError.serverNotHttp,
        'javascript:alert(1)': ConnectCodeError.serverNotHttp,
        'nas.local:7878': ConnectCodeError.serverNotHttp,
        'nas': ConnectCodeError.serverNotHttp,
        '': ConnectCodeError.serverNotHttp,
        'http://': ConnectCodeError.emptyHost,
        'https://:7878': ConnectCodeError.emptyHost,
        'http://nas@evil': ConnectCodeError.userinfo,
        'http://user:pw@nas.local:7878': ConnectCodeError.userinfo,
        'http://@nas': ConnectCodeError.userinfo,
        'http://user@:7878': ConnectCodeError.userinfo,
      };
      for (final entry in cases.entries) {
        expect(
          ConnectCode.serverError(entry.key),
          entry.value,
          reason: '"${entry.key}"',
        );
      }
      // The userinfo is read off the authority only: an @ in the path or
      // query is not userinfo.
      expect(ConnectCode.serverError('http://nas.local/a@b'), isNull);
      expect(ConnectCode.serverError('http://nas.local/?q=a@b'), isNull);
    });

    test('serverError never throws on garbage', () {
      for (final bad in ['http://[::1', '%%%', '::']) {
        expect(
          () => ConnectCode.serverError(bad),
          returnsNormally,
          reason: bad,
        );
        expect(ConnectCode.serverError(bad), isNotNull, reason: bad);
      }
    });
  });

  test('connect_code.dart imports no Flutter library', () {
    final source = File('lib/src/connect_code.dart').readAsStringSync();
    expect(source, isNot(contains('package:flutter')));
    expect(source, isNot(contains('package:material_ui')));
    expect(source, isNot(contains('dart:ui')));
  });
}
