// WI #365 (B3, Spec #349 R55, TD16; ruling D6): the mind-map support gate.
//
// API under test (app/lib/src/state/mind_map_support.dart):
//   const kUpdateMemexForMindMaps = 'Update memex to use mind maps';
//   serverFeaturesProvider  Set<String>: the open hosted vault's server
//                           features; empty for a local vault or none.
//   mindMapSupportProvider  bool: true for a local vault; hosted: true
//                           exactly when the features contain `mind_maps`;
//                           false with no open vault.
//   isMindMapUnsupported(MemexException e): e.code == null and the message
//                           holds an older CLI's clap refusal of
//                           `--role mind-map` or `--mind-map-json`.
// The hosted cases open through the real open path against FakeVaultServers
// (test/support/hosted_harness.dart).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/memex_cli.dart';
import 'package:open_memex_app/src/state/mind_map_support.dart';
import 'package:open_memex_app/src/state/vault_open_controller.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../support/fake_memex_cli.dart';
import '../support/hosted_harness.dart';

const _wi365LocalVault = LocalVaultRef('/vaults/My Vault');

/// A second saved server whose info has no `features` key (an older server).
HostedServerFixture _wi365Studio() => HostedServerFixture(
  id: 'srv-studio',
  name: 'studio',
  url: 'http://studio.local:9000',
  token: 'studio-token-365',
  vaultName: 'work',
);

/// The default fake server (`nas`), whose info lists [features].
HostedServerFixture _wi365Nas(List<String> features) =>
    HostedServerFixture()..server.features = features;

/// The real clap 4 refusal of `memex add --role mind-map` by an older CLI.
const _wi365RoleRefusal =
    "error: invalid value 'mind-map' for '--role <ROLE>'\n"
    '  [possible values: daily, topic]\n'
    '\n'
    "For more information, try '--help'.\n";

/// The real clap 4 refusal of `memex update --mind-map-json` by an older CLI.
const _wi365FlagRefusal =
    "error: unexpected argument '--mind-map-json' found\n"
    '\n'
    "  tip: to pass '--mind-map-json' as a value, use '-- --mind-map-json'\n"
    '\n'
    'Usage: memex update [OPTIONS] --vault <VAULT> --note-id <NOTE_ID>\n';

MemexException _wi365Cli(String operation, String stderr) =>
    MemexException.fromCliFailure(
      operation,
      MemexResult(exitCode: 2, stdout: '', stderr: stderr),
    );

