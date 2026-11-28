// WI #206 (A0, Spec #197 TD4): `MemexCli.run` takes an `environment` that
// the child process gets on top of the app's own, so `memex backup --remote`
// reads `MEMEX_ACCESS_TOKEN` from it and the token never goes on argv. These
// tests run a real child (`/bin/sh`), never `memex`, as
// `memex_cli_timeout_test.dart` does: the SDK behaviour the seam relies on
// (`Process.start` adding to the parent environment) is pinned against the
// real SDK.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/memex_cli.dart';

import 'support/fake_memex_cli.dart';

/// Prints `$MEMEX_ACCESS_TOKEN|<1 when PATH is set>`.
const _script = r'printf "%s|%s" "$MEMEX_ACCESS_TOKEN" "${PATH:+1}"';

/// A run-time token, so nothing can pass on a literal.
String _token() =>
    'tok-${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}';

final _sh = MemexCli(binaryPath: '/bin/sh');

void main() {
  test(
    'run passes environment to the process and keeps the app environment',
    () async {
      final token = _token();

      final r = await _sh.run(
        ['-c', _script],
        environment: {'MEMEX_ACCESS_TOKEN': token},
      );

      expect(r.exitCode, 0, reason: r.stderr);
      expect(r.stdout, '$token|1');
    },
  );

  test('run with a timeout passes environment as well', () async {
    final token = _token();

    final r = await _sh.run(
      ['-c', _script],
      timeout: const Duration(seconds: 20),
      environment: {'MEMEX_ACCESS_TOKEN': token},
    );

    expect(r.exitCode, 0, reason: r.stderr);
    expect(r.stdout, '$token|1');
  });

  test(
    'run without environment gives the child only the app environment',
    () async {
      final r = await _sh.run(['-c', r'printf "%s" "${PATH:+1}"']);

      expect(r.exitCode, 0, reason: r.stderr);
      expect(r.stdout, '1');
    },
  );

  test('FakeMemexCli records the environment run receives', () async {
    final cli = FakeMemexCli()..on('backup', (_) => FakeMemexCli.ok('{}'));
    final env = {'MEMEX_ACCESS_TOKEN': _token()};

    await cli.run(['backup', '--remote', 'x'], environment: env);
    env['MEMEX_ACCESS_TOKEN'] = 'changed after the call';
    await cli.run(['backup', '--vault', 'y']);

    expect(cli.calls[0].environment, isNot(env));
    expect(cli.calls[0].environment!.keys, ['MEMEX_ACCESS_TOKEN']);
    expect(() => cli.calls[0].environment!['X'] = 'y', throwsUnsupportedError);
    expect(cli.calls[1].environment, isNull);
    expect(cli.calls[0].toString(), contains('environment:'));
  });
}
