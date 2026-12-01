// WI #256, ruling D20 (late, 2026-11-30): the editor's virtual Today
// drafts and their pending resolution are keyed by (vault, date). A first
// Today edit typed in one vault and still unsent or in flight when another
// vault opens never shows in that vault's Today and never creates a daily
// note there; it still saves into its own vault. Hosted paths are built
// from the vault-name constants.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/state/today_state.dart'
    show virtualTodayNote;
import 'package:open_memex_app/src/state/vault_open_controller.dart';
import 'package:open_memex_app/src/state/vault_open_hosted.dart'
    show
        HostedServerUnreachable,
        hostedOfflineOpenProvider,
        hostedSessionProvider;
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_vault_access.dart';
import 'package:open_memex_app/src/vault_access/vault_access.dart';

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

/// The daily note the routed create makes in home.
const _dailyId = '01M5DQAYZ9D20HOMEDA1LY0001';
const _more = ' and typed more while it was sent';

/// `GET` of [_dailyId] in home: the daily note holding [content].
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

  test('text typed while home creates its daily note is saved into home once home opens again after a switch to team', () async {
    final nas = wi256Nas();
    final notes = '/vaults/$wi256Home/api/v1/notes';
    nas.server
      ..route(
        'POST',
        notes,
        status: 201,
        json: {
          'adopted': false,
          'note_id': _dailyId,
          'tags': <String>[],
          'title': _date,
        },
      )
      ..route('GET', '$notes/$_dailyId', json: _dailyJson(_typed));
    nas.serveSave(wi256Home, _dailyId);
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
    nas.server.hold();
    editor.flushPendingSave();
    await pumpEventQueue();
    // The create is in flight: more is typed, then team opens.
    editor.onContentChanged('$_typed$_more');
    expect(await open.openVault(wi256TeamRef), isA<VaultOpened>());
    editor.loadNote(virtualTodayNote(_date));
    nas.server.release();
    await pumpEventQueue(times: 200);
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(rig.read(editorControllerProvider).contentMd, isEmpty);
    expect(rig.read(editorControllerProvider).errorMessage, isNull);
    final office = rig.servers.firstWhere((s) => s.id == wi256OfficeId);
    expect(_writes(office.server), isEmpty, reason: 'nothing went to team');
    final parked = rig.read(pendingSaveQueueProvider);
    expect([for (final q in parked) q.vault], [wi256HomeRef]);
    expect(
      [for (final q in parked) q.save.text],
      ['$_typed$_more'],
      reason: 'home keeps everything typed until it opens again',
    );

    // Home again: its create answers with the note it already made, which
    // takes the text typed since.
    nas.server.route(
      'POST',
      notes,
      status: 409,
      json: {
        'error': {
          'code': 'daily_note_exists',
          'date': _date,
          'existing_id': _dailyId,
          'message': 'a daily note for $_date already exists: $_dailyId',
        },
      },
    );
    final mark = nas.server.requests.length;
    expect(await open.openVault(wi256HomeRef), isA<VaultOpened>());
    await pumpEventQueue(times: 200);
    await Future<void>.delayed(const Duration(milliseconds: 100));

    final patches = [
      for (final r in nas.server.requests.skip(mark))
        if (r.method == 'PATCH' && r.url.path == '$notes/$_dailyId') r,
    ];
    expect(patches, hasLength(1));
    final body = jsonDecode(patches.single.body) as Map<String, Object?>;
    expect(body['content_md'], '$_typed$_more');
    expect(rig.read(pendingSaveQueueProvider), isEmpty);
    expect(_writes(office.server), isEmpty);
  });

  test('a first Today edit never sent when team opens is queued for home as the editor leaves it and is created in home once home opens again', () async {
    final nas = wi256Nas();
    final notes = '/vaults/$wi256Home/api/v1/notes';
    nas.server
      ..route(
        'POST',
        notes,
        status: 201,
        json: {
          'adopted': false,
          'note_id': _dailyId,
          'tags': <String>[],
          'title': _date,
        },
      )
      ..route('GET', '$notes/$_dailyId', json: _dailyJson(_typed));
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

    // Team opens with no flush, then the editor leaves home's Today.
    expect(await open.openVault(wi256TeamRef), isA<VaultOpened>());
    editor.loadNote(virtualTodayNote(_date));
    await pumpEventQueue(times: 200);
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(rig.read(editorControllerProvider).contentMd, isEmpty);
    expect(rig.read(editorControllerProvider).status, SaveStatus.idle);
    final office = rig.servers.firstWhere((s) => s.id == wi256OfficeId);
    expect(_writes(office.server), isEmpty, reason: 'nothing went to team');
    expect(
      _writes(nas.server, mark),
      isEmpty,
      reason: 'home is not open: nothing is sent to it yet',
    );
    final queued = rig.read(pendingSaveQueueProvider);
    expect([for (final q in queued) q.vault], [wi256HomeRef]);
    expect(
      [for (final q in queued) q.save.text],
      [_typed],
      reason: 'home keeps the unsent text to send when it opens',
    );

    // Home opens again: the queued text creates the daily note there.
    expect(await open.openVault(wi256HomeRef), isA<VaultOpened>());
    await pumpEventQueue(times: 200);
    await Future<void>.delayed(const Duration(milliseconds: 100));

    final posts = [
      for (final r in nas.server.requests.skip(mark))
        if (r.method == 'POST' && r.url.path == notes) r,
    ];
    expect(posts, hasLength(1));
    expect(posts.single.body, contains(_typed));
    expect(_writes(office.server), isEmpty);
    expect(rig.read(pendingSaveQueueProvider), isEmpty);
  });

  test('a first Today edit home creates while team opens and nas then refuses stays out of team and is kept for home', () async {
    final nas = wi256Nas();
    final notes = '/vaults/$wi256Home/api/v1/notes';
    nas.server.route(
      'POST',
      notes,
      status: 422,
      json: {
        'error': {'code': 'invalid_argument', 'message': 'home refused it'},
      },
    );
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
    nas.server.hold();
    editor.flushPendingSave();
    await pumpEventQueue();

    // The create is in flight when team opens on its Today; nas refuses it
    // only now.
    expect(await open.openVault(wi256TeamRef), isA<VaultOpened>());
    editor.loadNote(virtualTodayNote(_date));
    nas.server.release();
    await pumpEventQueue(times: 200);
    await Future<void>.delayed(const Duration(milliseconds: 100));

    final shown = rig.read(editorControllerProvider);
    expect(shown.contentMd, isEmpty);
    expect(shown.status, SaveStatus.idle, reason: 'home failed, not team');
    expect(shown.errorMessage, isNull);
    final office = rig.servers.firstWhere((s) => s.id == wi256OfficeId);
    expect(_writes(office.server), isEmpty);

    // Home's Today still holds what was typed, with the refusal.
    expect(await open.openVault(wi256HomeRef), isA<VaultOpened>());
    editor.loadNote(virtualTodayNote(_date));
    final home = rig.read(editorControllerProvider);
    expect(home.contentMd, _typed);
    expect(home.errorMessage, contains('home refused it'));
  });

  test('a first Today edit home could not send stays queued for home and team opened offline shows nothing from home', () async {
    final nas = wi256Nas();
    final office = wi256Office();
    final rig = await mobileContainer(
      servers: [nas, office],
      recents: const [wi256HomeRef],
      lastVault: wi256HomeRef,
    );
    final open = rig.read(vaultOpenControllerProvider);
    expect(await open.openVault(wi256HomeRef), isA<VaultOpened>());
    final editor = rig.read(editorControllerProvider.notifier);
    editor.loadNote(virtualTodayNote(_date));
    editor.onContentChanged(_typed);
    nas.server.failure = FakeServerFailure.refused;
    editor.flushPendingSave();
    await pumpEventQueue();

    // team's server can't be reached either: the vault opens offline.
    office.server.failure = FakeServerFailure.refused;
    expect(await open.openVault(wi256TeamRef), isA<HostedServerUnreachable>());
    expect(
      await rig.read(hostedOfflineOpenProvider)(wi256TeamRef),
      isA<VaultOpened>(),
    );
    editor.loadNote(virtualTodayNote(_date));
    await pumpEventQueue(times: 50);

    expect(rig.read(currentVaultProvider), wi256TeamRef);
    final shown = rig.read(editorControllerProvider);
    expect(shown.contentMd, isEmpty, reason: 'home text never shows in team');
    expect(shown.errorMessage, isNull);
    final queued = rig.read(pendingSaveQueueProvider);
    expect([for (final q in queued) q.vault], everyElement(wi256HomeRef));
    expect([for (final q in queued) q.save.text], contains(_typed));
    expect(
      _writes(office.server),
      isEmpty,
      reason: 'nothing of home was sent to team',
    );
  });

  // Merge of #280 (A6 retryQueuedFor) with D20: the retry driver's pass for
  // a vault that is not open finds that vault's virtual Today entry by
  // (vault, date) and never creates it through the open vault; the entry
  // is created in its own vault once that vault is open again.
  test('a queued virtual Today of home retried by retryQueuedFor while recipes is open is created in home only once home opens again', () async {
    final nas = wi256Nas();
    final homeNotes = '/vaults/$wi256Home/api/v1/notes';
    nas.server
      ..route(
        'POST',
        homeNotes,
        status: 201,
        json: {
          'adopted': false,
          'note_id': _dailyId,
          'tags': <String>[],
          'title': _date,
        },
      )
      ..route('GET', '$homeNotes/$_dailyId', json: _dailyJson(_typed));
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

    // Recipes, on the same server, opens with no flush; the editor leaves
    // home's Today, which queues the text for home.
    expect(await open.openVault(wi256RecipesRef), isA<VaultOpened>());
    editor.loadNote(virtualTodayNote(_date));
    await pumpEventQueue(times: 200);
    final queuedBefore = rig.read(pendingSaveQueueProvider);
    expect([for (final q in queuedBefore) q.vault], [wi256HomeRef]);
    final VaultAccess home = HostedVaultAccess(
      client: rig.read(hostedSessionProvider)!.client,
      vaultName: wi256Home,
    );
    final mark = nas.server.requests.length;

    await editor.retryQueuedFor(wi256HomeRef, home);
    await pumpEventQueue(times: 200);

    expect(
      _writes(nas.server, mark),
      isEmpty,
      reason:
          'home is not open: its create is neither sent to home nor to '
          'the open vault recipes',
    );
    expect(rig.read(editorControllerProvider).contentMd, isEmpty);
    final queued = rig.read(pendingSaveQueueProvider);
    expect([for (final q in queued) q.vault], [wi256HomeRef]);
    expect([for (final q in queued) q.save.text], [_typed]);
    expect([for (final q in queued) q.heldStatus], [null]);

    // Home opens again: its pass creates the daily note in home.
    final reopen = nas.server.requests.length;
    expect(await open.openVault(wi256HomeRef), isA<VaultOpened>());
    await pumpEventQueue(times: 200);
    await Future<void>.delayed(const Duration(milliseconds: 100));

    final posts = [
      for (final r in nas.server.requests.skip(reopen))
        if (r.method == 'POST' && r.url.path == homeNotes) r,
    ];
    expect(posts, hasLength(1));
    expect(posts.single.body, contains(_typed));
    expect(
      _writes(nas.server).where((w) => w.contains('/vaults/$wi256Recipes/')),
      isEmpty,
      reason: 'nothing of home was ever created in recipes',
    );
    expect(rig.read(pendingSaveQueueProvider), isEmpty);
  });
}