void main() {
  group('hosted gate (AC13)', () {
    test('a hosted open whose server lists mind_maps supports mind maps and one without features does not', () async {
      final nas = _wi365Nas(['mind_maps', 'canvas_edits']);
      final studio = _wi365Studio();
      final h = await hostedContainer(servers: [nas, studio]);

      expect(await h.controller.openVault(seedHostedRef), isA<VaultOpened>());
      expect(h.read(serverFeaturesProvider), contains('mind_maps'));
      expect(h.read(serverFeaturesProvider), {'mind_maps', 'canvas_edits'});
      expect(h.read(mindMapSupportProvider), isTrue);

      expect(
        await h.controller.openVault(studio.ref('work')),
        isA<VaultOpened>(),
      );
      expect(h.read(serverFeaturesProvider), isEmpty);
      expect(h.read(mindMapSupportProvider), isFalse);
    });

    test('a hosted server that lists other features but not mind_maps does not support mind maps', () async {
      final nas = _wi365Nas(['mind_maps']);
      final studio = _wi365Studio()..server.features = ['canvas_edits'];
      final h = await hostedContainer(servers: [nas, studio]);

      await h.controller.openVault(seedHostedRef);
      expect(h.read(mindMapSupportProvider), isTrue);

      await h.controller.openVault(studio.ref('work'));

      expect(h.read(serverFeaturesProvider), {'canvas_edits'});
      expect(h.read(mindMapSupportProvider), isFalse);
    });

    test(
      'the features follow the open vault not a stale session of another vault',
      () async {
        final h = await hostedContainer(
          servers: [
            _wi365Nas(['mind_maps']),
          ],
        );
        await h.controller.openVault(seedHostedRef);
        expect(h.read(mindMapSupportProvider), isTrue);

        // A hosted ref no open has made a session for yet.
        h.read(currentVaultProvider.notifier).state = const HostedVaultRef(
          'srv-other',
          'elsewhere',
        );

        expect(h.read(serverFeaturesProvider), isEmpty);
        expect(h.read(mindMapSupportProvider), isFalse);
      },
    );
  });

  group('local and no vault (AC14)', () {
    test('a local vault supports mind maps with no server features and no vault does not', () async {
      final h = await hostedContainer(
        servers: [
          _wi365Nas(['mind_maps']),
        ],
      );
      await h.controller.openVault(seedHostedRef);
      expect(h.read(serverFeaturesProvider), {'mind_maps'});

      // A local vault after a hosted one: the old session is still held.
      h.read(currentVaultProvider.notifier).state = _wi365LocalVault;
      expect(h.read(mindMapSupportProvider), isTrue);
      expect(h.read(serverFeaturesProvider), isEmpty);

      h.read(currentVaultProvider.notifier).state = null;
      expect(h.read(mindMapSupportProvider), isFalse);
      expect(h.read(serverFeaturesProvider), isEmpty);
    });

    test('a bare container with a local vault open supports mind maps', () {
      final container = ProviderContainer(
        overrides: [currentVaultProvider.overrideWith((_) => _wi365LocalVault)],
      );
      addTearDown(container.dispose);

      expect(container.read(mindMapSupportProvider), isTrue);
      expect(container.read(serverFeaturesProvider), isEmpty);
    });
  });

  test('kUpdateMemexForMindMaps is the R55 message', () {
    expect(kUpdateMemexForMindMaps, 'Update memex to use mind maps');
  });

  group('isMindMapUnsupported (AC16)', () {
    test('isMindMapUnsupported is true for the older CLI role and flag refusals and false for other failures', () {
      final role = _wi365Cli('add', _wi365RoleRefusal);
      expect(role.code, isNull);
      expect(isMindMapUnsupported(role), isTrue);

      final flag = _wi365Cli('update', _wi365FlagRefusal);
      expect(flag.code, isNull);
      expect(isMindMapUnsupported(flag), isTrue);

      // C1 failures keep their code: never an older CLI's clap refusal,
      // even when the message names the same text.
      final invalid = _wi365Cli(
        'add',
        FakeMemexCli.error(
          'invalid_argument',
          "invalid value 'mind-map' for '--role <ROLE>'",
        ).stderr,
      );
      expect(invalid.code, 'invalid_argument');
      expect(isMindMapUnsupported(invalid), isFalse);

      final conflict = _wi365Cli(
        'update',
        FakeMemexCli.error(
          'version_conflict',
          "unexpected argument '--mind-map-json' found",
          {'current_version': 4},
        ).stderr,
      );
      expect(conflict.code, 'version_conflict');
      expect(isMindMapUnsupported(conflict), isFalse);

      final other = _wi365Cli(
        'update',
        "error: unexpected argument '--frobnicate' found\n",
      );
      expect(other.code, isNull);
      expect(isMindMapUnsupported(other), isFalse);
    });

    test('isMindMapUnsupported is false for other role values a hosted HTTP failure and a plain C1 message', () {
      expect(
        isMindMapUnsupported(
          _wi365Cli(
            'add',
            "error: invalid value 'canvas' for '--role <ROLE>'\n",
          ),
        ),
        isFalse,
      );
      expect(
        isMindMapUnsupported(MemexException('update failed: HTTP 400')),
        isFalse,
      );
      expect(
        isMindMapUnsupported(
          MemexException.fromC1('add', {
            'code': 'role_rule',
            'message': 'a mind map needs a title',
          }),
        ),
        isFalse,
      );
      // Each refusal alone is enough, whichever operation saw it.
      expect(
        isMindMapUnsupported(_wi365Cli('update', _wi365RoleRefusal)),
        isTrue,
      );
      expect(isMindMapUnsupported(_wi365Cli('add', _wi365FlagRefusal)), isTrue);
    });
  });
}
