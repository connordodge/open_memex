// `+ New topic` on a hosted vault: no local `memex` binary and no local
// vault path, yet the topic is written through the hosted vault access. It
// used to refuse with "The memex CLI is not available." before any write.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/screens/workspace.dart';
import 'package:open_memex_app/src/state/topic_actions.dart';
import 'package:open_memex_app/src/state/vault_access_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../support/hosted_harness.dart';

void main() {
  testWidgets(
    'on a hosted vault with no memex binary New topic gets past the CLI check',
    (tester) async {
      final h = await pumpHostedApp(tester);
      await pumpWhile(tester, () => h.controller.openVault(seedHostedRef));
      expect(h.read(memexCliProvider), isNull);
      expect(h.read(currentVaultProvider)!.localPath, isNull);
      expect(h.read(vaultAccessProvider)?.canWrite, isTrue);
      final ref = tester.element(find.byType(Workspace)) as WidgetRef;

      Object? error;
      await pumpWhile(tester, () async {
        try {
          await createTopicFromSidebar(ref, 'Player Loop');
        } catch (e) {
          error = e;
        }
      });

      expect('$error', isNot(contains('The memex CLI is not available.')));
    },
  );
}
