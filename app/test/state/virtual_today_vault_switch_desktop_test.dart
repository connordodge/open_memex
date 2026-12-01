// WI #256, ruling D20 (AC 19), the desktop switch: the app without the
// mobile overrides (a desktop vault switch is the same open controller call
// its pills make). A first Today edit typed in one vault and still in
// flight or unsent when another vault opens never shows in that vault's
// Today and never creates a daily note there; it still saves into its own
// vault. Hosted paths are built from the vault-name constants.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/state/today_state.dart'
    show virtualTodayNote;
import 'package:open_memex_app/src/state/vault_open_controller.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../support/fake_vault_server.dart';
import '../support/hosted_harness.dart';
import '../support/mobile_servers_rig.dart';

const _date = '2026-10-20';
const _typed = 'typed in home before the desktop switch';

/// Every write [server] got from [mark] on, as `METHOD path`.
List<String> _writes(FakeVaultServer server, [int mark = 0]) => [
  for (final r in server.requests.skip(mark))
    if (r.method != 'GET') '${r.method} ${r.url.path}',
];

Future<(HostedHarness, HostedServerFixture, int)> _typeThenSwitch({
  required bool down,
  required HostedVaultRef other,
}) async {
  final nas = wi256Nas();
  final h = await hostedContainer(
    servers: [nas, wi256Office()],
    recents: const [wi256HomeRef],
    lastVault: wi256HomeRef,
  );
  final open = h.read(vaultOpenControllerProvider);
  expect(await open.openVault(wi256HomeRef), isA<VaultOpened>());
  final editor = h.read(editorControllerProvider.notifier);
  editor.loadNote(virtualTodayNote(_date));
  editor.onContentChanged(_typed);
  final mark = nas.server.requests.length;
  if (down) {
    nas.server.failure = FakeServerFailure.refused;
  } else {
    nas.server.hold();
  }
  editor.flushPendingSave();
  await pumpEventQueue();
  if (down) nas.server.failure = null;
  expect(await open.openVault(other), isA<VaultOpened>());
  if (!down) nas.server.release();
  editor.loadNote(virtualTodayNote(_date));
  await pumpEventQueue(times: 200);
  await Future<void>.delayed(const Duration(milliseconds: 100));
  return (h, nas, mark);
}

void main() {
  test('on the desktop a first Today edit in flight when team opens shows nothing in team and creates the note in home only', () async {
    final (h, nas, mark) = await _typeThenSwitch(
      down: false,
      other: wi256TeamRef,
    );

    expect(h.read(currentVaultProvider), wi256TeamRef);
    expect(h.read(editorControllerProvider).contentMd, isEmpty);
    final writes = _writes(nas.server, mark);
    expect(
      writes.where((w) => w.startsWith('POST /vaults/$wi256Home/')),
      hasLength(1),
      reason: 'the daily note was created in home',
    );
    expect(writes.where((w) => !w.contains('/vaults/$wi256Home/')), isEmpty);
    final office = h.servers.firstWhere((s) => s.id == wi256OfficeId);
    expect(_writes(office.server), isEmpty);
    expect(h.read(pendingSaveQueueProvider), isEmpty);
  });

  test('on the desktop a first Today edit home could not send stays queued for home and never reaches recipes', () async {
    final (h, nas, mark) = await _typeThenSwitch(
      down: true,
      other: wi256RecipesRef,
    );

    expect(h.read(editorControllerProvider).contentMd, isEmpty);
    expect(
      _writes(
        nas.server,
        mark,
      ).where((w) => w.contains('/vaults/$wi256Recipes/')),
      isEmpty,
    );
    final queued = h.read(pendingSaveQueueProvider);
    expect([for (final q in queued) q.vault], everyElement(wi256HomeRef));
    expect([for (final q in queued) q.save.text], contains(_typed));
  });
}
