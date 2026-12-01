// WI #256 review r2, finding 3: a first Today edit whose create the server
// answered (or may have answered) before the app was killed must not be added
// to the daily note a second time when the draft is restored from the durable
// unsent store. A queued `virtual-today:` entry keeps the text its create
// used (its baseText), so the restored draft's retry, which answers
// `daily_note_exists` for a note ending with that text, resolves as that
// create and replaces the note's text instead of appending the full text.
//
// Two containers over one in-memory store stand for the launch before and the
// launch after the kill (the first is never disposed by the app). Hosted
// paths are built from the vault-name constants.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/mobile/unsent_store.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/state/today_state.dart'
    show virtualTodayNote;
import 'package:open_memex_app/src/state/vault_open_controller.dart';

import '../support/fake_vault_server.dart';
import '../support/hosted_harness.dart';
import '../support/mobile_pump.dart';
import '../support/mobile_servers_rig.dart';

const _date = '2026-10-20';
const _sent = 'typed in home before the kill';
const _more = ' and typed more after it was sent';
const _dailyId = '01M5DQAYZ9D20HOMEDA1LY0256';
const _notes = '/vaults/$wi256Home/api/v1/notes';

Map<String, Object?> _dailyJson(String content) => {
  'agent_read_only': false,
  'content_md': content,
  'created_at': 1792535788000,
  'footer_tags': <String>[],
  'frontmatter': {'role': 'daily'},
  'note_id': _dailyId,
  'tags': <String>[],
  'title': _date,
  'updated_at': 1792535788000,
  'version': 1,
};

/// The first launch's nas: it creates home's daily note.
HostedServerFixture _launchOneNas() {
  final nas = wi256Nas();
  nas.server
    ..route(
      'POST',
      _notes,
      status: 201,
      json: {
        'adopted': false,
        'note_id': _dailyId,
        'tags': <String>[],
        'title': _date,
      },
    )
    ..route('GET', '$_notes/$_dailyId', json: _dailyJson(_sent));
  return nas;
}

/// The launch after the kill: home's daily note exists holding [_sent], and
/// the app opens home with [store] restored. Returns the patches home got
/// for the note, once the retry has landed.
Future<List<Map<String, Object?>>> _relaunchAndOpenHome({
  required UnsentStore store,
  required HostedServerFixture nas,
}) async {
  nas.server
    ..failure = null
    ..route(
      'POST',
      _notes,
      status: 409,
      json: {
        'error': {
          'code': 'daily_note_exists',
          'date': _date,
          'existing_id': _dailyId,
          'message': 'a daily note for $_date already exists: $_dailyId',
        },
      },
    )
    ..route('GET', '$_notes/$_dailyId', json: _dailyJson(_sent));
  nas.serveSave(wi256Home, _dailyId);
  final rig = await mobileContainer(
    servers: [nas, wi256Office()],
    recents: const [wi256HomeRef],
    lastVault: wi256HomeRef,
    overrides: [unsentStoreProvider.overrideWithValue(store)],
  );
  await rig.read(pendingSaveQueueProvider.notifier).restore();
  // The editor follows the restored queue and the open vault.
  rig.read(editorControllerProvider.notifier);
  final mark = nas.server.requests.length;
  expect(
    await rig.read(vaultOpenControllerProvider).openVault(wi256HomeRef),
    isA<VaultOpened>(),
  );
  await pumpEventQueue(times: 200);
  await Future<void>.delayed(const Duration(milliseconds: 100));
  expect(rig.read(pendingSaveQueueProvider), isEmpty);
  return [
    for (final r in nas.server.requests.skip(mark))
      if (r.method == 'PATCH' && r.url.path == '$_notes/$_dailyId')
        jsonDecode(r.body) as Map<String, Object?>,
  ];
}

void main() {
  test('a create answered after team opened and killed before home reopens is replaced by the full text not appended to', () async {
    final store = InMemoryUnsentStore();
    final nas = _launchOneNas();
    final rig = await mobileContainer(
      servers: [nas, wi256Office()],
      recents: const [wi256HomeRef],
      lastVault: wi256HomeRef,
      overrides: [unsentStoreProvider.overrideWithValue(store)],
    );
    final open = rig.read(vaultOpenControllerProvider);
    expect(await open.openVault(wi256HomeRef), isA<VaultOpened>());
    final editor = rig.read(editorControllerProvider.notifier);
    editor.loadNote(virtualTodayNote(_date));
    editor.onContentChanged(_sent);
    nas.server.hold();
    editor.flushPendingSave();
    await pumpEventQueue();
    // The create is in flight: more is typed, then team opens, then nas
    // answers the create (parked for home).
    editor.onContentChanged('$_sent$_more');
    expect(await open.openVault(wi256TeamRef), isA<VaultOpened>());
    editor.loadNote(virtualTodayNote(_date));
    nas.server.release();
    await pumpEventQueue(times: 200);
    await Future<void>.delayed(const Duration(milliseconds: 100));

    final parked = rig.read(pendingSaveQueueProvider).single;
    expect(parked.save.text, '$_sent$_more');
    expect(
      parked.baseText,
      _sent,
      reason: 'the parked entry keeps the text its create used',
    );
    final stored = await store.load();
    expect(
      [for (final q in stored.entries) q.baseText],
      [_sent],
      reason: 'the store holds it too, for the launch after a kill',
    );

    final patches = await _relaunchAndOpenHome(store: store, nas: nas);
    expect(patches, hasLength(1));
    expect(
      patches.single['content_md'],
      '$_sent$_more',
      reason: 'the note holds the full text once, not the first text twice',
    );
  });

  test('a create the server may have made before the connection dropped and a kill is replaced by the full text not appended to', () async {
    final store = InMemoryUnsentStore();
    final nas = _launchOneNas();
    final rig = await mobileContainer(
      servers: [nas, wi256Office()],
      recents: const [wi256HomeRef],
      lastVault: wi256HomeRef,
      overrides: [unsentStoreProvider.overrideWithValue(store)],
    );
    final open = rig.read(vaultOpenControllerProvider);
    expect(await open.openVault(wi256HomeRef), isA<VaultOpened>());
    final editor = rig.read(editorControllerProvider.notifier);
    editor.loadNote(virtualTodayNote(_date));
    editor.onContentChanged(_sent);
    // The request is sent and the connection closes before an answer: the
    // note may exist with the sent text.
    nas.server.failure = FakeServerFailure.drop;
    editor.flushPendingSave();
    await pumpEventQueue(times: 100);
    editor.onContentChanged('$_sent$_more');
    await pumpEventQueue(times: 100);

    final queued = rig.read(pendingSaveQueueProvider).single;
    expect(queued.save.text, '$_sent$_more');
    expect(
      queued.baseText,
      _sent,
      reason: 'the queued entry keeps the text the dropped create sent',
    );

    final patches = await _relaunchAndOpenHome(store: store, nas: nas);
    expect(patches, hasLength(1));
    expect(patches.single['content_md'], '$_sent$_more');
  });
}
