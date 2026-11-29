// WI #217 (U4, Spec #197 R66; ruling D17): Claude Desktop detection on a
// hosted vault whose server gives agents their own token. The Connect tab's
// State passes the access token per call (`accessToken:`); a hosted match
// whose `env.MEMEX_ACCESS_TOKEN` equals it reads "uses the access token —
// copy again to give it the agent token", one holding the agent token reads
// as set up. No result carries either token.
//
// API under test (app/lib/src/agents_sheet/connect/claude_config_match.dart):
//   detectClaudeDesktopSetup(read, {vault, homeDirectory, resolvePath,
//       String? accessToken})
//   ClaudeDesktopHostedAccessToken({entryName}) with statusText
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/agents_sheet/connect/claude_config_match.dart';
import 'package:open_memex_app/src/agents_sheet/connect/claude_config_reader.dart';

const _home = '/Users/you';
const _address = 'http://192.168.1.20:7878/vaults/work/mcp';
const _bundled = '/Applications/Open Memex.app/Contents/MacOS/memex';
const _hosted = HostedClaudeVaultTarget(_address);

/// Run-time tokens, so no assertion leans on a const instance.
final _access = 'access-${List.filled(6, 'c91e').join()}';
final _agent = 'agent-${List.filled(6, '7f3a').join()}';

String _identity(String path) => path;

Map<String, Object?> _entry(List<String> args, {Object? env}) => {
  'command': _bundled,
  'args': ['serve', ...args],
  'env': ?env,
};

ClaudeDesktopSetup _detect(
  Map<String, Object?> servers, {
  ClaudeVaultTarget vault = _hosted,
  String? accessToken,
}) => detectClaudeDesktopSetup(
  ClaudeConfigContents(jsonEncode({'mcpServers': servers})),
  vault: vault,
  homeDirectory: _home,
  resolvePath: _identity,
  accessToken: accessToken,
);

void main() {
  test('a hosted entry whose env token is the access token reads uses the access token', () {
    final setup = _detect({
      'memex-work': _entry(
        ['--remote', _address],
        env: {'MEMEX_ACCESS_TOKEN': _access},
      ),
    }, accessToken: _access);

    expect(
      setup,
      isA<ClaudeDesktopHostedAccessToken>().having(
        (s) => s.entryName,
        'entryName',
        'memex-work',
      ),
    );
    expect(
      setup.statusText,
      'Claude Desktop is set up for this vault as "memex-work" · uses the '
      'access token — copy again to give it the agent token',
    );
  });

  test('the uses the access token line names the matched entry', () {
    final setup = ClaudeDesktopHostedAccessToken(
      entryName: 'nas-${'studio'.toUpperCase()}',
    );
    expect(
      setup.statusText,
      'Claude Desktop is set up for this vault as "nas-STUDIO" · uses the '
      'access token — copy again to give it the agent token',
    );
  });

  test('a hosted entry given by --remote=url with the access token reads uses the access token', () {
    final setup = _detect({
      'other': {'command': '/usr/bin/other'},
      'memex-nas': _entry(
        ['--remote=$_address/'],
        env: {'MEMEX_ACCESS_TOKEN': _access, 'OTHER': 'x'},
      ),
    }, accessToken: _access);

    expect(
      setup,
      isA<ClaudeDesktopHostedAccessToken>().having(
        (s) => s.entryName,
        'entryName',
        'memex-nas',
      ),
    );
  });

  test('a hosted entry whose env token is the agent token reads as set up', () {
    final setup = _detect({
      'memex-work': _entry(
        ['--remote', _address],
        env: {'MEMEX_ACCESS_TOKEN': _agent},
      ),
    }, accessToken: _access);

    expect(
      setup,
      isA<ClaudeDesktopHostedMatch>().having(
        (s) => s.entryName,
        'entryName',
        'memex-work',
      ),
    );
    expect(
      setup.statusText,
      'Claude Desktop is set up for this vault as "memex-work"',
    );
  });

  // Without an agent token (an older server, or none fetched) the access
  // token is the right one: no warning.
  test('without an access token to compare a hosted match reads as set up', () {
    final setup = _detect({
      'memex-work': _entry(
        ['--remote', _address],
        env: {'MEMEX_ACCESS_TOKEN': _access},
      ),
    });
    expect(setup, isA<ClaudeDesktopHostedMatch>());
  });

  test('a hosted entry with no env or a non string token reads as set up', () {
    for (final env in <Object?>[
      null,
      <String, Object?>{},
      {'MEMEX_ACCESS_TOKEN': 42},
      'not a map',
    ]) {
      final setup = _detect({
        'memex-work': _entry(['--remote', _address], env: env),
      }, accessToken: _access);
      expect(setup, isA<ClaudeDesktopHostedMatch>(), reason: '$env');
    }
  });

  test(
    'an entry for another vault holding the access token is not this vault',
    () {
      final setup = _detect({
        'memex-other': _entry(
          ['--remote', 'http://192.168.1.20:7878/vaults/other/mcp'],
          env: {'MEMEX_ACCESS_TOKEN': _access},
        ),
      }, accessToken: _access);
      expect(setup, isA<ClaudeDesktopNotSetUp>());
    },
  );

  test('a local target ignores the access token', () {
    final setup = _detect(
      {
        'memex': _entry(
          ['--vault', '/Users/you/Notes/Studio'],
          env: {'MEMEX_ACCESS_TOKEN': _access},
        ),
      },
      vault: const LocalClaudeVaultTarget('/Users/you/Notes/Studio'),
      accessToken: _access,
    );
    expect(setup, isA<ClaudeDesktopLocalMatch>());
  });

  test('no detection result or status line carries either token', () {
    final results = [
      _detect({
        'memex-work': _entry(
          ['--remote', _address],
          env: {'MEMEX_ACCESS_TOKEN': _access},
        ),
      }, accessToken: _access),
      _detect({
        'memex-work': _entry(
          ['--remote', _address],
          env: {'MEMEX_ACCESS_TOKEN': _agent},
        ),
      }, accessToken: _access),
    ];
    expect(results.first, isA<ClaudeDesktopHostedAccessToken>());
    for (final r in results) {
      for (final text in ['$r', r.statusText]) {
        expect(text, isNot(contains(_access)));
        expect(text, isNot(contains(_agent)));
      }
    }
  });
}
