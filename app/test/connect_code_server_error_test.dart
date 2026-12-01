// WI #251 (A2; Spec #248 Req 12; ruling D7 (2)): `ConnectCode.serverError`,
// the public check the sheet and the mobile app's scanner share: an http or
// https URL with a host and no userinfo. Kept apart from
// connect_code_test.dart so that file compiles against the red-mode
// skeleton. Invented values only.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/connect_code.dart';

void main() {
  group('server check (AC2)', () {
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
}
