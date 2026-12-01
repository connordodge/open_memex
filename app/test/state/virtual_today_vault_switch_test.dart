// WI #256, ruling D20 (late, 2026-11-30): the editor's virtual Today
// drafts and their pending resolution are keyed by (vault, date). A first
// Today edit typed in one vault and still unsent or in flight when another
// vault opens never shows in that vault's Today and never creates a daily
// note there; it still saves into its own vault. Hosted paths are built
// from the vault-name constants.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/state/today_state.dart'
    show virtualTodayNote;
import 'package:open_memex_app/src/state/vault_open_controller.dart';
import 'package:open_memex_app/src/state/vault_state.dart';

import '../support/fake_vault_server.dart';
import '../support/hosted_harness.dart';
import '../support/mobile_pump.dart';
import '../support/mobile_servers_rig.dart';

/// A day with no daily note in the fixtures.
const _date = '2026-10-20';
const _typed = 'typed in home before the switch';

/// Opens home on nas, types [_typed] as Today's first edit, makes nas hold
/// ([down] false) or refuse ([down] true) requests, sends the edit, then
/// opens [other] and its Today. A held create answers only once [other] is
/// open (it is on another server). Returns the rig, nas's fixture and the
/// index of nas's first request after the edit was typed.
Future<(MobileRig, HostedServerFixture, int)> _typeThenSwitch({
  required bool down,
  required HostedVaultRef other,
}) async {
  final nas = wi256Nas();
  final rig = await mobileContainer(
    servers: [nas, wi256Office()],
    recents: const [wi256HomeRef],
    lastVault: wi256HomeRef,
  );
  final open = rig.read(vaultOpenControllerProvider);
  expect(await open.openVault(wi256HomeRef), isA<VaultOpened>());
  final editor = rig.read(editorControllerProvider.notifier);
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
  // Unreachable: the create already failed and was queued; the other vault
  // opens with the server back. Held: the create is still in flight.
  if (down) nas.server.failure = null;
  expect(await open.openVault(other), isA<VaultOpened>());
  if (!down) nas.server.release();
  editor.loadNote(virtualTodayNote(_date));
  await pumpEventQueue(times: 200);
  await Future<void>.delayed(const Duration(milliseconds: 100));
  return (rig, nas, mark);
}

/// Every write [server] got from [mark] on, as `METHOD path`.
List<String> _writes(FakeVaultServer server, [int mark = 0]) => [
  for (final r in server.requests.skip(mark))
    if (r.method != 'GET') '${r.method} ${r.url.path}',
];

void main() {
  test('a first Today edit in flight when team opens shows nothing in team and creates the note in home only', () async {
    final (rig, nas, mark) = await _typeThenSwitch(
      down: false,
      other: wi256TeamRef,
    );

    expect(rig.read(editorControllerProvider).contentMd, isEmpty);
    final writes = _writes(nas.server, mark);
    expect(
      writes.where((w) => w.startsWith('POST /vaults/$wi256Home/')),
      hasLength(1),
      reason: 'the daily note was created in home',
    );
    expect(writes.where((w) => !w.contains('/vaults/$wi256Home/')), isEmpty);
    final office = rig.servers.firstWhere((s) => s.id == wi256OfficeId);
    expect(
      _writes(office.server),
      isEmpty,
      reason: 'no daily note was created in team',
    );
    expect(rig.read(pendingSaveQueueProvider), isEmpty);
  });

  test('a first Today edit home could not send stays queued for home and never reaches recipes', () async {
    final (rig, nas, mark) = await _typeThenSwitch(
      down: true,
      other: wi256RecipesRef,
    );

    expect(rig.read(editorControllerProvider).contentMd, isEmpty);
    expect(
      _writes(
        nas.server,
        mark,
      ).where((w) => w.contains('/vaults/$wi256Recipes/')),
      isEmpty,
    );
    final queued = rig.read(pendingSaveQueueProvider);
    expect([for (final q in queued) q.vault], everyElement(wi256HomeRef));
    expect(
      [for (final q in queued) q.save.text],
      contains(_typed),
      reason: 'home keeps the text to send when it answers',
    );
  });
}
