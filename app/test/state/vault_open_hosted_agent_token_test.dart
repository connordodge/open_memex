// WI #217 (U4, Spec #197 R61, R64; ruling D17, lead ruling on the
// vault_open_hosted.dart:256 switch): a saved server whose stored token is
// the server's agent token can't open a vault. The probe answers 403
// `agent_token_not_allowed` (`ServerProbeKind.agentToken`), and the open
// path gives `HostedTokenRejected` with today's token-rejected copy (no new
// copy outside the connect dialog), never "isn't a memex vault server", and
// reads no vault route.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/settings.dart';
import 'package:open_memex_app/src/state/vault_access_state.dart';
import 'package:open_memex_app/src/state/vault_open_hosted.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../support/fake_vault_server.dart';
import '../support/font_fetch_hold.dart';
import '../support/hosted_harness.dart';
import '../support/vault_folders.dart';

void main() {
  holdFontFetches();

  test('opening a hosted vault whose saved token is the agent token gives token rejected and opens nothing', () async {
    final local = createVaultFolder('om217_keep_');
    final h = await hostedContainer(
      servers: [HostedServerFixture(storedToken: fakeAgentToken)],
      recents: [LocalVaultRef(local.path), seedHostedRef],
      lastVault: LocalVaultRef(local.path),
    );

    final outcome = await h.controller.openVault(seedHostedRef);

    expect(
      outcome,
      isA<HostedTokenRejected>().having(
        (o) => o.message,
        'message',
        'nas rejected the access token',
      ),
    );
    outcome as HostedTokenRejected;
    expect(outcome.vault, seedHostedRef);
    expect(outcome.serverName, 'nas');
    expect(h.read(currentVaultProvider), isNull);
    expect(h.read(vaultAccessProvider), isNull);
    expect(
      h.read(recentRowOutcomeProvider(seedHostedRef)),
      isA<RecentRowFailed>().having((r) => r.failure, 'failure', outcome),
    );
    final settings = h.read(settingsProvider);
    expect(settings.lastVaultRef, LocalVaultRef(local.path));

    final server = h.first.server;
    expect(server.requests.map((r) => r.url.path).toList(), [
      '/api/v1/info',
    ], reason: 'the probe failed first: no vault route is read');
    expect(
      server.requests.single.headers['authorization'],
      'Bearer $fakeAgentToken',
    );
  });
}
