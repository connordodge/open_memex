// WI #255 (A6, D11, D15, Spec #248 Req 47, 51, 52): the Mobile app's retry
// driver (`state/mobile/unsent_retry.dart`). One pass per trigger (a resume,
// which re-probes first; the connected answer of the banner Retry's
// re-probe; a successful revision poll tick through
// `revisionPollSucceededProvider`). A pass uploads the server's queued
// photos first (`uploadQueuedPhoto`, checked against the client-computed
// content address), then every vault's queued text through
// `EditorController.retryQueuedFor`: the open vault through its own access,
// another vault through its own `HostedVaultAccess`. Text that references
// `objects/<h2>/<sha>/` of a photo not uploaded yet waits for it. Desktop
// keeps its open-vault-only retry and its poll ticks never reach the driver.
//
// FakeVaultServers behind mobile_pump's router, the FakeClock for poll ticks,
// FakeAppLifecycle for resume; no network, no wall-clock waits. Invented
// values only: server "nas", vaults "notes" and "recipes".
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:open_memex_app/src/state/app_focus.dart';
import 'package:open_memex_app/src/db.dart' show Note;
import 'package:open_memex_app/src/editor/attachment_ref.dart'
    show parseAttachmentPath;
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/editor_controller.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/hosted_identity.dart';
import 'package:open_memex_app/src/state/mobile/unsent_retry.dart';
import 'package:open_memex_app/src/state/mobile/unsent_store.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/state/revision_poller.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/today_state.dart'
    show virtualTodayNote;
import 'package:open_memex_app/src/state/vault_access_state.dart';
import 'package:open_memex_app/src/state/vault_open_controller.dart';
import 'package:open_memex_app/src/state/vault_open_hosted.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_client.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_vault_access.dart';
import 'package:open_memex_app/src/vault_access/local/local_vault_access.dart';
import 'package:open_memex_app/src/vault_access/vault_access.dart';

import '../../support/app_lifecycle_fakes.dart';
import '../../support/fake_clock.dart';
import '../../support/fake_vault_server.dart';
import '../../support/hosted_harness.dart';
import '../../support/mobile_editor_rig.dart' show wi261NoteJson;
import '../../support/mobile_pump.dart';
import '../../support/mobile_unsent_rig.dart' show wi254RefOf;
import '../../support/poll_fakes.dart';
import '../../support/wi255_content_address.dart';

/// The second vault on "nas".
const _recipes = 'recipes';
const _recipesRef = HostedVaultRef(fakeServerId, _recipes);

/// Notes the tests queue (invented ids).
const _notesNote = '01M6A6NOTE0000000000000A61';
const _recipesNote = '01M6A6RCPE0000000000000A62';
const _recipesSecond = '01M6A6RCP20000000000000A63';
const _recipesDaily = '01M6A6RDAY0000000000000A64';
const _recipesTopic = '01M6A6RTPC0000000000000A65';
const _pantryNote = '01M6A6PNTR0000000000000A66';

/// A second saved server, "pantry", and its one vault "pantry" (invented).
const _pantryId = 'srv-pantry';
const _pantryRef = HostedVaultRef(_pantryId, 'pantry');

HostedServerFixture _pantryServer({bool storeToken = true}) => mobileServer(
  id: _pantryId,
  name: 'pantry',
  url: 'http://100.101.102.104:7878',
  vaultName: 'pantry',
  storeToken: storeToken,
);

/// The vault-relative API path of [rest] in [vault].
String _api(String vault, String rest) => '/vaults/$vault/api/v1$rest';

/// A text that references [row]'s content address.
String _referencing(Wi255ContentRow row) =>
    '- [ ] Starter at 9am\n${row.markdown}\n';

/// A held answer: the request waits until [release].
class _Held {
  final Completer<void> _gate = Completer<void>();
  int calls = 0;

  void release() {
    if (!_gate.isCompleted) _gate.complete();
  }

  Future<http.Response> answer(
    http.Request request,
    http.Response Function() then,
  ) {
    calls++;
    return _gate.future.then((_) => then());
  }
}

/// The upload answer the real server gives for [row] stored as [name].
Map<String, Object?> _uploadJson(Wi255ContentRow row, {String? path}) => {
  'markdown': row.markdown,
  'path': path ?? row.path,
  'name': row.name,
  'size': row.bytes.length,
  'type': 'image/jpeg',
};

/// A note the editor opens: [text] on [version].
Note _note(String id, String text, {int version = 4}) => Note(
  id: id,
  title: 'Starter',
  contentMd: text,
  frontmatter: '{}',
  version: version,
  createdAt: 0,
  updatedAt: 0,
  tags: const [],
);

/// Makes `GET /api/v1/info` answer [body].
void _info(_Wi255Rig rig, Map<String, Object?> body) =>
    rig.server.route('GET', '/api/v1/info', json: body);

/// An info answer of API version [version] (the app speaks [kApiVersion]).
Map<String, Object?> _infoOf(int version) => {
  'api_version': version,
  'server_version': '0.9.0',
};

/// Makes the open vault's revision read succeed, so a poll tick succeeds.
void _serveRevision(_Wi255Rig rig, [String revision = 'rev-255-2']) =>
    rig.server.route(
      'GET',
      _api(mobileVaultName, '/revision'),
      json: {'revision': revision},
    );

/// Makes the upload of [row] answer a path that is not its content address.
void _routeMismatch(_Wi255Rig rig, Wi255ContentRow row) => rig.server.route(
  'POST',
  '${_api(mobileVaultName, '/attachments')}?name=${row.name}',
  json: _uploadJson(row, path: 'objects/00/${'0' * 64}/${row.name}'),
);

/// Makes the upload of [row] answer its content address.
void _routeMatch(_Wi255Rig rig, Wi255ContentRow row) => rig.server.route(
  'POST',
  '${_api(mobileVaultName, '/attachments')}?name=${row.name}',
  json: _uploadJson(row),
);

/// The JSON body's `content_md` of [r].
String _bodyOf(http.Request r) =>
    (jsonDecode(r.body) as Map<String, Object?>)['content_md']! as String;

class _Wi255Rig {
  _Wi255Rig(this.mobile, this.nas);

  final MobileRig mobile;
  final HostedServerFixture nas;

  FakeVaultServer get server => nas.server;
  ProviderContainer get c => mobile.container;
  FakeClock get clock => mobile.clock;
  PendingSaveQueue get queue => c.read(pendingSaveQueueProvider.notifier);
  UnsentRetry get driver => c.read(unsentRetryProvider);
  FakeAppLifecycle get lifecycle => mobile.lifecycle;
  EditorController get editor => c.read(editorControllerProvider.notifier);
  List<http.Request> get requests => server.requests;

  /// Lets requests, store writes and their follow-ups land.
  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await pumpEventQueue();
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// The saves (`PATCH /notes/<noteId>`) of [noteId] in [vault].
  List<http.Request> patches(String vault, String noteId) => [
    for (final r in requests)
      if (r.method == 'PATCH' && r.url.path == _api(vault, '/notes/$noteId')) r,
  ];

  /// Every save the server saw.
  List<http.Request> get allPatches => [
    for (final r in requests)
      if (r.method == 'PATCH') r,
  ];

  /// Every upload (`POST /attachments`) the server saw.
  List<http.Request> get uploads => [
    for (final r in requests)
      if (r.method == 'POST' && r.url.path.endsWith('/api/v1/attachments')) r,
  ];

  /// Every probe (`GET /api/v1/info`) the server saw.
  List<http.Request> get probes => [
    for (final r in requests)
      if (r.method == 'GET' && r.url.path == '/api/v1/info') r,
  ];

  int indexOfFirst(bool Function(http.Request r) test) =>
      requests.indexWhere(test);

  int indexOfLast(bool Function(http.Request r) test) =>
      requests.lastIndexWhere(test);

  /// Queues [text] for [noteId] in [vault] on [baseVersion].
  void put(
    HostedVaultRef vault,
    String noteId,
    String text, {
    int? baseVersion = 4,
    String? baseText,
    String title = 'Starter',
  }) => queue.put(
    vault: vault,
    noteId: noteId,
    title: title,
    text: text,
    baseVersion: baseVersion,
    baseText: baseText,
    now: clock.now(),
    serverName: fakeServerName,
  );

  /// Queues [row] as a photo of [vault].
  Future<UnsentPhoto> putPhoto(
    Wi255ContentRow row, {
    HostedVaultRef vault = mobileHomeRef,
  }) => queue.putPhoto(
    vault: vault,
    name: row.name,
    sha256: row.sha256,
    bytes: row.bytes,
  );

  /// The app goes to the background and comes back.
  Future<void> pauseAndResume() async {
    lifecycle.pause();
    await settle();
    lifecycle.resume();
    await settle();
  }

  QueuedSave? entry(HostedVaultRef vault, String noteId) =>
      queue.entryFor(vault, noteId);
}

/// A mobile container with "nas" saved and "notes" open on it (online, or
/// [offline]: launch's open failed unreachable and the offline open ran).
/// "recipes" is served too; both vaults serve the attachment routes. The
/// editor and the retry driver are alive.
Future<_Wi255Rig> _rig({
  bool offline = false,
  List<HostedServerFixture> extra = const [],
  UnsentStore? store,
}) async {
  final nas = mobileServer();
  nas
    ..serveVault(_recipes)
    ..server.serveAttachments(mobileVaultName)
    ..server.serveAttachments(_recipes);
  final mobile = await mobileContainer(
    servers: [nas, ...extra],
    recents: const [mobileHomeRef],
    lastVault: mobileHomeRef,
    clock: FakeClock(DateTime(2026, 11, 30, 9)),
    // An in-memory store answers in microtasks: a test that waits a fixed
    // number of turns for a pass never races file IO.
    overrides: [
      if (store != null) unsentStoreProvider.overrideWithValue(store),
    ],
  );
  final rig = _Wi255Rig(mobile, nas);
  final c = mobile.container;
  // Registered after the container's own teardown, so it runs first: every
  // store write lands before the temp dir goes.
  addTearDown(() async {
    try {
      await rig.queue.flush().timeout(const Duration(seconds: 5));
    } on Object {
      // Nothing to wait on.
    }
  });
  c.listen(tabsProvider, (_, _) {});
  c.listen(editorControllerProvider, (_, _) {});
  if (offline) {
    nas.server.failure = FakeServerFailure.refused;
    final first = await c
        .read(vaultOpenControllerProvider)
        .openVault(mobileHomeRef);
    expect(first, isA<HostedServerUnreachable>());
    final outcome = await openHostedVaultOffline(wi254RefOf(c), mobileHomeRef);
    expect(outcome, isA<VaultOpened>());
  } else {
    final outcome = await c
        .read(vaultOpenControllerProvider)
        .openVault(mobileHomeRef);
    expect(outcome, isA<VaultOpened>());
  }
  c.listen(unsentRetryProvider, (_, _) {});
  await rig.settle();
  return rig;
}

void main() {
  group('AC4 call counts', () {
    test(
      'a resume runs one pass that sends a queued entry of another vault once',
      () async {
        final rig = await _rig();
        rig.nas.serveSave(_recipes, _recipesNote, version: 5);
        rig.put(_recipesRef, _recipesNote, 'Rye starter 50 g\n');
        final before = rig.driver.passCount;

        await rig.pauseAndResume();

        expect(rig.driver.passCount - before, 1);
        expect(rig.patches(_recipes, _recipesNote), hasLength(1));
        expect(rig.entry(_recipesRef, _recipesNote), isNull);
      },
    );

    test(
      'a successful poll tick runs one pass and a failed tick runs none',
      () async {
        final rig = await _rig();
        rig.c.listen(revisionPollerProvider, (_, _) {});
        await rig.settle();
        rig.nas.serveSave(_recipes, _recipesNote, version: 5);
        final revision = _api(mobileVaultName, '/revision');
        rig.server.route(
          'GET',
          revision,
          status: 500,
          json: {
            'error': {'code': 'internal', 'message': 'disk busy'},
          },
        );
        rig.put(_recipesRef, _recipesNote, 'Rye starter 50 g\n');
        final before = rig.driver.passCount;

        rig.clock.advance(const Duration(seconds: 2));
        await rig.settle();

        expect(rig.driver.passCount, before, reason: 'a failed tick: no pass');
        expect(rig.patches(_recipes, _recipesNote), isEmpty);

        rig.server.route('GET', revision, json: {'revision': 'rev-255-2'});
        rig.clock.advance(const Duration(seconds: 2));
        await rig.settle();

        expect(rig.driver.passCount - before, 1);
        expect(rig.patches(_recipes, _recipesNote), hasLength(1));
        expect(rig.entry(_recipesRef, _recipesNote), isNull);
      },
    );

    test('a trigger during a pass sends no entry or photo twice', () async {
      final rig = await _rig(store: InMemoryUnsentStore());
      rig.nas.serveSave(_recipes, _recipesNote, version: 5);
      final photo = await rig.putPhoto(wi255Photo);
      rig.put(_recipesRef, _recipesNote, 'Rye starter 50 g\n');
      final held = _Held();
      rig.server.onRequest = (r) {
        if (r.method != 'POST' || !r.url.path.endsWith('/attachments')) {
          return null;
        }
        return held.answer(
          r,
          () => fakeJsonResponse(r, 200, _uploadJson(wi255Photo)),
        );
      };

      await rig.pauseAndResume();
      expect(rig.uploads, hasLength(1), reason: 'the first pass is uploading');
      // More triggers while the upload is in flight: another resume, the
      // banner Retry's re-probe, a poll tick.
      await rig.pauseAndResume();
      await rig.c
          .read(hostedClientForServerProvider(fakeServerId))!
          .probeServer();
      rig.c.listen(revisionPollerProvider, (_, _) {});
      rig.clock.advance(const Duration(seconds: 2));
      await rig.settle();
      held.release();
      await rig.settle();
      await rig.pauseAndResume();

      expect(rig.uploads, hasLength(1), reason: 'the photo went once');
      expect(rig.patches(_recipes, _recipesNote), hasLength(1));
      expect(
        rig.queue.photos.where((p) => p.bytesPath == photo.bytesPath),
        isEmpty,
      );
      expect(rig.entry(_recipesRef, _recipesNote), isNull);
    });

    test('a pass sends a waiting entry and never a held one', () async {
      final rig = await _rig();
      rig.nas
        ..serveSave(_recipes, _recipesNote, version: 5)
        ..serveSave(_recipes, _recipesSecond, version: 5);
      rig.put(_recipesRef, _recipesNote, 'Held text\n');
      rig.queue.hold(
        _recipesRef,
        _recipesNote,
        SaveStatus.conflict,
        'version conflict: expected 4, current 6',
      );
      rig.put(_recipesRef, _recipesSecond, 'Waiting text\n');

      await rig.driver.runPass(fakeServerId);
      await rig.settle();

      expect(rig.patches(_recipes, _recipesNote), isEmpty);
      expect(rig.patches(_recipes, _recipesSecond), hasLength(1));
      expect(
        rig.entry(_recipesRef, _recipesNote)?.heldStatus,
        SaveStatus.conflict,
      );
      expect(rig.entry(_recipesRef, _recipesSecond), isNull);
    });

    test('the revision poller calls revisionPollSucceededProvider once per successful read and never for a failed one', () async {
      const vault = HostedVaultRef('srv-255', 'notes');
      final reader = ScriptedRevisionReader();
      final calls = <VaultRef>[];
      final clock = FakeClock(DateTime(2026, 11, 30, 9));
      final c = ProviderContainer(
        overrides: [
          clockProvider.overrideWithValue(clock),
          appFocusProvider.overrideWith(() => FakeAppFocus(true)),
          currentVaultProvider.overrideWith((_) => vault),
          revisionReaderProvider.overrideWithValue(reader.read),
          revisionPollSucceededProvider.overrideWithValue(calls.add),
          vaultDbProvider.overrideWithValue(null),
          memexCliProvider.overrideWithValue(null),
        ],
      );
      addTearDown(c.dispose);
      c.listen(revisionPollerProvider, (_, _) {});
      await pumpEventQueue();
      expect(calls, [vault], reason: 'the baseline read succeeded');

      clock.advance(const Duration(seconds: 2));
      await pumpEventQueue();
      expect(calls, [vault, vault]);

      reader.error = Exception('connection refused');
      clock.advance(const Duration(seconds: 2));
      await pumpEventQueue();
      expect(calls, hasLength(2), reason: 'a failed read: no call');

      reader.error = null;
      reader.revision = 'rev-255-3';
      clock.advance(const Duration(seconds: 2));
      await pumpEventQueue();
      expect(calls, hasLength(3));
      expect(reader.reads, 4);
    });

    test('a read that lands after the poller is disposed makes no revisionPollSucceededProvider call', () async {
      const vault = HostedVaultRef('srv-255', 'notes');
      final reader = ScriptedRevisionReader();
      final calls = <VaultRef>[];
      final clock = FakeClock(DateTime(2026, 11, 30, 9));
      final c = ProviderContainer(
        overrides: [
          clockProvider.overrideWithValue(clock),
          appFocusProvider.overrideWith(() => FakeAppFocus(true)),
          currentVaultProvider.overrideWith((_) => vault),
          revisionReaderProvider.overrideWithValue(reader.read),
          revisionPollSucceededProvider.overrideWithValue(calls.add),
          vaultDbProvider.overrideWithValue(null),
          memexCliProvider.overrideWithValue(null),
        ],
      );
      addTearDown(c.dispose);
      final sub = c.listen(revisionPollerProvider, (_, _) {});
      await pumpEventQueue();
      expect(calls, [vault], reason: 'the baseline read succeeded');
      reader.gated = true;
      clock.advance(const Duration(seconds: 2));
      await pumpEventQueue();
      expect(reader.pending, 1, reason: 'a read is in flight');

      sub.close();
      await pumpEventQueue();
      reader.release('rev-255-late');
      await pumpEventQueue();

      expect(calls, [vault], reason: 'the late read made no second call');
    });

    test('a desktop poll tick never reaches the retry driver and never sends another vault entry', () async {
      final nas = mobileServer()..serveVault(_recipes);
      nas.serveSave(_recipes, _recipesNote, version: 5);
      final h = await hostedContainer(
        servers: [nas],
        recents: const [mobileHomeRef],
        lastVault: mobileHomeRef,
        clock: FakeClock(DateTime(2026, 11, 30, 9)),
      );
      h.container.listen(editorControllerProvider, (_, _) {});
      expect(await h.controller.openVault(mobileHomeRef), isA<VaultOpened>());
      h.container.listen(revisionPollerProvider, (_, _) {});
      await pumpEventQueue();
      h
          .read(pendingSaveQueueProvider.notifier)
          .put(
            vault: _recipesRef,
            noteId: _recipesNote,
            title: 'Starter',
            text: 'Rye starter 50 g\n',
            baseVersion: 4,
            now: h.clock.now(),
            serverName: fakeServerName,
          );

      for (var i = 0; i < 3; i++) {
        h.clock.advance(const Duration(seconds: 2));
        await pumpEventQueue();
      }

      expect(
        h.container.exists(unsentRetryProvider),
        isFalse,
        reason: 'the default revisionPollSucceededProvider does nothing',
      );
      expect(nas.server.requests.where((r) => r.method == 'PATCH'), isEmpty);
      expect(
        nas.server.requests.where(
          (r) => r.url.path == _api(mobileVaultName, '/revision'),
        ),
        hasLength(greaterThanOrEqualTo(3)),
        reason: 'the ticks did read',
      );
    });
  });

  group('AC5 resume re-probes', () {
    test('resume after an offline open re-probes and runs one pass only once the server answers connected', () async {
      final rig = await _rig(offline: true);
      final offlineAccess = rig.c.read(vaultAccessProvider);
      expect(offlineAccess, isA<HostedVaultAccess>());
      rig.nas.serveSave(mobileVaultName, _notesNote, version: 5);
      rig.put(mobileHomeRef, _notesNote, 'Offline line\n');
      final probesBefore = rig.probes.length;
      final before = rig.driver.passCount;

      await rig.pauseAndResume();

      expect(rig.probes.length, probesBefore + 1, reason: 'resume re-probes');
      expect(rig.driver.passCount, before, reason: 'still unreachable');
      expect(rig.allPatches, isEmpty);
      expect(
        rig.c.read(hostedConnectionStatusProvider(fakeServerId)),
        HostedConnectionStatus.unreachable,
      );

      rig.server.failure = null;
      await rig.pauseAndResume();

      expect(rig.driver.passCount - before, 1);
      expect(rig.patches(mobileVaultName, _notesNote), hasLength(1));
      final probe = rig.indexOfLast((r) => r.url.path == '/api/v1/info');
      final save = rig.indexOfFirst((r) => r.method == 'PATCH');
      expect(probe, lessThan(save), reason: 'the re-probe comes first');
      expect(
        rig.c.read(hostedConnectionStatusProvider(fakeServerId)),
        HostedConnectionStatus.connected,
      );
      expect(rig.c.read(currentVaultProvider), mobileHomeRef);
      expect(
        identical(rig.c.read(vaultAccessProvider), offlineAccess),
        isTrue,
        reason: 'the offline open completed with the same access',
      );
      expect(rig.entry(mobileHomeRef, _notesNote), isNull);
    });

    test(
      'resume while the server answers re-probes before its one pass',
      () async {
        final rig = await _rig();
        rig.nas.serveSave(_recipes, _recipesNote, version: 5);
        rig.put(_recipesRef, _recipesNote, 'Rye starter 50 g\n');
        final probesBefore = rig.probes.length;
        final before = rig.driver.passCount;

        await rig.pauseAndResume();

        expect(rig.probes.length, probesBefore + 1);
        expect(rig.driver.passCount - before, 1);
        final probe = rig.indexOfLast((r) => r.url.path == '/api/v1/info');
        final save = rig.indexOfFirst((r) => r.method == 'PATCH');
        expect(save, greaterThan(probe));
      },
    );

    test('a resume from inactive alone re-probes and runs one pass', () async {
      final rig = await _rig();
      rig.nas.serveSave(_recipes, _recipesNote, version: 5);
      rig.put(_recipesRef, _recipesNote, 'Rye starter 50 g\n');
      final before = rig.driver.passCount;

      rig.lifecycle.inactive();
      await rig.settle();
      rig.lifecycle.resume();
      await rig.settle();

      expect(rig.driver.passCount - before, 1);
      expect(rig.patches(_recipes, _recipesNote), hasLength(1));
    });
  });

  group('AC6 banner Retry', () {
    test(
      'the banner Retry re-probe answering connected runs one pass',
      () async {
        final rig = await _rig();
        final client = rig.c.read(hostedClientForServerProvider(fakeServerId))!;
        rig.server.failure = FakeServerFailure.refused;
        await client.probeServer();
        await rig.settle();
        expect(
          rig.c.read(hostedConnectionStatusProvider(fakeServerId)),
          HostedConnectionStatus.unreachable,
        );
        rig.nas.serveSave(_recipes, _recipesNote, version: 5);
        rig.put(_recipesRef, _recipesNote, 'Rye starter 50 g\n');
        final before = rig.driver.passCount;

        rig.server.failure = null;
        // What B1's banner Retry does (mobile_banner.dart).
        await rig.c
            .read(hostedClientForServerProvider(fakeServerId))!
            .probeServer();
        await rig.settle();

        expect(rig.driver.passCount - before, 1);
        expect(rig.patches(_recipes, _recipesNote), hasLength(1));
        expect(rig.entry(_recipesRef, _recipesNote), isNull);
      },
    );
  });

  group('AC7 another vault on the same server', () {
    test('with notes open a queued entry of recipes on the same server is sent through its own HostedVaultAccess', () async {
      final rig = await _rig();
      final openAccess = rig.c.read(vaultAccessProvider);
      rig.nas.serveSave(_recipes, _recipesNote, version: 5);
      rig.put(_recipesRef, _recipesNote, 'Rye starter 60 g\n', baseVersion: 4);

      await rig.driver.runPass(fakeServerId);
      await rig.settle();

      final sent = rig.patches(_recipes, _recipesNote);
      expect(sent, hasLength(1));
      expect(sent.single.url.path, startsWith('/vaults/$_recipes/api/v1/'));
      expect(sent.single.headers['authorization'], 'Bearer $fakeServerToken');
      final body = jsonDecode(sent.single.body) as Map<String, Object?>;
      expect(body['expected_version'], 4);
      expect(body['content_md'], 'Rye starter 60 g\n');
      expect(rig.patches(mobileVaultName, _recipesNote), isEmpty);
      expect(rig.c.read(currentVaultProvider), mobileHomeRef);
      expect(identical(rig.c.read(vaultAccessProvider), openAccess), isTrue);
      expect(rig.entry(_recipesRef, _recipesNote), isNull);
    });

    test(
      'retryQueuedFor sends a vault queue through the access it is given',
      () async {
        final rig = await _rig();
        rig.nas
          ..serveSave(_recipes, _recipesNote, version: 5)
          ..serveSave(_recipes, _recipesSecond, version: 8);
        rig.put(_recipesRef, _recipesNote, 'First\n');
        rig.put(_recipesRef, _recipesSecond, 'Second\n', baseVersion: 7);
        final client = rig.c.read(hostedSessionProvider)!.client;
        final VaultAccess recipes = HostedVaultAccess(
          client: client,
          vaultName: _recipes,
        );

        await rig.editor.retryQueuedFor(_recipesRef, recipes);
        await rig.settle();

        expect(rig.patches(_recipes, _recipesNote), hasLength(1));
        expect(rig.patches(_recipes, _recipesSecond), hasLength(1));
        expect(rig.c.read(pendingSaveQueueProvider), isEmpty);
      },
    );
  });

  group('AC8 desktop keeps its open-vault-only retry', () {
    test('on desktop a reconnect retries only the open vault queue', () async {
      final nas = mobileServer()..serveVault(_recipes);
      nas
        ..serveSave(mobileVaultName, _notesNote, version: 5)
        ..serveSave(_recipes, _recipesNote, version: 5);
      final h = await hostedContainer(
        servers: [nas],
        recents: const [mobileHomeRef],
        lastVault: mobileHomeRef,
        clock: FakeClock(DateTime(2026, 11, 30, 9)),
      );
      h.container
        ..listen(tabsProvider, (_, _) {})
        ..listen(editorControllerProvider, (_, _) {});
      expect(await h.controller.openVault(mobileHomeRef), isA<VaultOpened>());
      await pumpEventQueue();
      final queue = h.read(pendingSaveQueueProvider.notifier);
      for (final (vault, id) in [
        (mobileHomeRef, _notesNote),
        (_recipesRef, _recipesNote),
      ]) {
        queue.put(
          vault: vault,
          noteId: id,
          title: 'Starter',
          text: 'Queued on desktop\n',
          baseVersion: 4,
          now: h.clock.now(),
          serverName: fakeServerName,
        );
      }
      final status = h.read(
        hostedConnectionStatusProvider(fakeServerId).notifier,
      );

      status.state = HostedConnectionStatus.unreachable;
      status.state = HostedConnectionStatus.connected;
      for (var i = 0; i < 6; i++) {
        await pumpEventQueue();
      }

      List<http.Request> saves(String vault, String id) => [
        for (final r in nas.server.requests)
          if (r.method == 'PATCH' && r.url.path == _api(vault, '/notes/$id')) r,
      ];
      expect(saves(mobileVaultName, _notesNote), hasLength(1));
      expect(saves(_recipes, _recipesNote), isEmpty);
      expect(queue.entryFor(_recipesRef, _recipesNote), isNotNull);
    });
  });

  group('AC9 photos first', () {
    test('a pass uploads every queued photo before any text', () async {
      final rig = await _rig();
      rig.nas
        ..serveSave(mobileVaultName, _notesNote, version: 5)
        ..serveSave(_recipes, _recipesNote, version: 5);
      await rig.putPhoto(wi255Photo);
      await rig.putPhoto(wi255SecondPhoto, vault: _recipesRef);
      rig.put(mobileHomeRef, _notesNote, _referencing(wi255Photo));
      rig.put(_recipesRef, _recipesNote, 'Plain recipes text\n');

      await rig.driver.runPass(fakeServerId);
      await rig.settle();

      expect(rig.uploads, hasLength(2));
      expect(rig.allPatches, hasLength(2));
      final lastUpload = rig.indexOfLast(
        (r) => r.method == 'POST' && r.url.path.endsWith('/attachments'),
      );
      final firstSave = rig.indexOfFirst((r) => r.method == 'PATCH');
      expect(lastUpload, lessThan(firstSave));
      expect(rig.uploads.map((r) => r.url.path).toSet(), {
        _api(mobileVaultName, '/attachments'),
        _api(_recipes, '/attachments'),
      });
      expect(rig.queue.photos, isEmpty);
      expect(rig.c.read(pendingSaveQueueProvider), isEmpty);
    });

    test('a text entry referencing a photo not yet uploaded gets no send until its upload succeeds then goes in the same pass', () async {
      final rig = await _rig();
      rig.nas.serveSave(mobileVaultName, _notesNote, version: 5);
      await rig.putPhoto(wi255Photo);
      rig.put(mobileHomeRef, _notesNote, _referencing(wi255Photo));
      final held = _Held();
      rig.server.onRequest = (r) {
        if (r.method != 'POST' || !r.url.path.endsWith('/attachments')) {
          return null;
        }
        return held.answer(
          r,
          () => fakeJsonResponse(r, 200, _uploadJson(wi255Photo)),
        );
      };
      final passesBefore = rig.driver.passCount;

      final pass = rig.driver.runPass(fakeServerId);
      await rig.settle();
      expect(rig.patches(mobileVaultName, _notesNote), isEmpty);
      expect(rig.entry(mobileHomeRef, _notesNote), isNotNull);

      held.release();
      await pass;
      await rig.settle();

      expect(held.calls, 1);
      expect(rig.patches(mobileVaultName, _notesNote), hasLength(1));
      expect(rig.driver.passCount - passesBefore, 1, reason: 'the same pass');
      expect(rig.queue.photos, isEmpty);
      expect(rig.entry(mobileHomeRef, _notesNote), isNull);
    });

    test('a reconnect of the open vault never sends text that references a queued photo before its upload', () async {
      final rig = await _rig();
      rig.nas.serveSave(mobileVaultName, _notesNote, version: 5);
      await rig.putPhoto(wi255Photo);
      rig.put(mobileHomeRef, _notesNote, _referencing(wi255Photo));
      rig.server.onRequest = (r) {
        if (r.method != 'POST' || !r.url.path.endsWith('/attachments')) {
          return null;
        }
        // The upload never answers.
        return Completer<http.Response>().future;
      };
      final status = rig.c.read(
        hostedConnectionStatusProvider(fakeServerId).notifier,
      );

      status.state = HostedConnectionStatus.unreachable;
      await rig.settle();
      status.state = HostedConnectionStatus.connected;
      await rig.settle();
      await rig.driver
          .runPass(fakeServerId)
          .timeout(const Duration(milliseconds: 1), onTimeout: () {});
      await rig.settle();

      expect(rig.patches(mobileVaultName, _notesNote), isEmpty);
      expect(rig.entry(mobileHomeRef, _notesNote), isNotNull);
      expect(rig.queue.photos, hasLength(1));
      expect(
        rig.c.read(unsentPhotoStateProvider(rig.queue.photos.single.bytesPath)),
        UnsentPhotoState.waiting,
      );
    });
  });

  group('AC10 uploadQueuedPhoto', () {
    test('uploadQueuedPhoto calls addBytes once and a matching path removes the record and the bytes file', () async {
      final rig = await _rig();
      final photo = await rig.putPhoto(wi255Photo);
      expect(File(photo.bytesPath).existsSync(), isTrue);
      final store = rig.c.read(unsentStoreProvider);

      final result = await rig.driver.uploadQueuedPhoto(
        photo,
        rig.c.read(vaultAccessProvider)!.attachments,
      );
      await rig.queue.flush();

      expect(result, PhotoUploadResult.uploaded);
      expect(rig.uploads, hasLength(1));
      final upload = rig.uploads.single;
      expect(upload.url.path, _api(mobileVaultName, '/attachments'));
      expect(upload.url.queryParameters['name'], wi255Photo.name);
      expect(upload.bodyBytes, wi255Photo.bytes);
      expect(rig.queue.photos, isEmpty);
      expect(File(photo.bytesPath).existsSync(), isFalse);
      expect((await store.load()).photos, isEmpty);
      expect(rig.c.read(unsentPhotoStateProvider(photo.bytesPath)), isNull);
      expect(
        rig.server.storedAttachment(mobileVaultName, wi255Photo.path),
        wi255Photo.bytes,
      );
    });

    test('a mismatched upload path holds the photo with a visible error keeps its bytes and holds back the text that references it', () async {
      final rig = await _rig();
      final wrong = 'objects/00/${'0' * 64}/${wi255Photo.name}';
      rig.server.route(
        'POST',
        '${_api(mobileVaultName, '/attachments')}?name=${wi255Photo.name}',
        json: _uploadJson(wi255Photo, path: wrong),
      );
      rig.nas.serveSave(mobileVaultName, _notesNote, version: 5);
      final photo = await rig.putPhoto(wi255Photo);
      rig.put(mobileHomeRef, _notesNote, _referencing(wi255Photo));
      final store = rig.c.read(unsentStoreProvider);

      final result = await rig.driver.uploadQueuedPhoto(
        photo,
        rig.c.read(vaultAccessProvider)!.attachments,
      );
      await rig.queue.flush();

      expect(result, PhotoUploadResult.held);
      expect(rig.uploads, hasLength(1));
      expect(rig.queue.photos.map((p) => p.bytesPath), [photo.bytesPath]);
      expect(File(photo.bytesPath).readAsBytesSync(), wi255Photo.bytes);
      expect((await store.load()).photos, hasLength(1));
      expect(
        rig.c.read(unsentPhotoStateProvider(photo.bytesPath)),
        UnsentPhotoState.held,
      );

      await rig.driver.runPass(fakeServerId);
      await rig.settle();

      expect(rig.patches(mobileVaultName, _notesNote), isEmpty);
      expect(rig.entry(mobileHomeRef, _notesNote), isNotNull);
      expect(File(photo.bytesPath).existsSync(), isTrue);
      expect(
        rig.c.read(unsentPhotoStateProvider(photo.bytesPath)),
        UnsentPhotoState.held,
      );
    });

    test('a queued photo reads waiting until its upload and an unreachable upload leaves it waiting', () async {
      final rig = await _rig();
      final photo = await rig.putPhoto(wi255Photo);
      expect(
        rig.c.read(unsentPhotoStateProvider(photo.bytesPath)),
        UnsentPhotoState.waiting,
      );
      rig.server.failure = FakeServerFailure.refused;

      final result = await rig.driver.uploadQueuedPhoto(
        photo,
        rig.c.read(vaultAccessProvider)!.attachments,
      );
      await rig.queue.flush();

      expect(result, PhotoUploadResult.waiting);
      expect(rig.uploads, hasLength(1));
      expect(rig.queue.photos, hasLength(1));
      expect(File(photo.bytesPath).existsSync(), isTrue);
      expect(
        rig.c.read(unsentPhotoStateProvider(photo.bytesPath)),
        UnsentPhotoState.waiting,
      );
      expect(rig.c.read(unsentPhotoStateProvider('no/such/photo.jpg')), isNull);
    });
  });

  group('AC11 older servers', () {
    test('a server without attachment routes keeps the photo queued and held and sends no text that references it', () async {
      final rig = await _rig();
      rig.server.attachmentRoutesMissing = true;
      rig.nas
        ..serveSave(mobileVaultName, _notesNote, version: 5)
        ..serveSave(_recipes, _recipesNote, version: 5);
      final photo = await rig.putPhoto(wi255Photo);
      rig.put(mobileHomeRef, _notesNote, _referencing(wi255Photo));
      rig.put(_recipesRef, _recipesNote, 'Plain recipes text\n');

      await rig.driver.runPass(fakeServerId);
      await rig.settle();
      await rig.queue.flush();

      expect(rig.uploads, isNotEmpty, reason: 'the upload was tried');
      expect(rig.queue.photos.map((p) => p.bytesPath), [photo.bytesPath]);
      expect(File(photo.bytesPath).readAsBytesSync(), wi255Photo.bytes);
      expect(
        rig.c.read(unsentPhotoStateProvider(photo.bytesPath)),
        UnsentPhotoState.held,
      );
      expect(rig.patches(mobileVaultName, _notesNote), isEmpty);
      expect(rig.entry(mobileHomeRef, _notesNote), isNotNull);
      expect(
        rig.patches(_recipes, _recipesNote),
        hasLength(1),
        reason: 'text that references no photo still goes',
      );
    });

    test('an apiMismatch probe on resume keeps the photo queued and held and sends nothing', () async {
      final rig = await _rig();
      rig.nas.serveSave(mobileVaultName, _notesNote, version: 5);
      final photo = await rig.putPhoto(wi255Photo);
      rig.put(mobileHomeRef, _notesNote, _referencing(wi255Photo));
      rig.server.route(
        'GET',
        '/api/v1/info',
        json: {'api_version': kApiVersion + 1, 'server_version': '0.9.0'},
      );
      final probesBefore = rig.probes.length;

      await rig.pauseAndResume();
      await rig.queue.flush();

      expect(rig.probes.length, greaterThan(probesBefore));
      expect(
        rig.c.read(hostedConnectionStatusProvider(fakeServerId)),
        HostedConnectionStatus.incompatible,
      );
      expect(rig.uploads, isEmpty);
      expect(rig.allPatches, isEmpty);
      expect(rig.queue.photos.map((p) => p.bytesPath), [photo.bytesPath]);
      expect(File(photo.bytesPath).existsSync(), isTrue);
      expect(rig.entry(mobileHomeRef, _notesNote), isNotNull);
      expect(
        rig.c.read(unsentPhotoStateProvider(photo.bytesPath)),
        UnsentPhotoState.held,
      );
    });
  });

  group('AC12 retried text uses the version check', () {
    test('a retried daily entry of another vault that meets version_conflict merges the agent block in', () async {
      final rig = await _rig();
      const typed = '- [ ] Feed the starter\n';
      const agent = 'Agent note: proof the dough overnight.';
      rig.server
        ..route(
          'GET',
          _api(_recipes, '/notes/$_recipesDaily'),
          json: wi261NoteJson(
            id: _recipesDaily,
            title: '2026-11-30',
            body: '$agent\n',
            role: 'daily',
            version: 2,
          ),
        )
        ..route(
          'GET',
          _api(_recipes, '/notes/$_recipesDaily/blocks'),
          json: {
            'blocks': [
              {
                'block_id': 'ag255a',
                'created_at': 1795000000000,
                'created_version': 2,
                'end_byte': agent.length,
                'ord': 0,
                'source': 'agent',
                'start_byte': 0,
                'text': agent,
              },
            ],
          },
        );
      var saves = 0;
      rig.server.onRequest = (r) {
        if (r.method != 'PATCH' ||
            r.url.path != _api(_recipes, '/notes/$_recipesDaily')) {
          return null;
        }
        saves++;
        if (saves == 1) {
          return Future.value(
            fakeJsonResponse(r, 409, {
              'error': {
                'code': 'version_conflict',
                'current': 2,
                'expected': 1,
                'message': 'version conflict: expected 1, current 2',
              },
            }),
          );
        }
        return Future.value(
          fakeJsonResponse(r, 200, {
            'note_id': _recipesDaily,
            'version': 3,
            'updated_at': 1795000000000,
          }),
        );
      };
      rig.put(
        _recipesRef,
        _recipesDaily,
        typed,
        baseVersion: 1,
        title: '2026-11-30',
      );

      await rig.driver.runPass(fakeServerId);
      await rig.settle();

      final sent = rig.patches(_recipes, _recipesDaily);
      expect(sent, hasLength(2));
      final merged = jsonDecode(sent.last.body) as Map<String, Object?>;
      expect(merged['expected_version'], 2);
      final body = merged['content_md']! as String;
      expect(body, contains('Feed the starter'));
      expect(body, contains(agent));
      expect(rig.entry(_recipesRef, _recipesDaily), isNull);
    });

    test('a retried non-daily entry of another vault whose line the server changed too is held as a conflict', () async {
      final rig = await _rig();
      rig.server
        ..route(
          'GET',
          _api(_recipes, '/notes/$_recipesTopic'),
          json: wi261NoteJson(
            id: _recipesTopic,
            title: 'Rye starter',
            body: 'Starter: 40 g rye\n',
            role: 'topic',
            version: 4,
          ),
        )
        ..route(
          'PATCH',
          _api(_recipes, '/notes/$_recipesTopic'),
          status: 409,
          json: {
            'error': {
              'code': 'version_conflict',
              'current': 4,
              'expected': 3,
              'message': 'version conflict: expected 3, current 4',
            },
          },
        );
      rig.put(
        _recipesRef,
        _recipesTopic,
        'Starter: 60 g rye\n',
        baseVersion: 3,
        baseText: 'Starter: 50 g rye\n',
        title: 'Rye starter',
      );

      await rig.driver.runPass(fakeServerId);
      await rig.settle();

      expect(rig.patches(_recipes, _recipesTopic), hasLength(1));
      final held = rig.entry(_recipesRef, _recipesTopic);
      expect(held, isNotNull);
      expect(held!.heldStatus, SaveStatus.conflict);
      expect(held.save.text, 'Starter: 60 g rye\n');
    });
  });
  // Verify-round pins (#255): contracts the driver documents that no test
  // above pins.
  group('AC4 triggers and dedupe, pinned', () {
    test('a resume re-probes and sends the queue of another saved server through its stored token', () async {
      final pantry = _pantryServer()
        ..serveSave('pantry', _pantryNote, version: 5);
      final rig = await _rig(extra: [pantry]);
      rig.queue.put(
        vault: _pantryRef,
        noteId: _pantryNote,
        title: 'Pantry',
        text: 'Flour 2 kg\n',
        baseVersion: 4,
        now: rig.clock.now(),
        serverName: 'pantry',
      );

      await rig.pauseAndResume();

      final saves = [
        for (final r in pantry.server.requests)
          if (r.method == 'PATCH') r,
      ];
      expect(saves, hasLength(1));
      expect(saves.single.url.path, '/vaults/pantry/api/v1/notes/$_pantryNote');
      expect(saves.single.headers['authorization'], 'Bearer $fakeServerToken');
      expect(
        pantry.server.requests.where((r) => r.url.path == '/api/v1/info'),
        hasLength(1),
        reason: 'the resume re-probed the other server',
      );
      expect(rig.entry(_pantryRef, _pantryNote), isNull);
    });

    test('a resume with only a photo queued for another saved server still uploads the photo', () async {
      final pantry = _pantryServer()..server.serveAttachments('pantry');
      final rig = await _rig(extra: [pantry], store: InMemoryUnsentStore());
      await rig.queue.putPhoto(
        vault: _pantryRef,
        name: wi255Photo.name,
        sha256: wi255Photo.sha256,
        bytes: wi255Photo.bytes,
      );

      await rig.pauseAndResume();

      expect(
        pantry.server.requests.where(
          (r) => r.method == 'POST' && r.url.path.endsWith('/attachments'),
        ),
        hasLength(1),
      );
      expect(rig.queue.photos, isEmpty);
    });

    test('a resume with no stored token for another saved server sends nothing to it and keeps its queue', () async {
      final pantry = _pantryServer(storeToken: false)
        ..serveSave('pantry', _pantryNote, version: 5);
      final rig = await _rig(extra: [pantry]);
      rig.queue.put(
        vault: _pantryRef,
        noteId: _pantryNote,
        title: 'Pantry',
        text: 'Flour 2 kg\n',
        baseVersion: 4,
        now: rig.clock.now(),
        serverName: 'pantry',
      );

      await rig.pauseAndResume();

      expect(pantry.server.requests, isEmpty);
      expect(rig.entry(_pantryRef, _pantryNote), isNotNull);
      expect(rig.entry(_pantryRef, _pantryNote)?.heldStatus, isNull);
    });

    test('a second resume and a poll tick while the re-probe is in flight leave the one pass to the resume', () async {
      final rig = await _rig();
      rig.nas.serveSave(_recipes, _recipesNote, version: 5);
      rig.c.listen(revisionPollerProvider, (_, _) {});
      await rig.settle();
      rig.put(_recipesRef, _recipesNote, 'Rye starter 50 g\n');
      final probe = _Held();
      rig.server.onRequest = (r) {
        if (r.method != 'GET' || r.url.path != '/api/v1/info') return null;
        return probe.answer(
          r,
          () => fakeJsonResponse(r, 200, {
            'api_version': kApiVersion,
            'server_version': '0.9.0',
          }),
        );
      };
      final before = rig.driver.passCount;

      await rig.pauseAndResume();
      await rig.pauseAndResume();
      rig.clock.advance(const Duration(seconds: 2));
      await rig.settle();

      expect(probe.calls, 1, reason: 'one re-probe in flight, not two');
      expect(rig.driver.passCount, before, reason: 'no pass before the answer');
      expect(rig.allPatches, isEmpty);

      probe.release();
      await rig.settle();

      expect(rig.driver.passCount - before, 1);
      expect(rig.patches(_recipes, _recipesNote), hasLength(1));
    });

    test('a pass stops uploading and sends no text once an upload finds the server unreachable', () async {
      final rig = await _rig();
      rig.nas.serveSave(_recipes, _recipesNote, version: 5);
      await rig.putPhoto(wi255Photo);
      await rig.putPhoto(wi255SecondPhoto);
      rig.put(_recipesRef, _recipesNote, 'Plain recipes text\n');
      rig.server.failure = FakeServerFailure.refused;

      await rig.driver.runPass(fakeServerId);
      await rig.settle();

      expect(rig.uploads, hasLength(1), reason: 'the second photo waits');
      expect(rig.allPatches, isEmpty, reason: 'no text this pass');
      expect(rig.queue.photos, hasLength(2));
      expect(rig.entry(_recipesRef, _recipesNote), isNotNull);
    });
  });

  group('AC10 uploadQueuedPhoto, pinned', () {
    test(
      'two calls for one photo while its upload is in flight upload it once',
      () async {
        final rig = await _rig();
        final photo = await rig.putPhoto(wi255Photo);
        final held = _Held();
        rig.server.onRequest = (r) {
          if (r.method != 'POST' || !r.url.path.endsWith('/attachments')) {
            return null;
          }
          return held.answer(
            r,
            () => fakeJsonResponse(r, 200, _uploadJson(wi255Photo)),
          );
        };
        final attachments = rig.c.read(vaultAccessProvider)!.attachments;

        final first = rig.driver.uploadQueuedPhoto(photo, attachments);
        final second = rig.driver.uploadQueuedPhoto(photo, attachments);
        await rig.settle();
        held.release();

        expect(await first, PhotoUploadResult.uploaded);
        expect(await second, PhotoUploadResult.uploaded);
        expect(held.calls, 1);
        expect(rig.uploads, hasLength(1));
        expect(rig.queue.photos, isEmpty);
      },
    );

    test('a failure that is not decisive leaves the photo waiting and a too large answer holds it', () async {
      final rig = await _rig();
      final photo = await rig.putPhoto(wi255Photo);
      final attachments = rig.c.read(vaultAccessProvider)!.attachments;
      final route =
          '${_api(mobileVaultName, '/attachments')}?name=${wi255Photo.name}';
      rig.server.route(
        'POST',
        route,
        status: 500,
        json: {
          'error': {'code': 'internal', 'message': 'disk busy'},
        },
      );

      final other = await rig.driver.uploadQueuedPhoto(photo, attachments);

      expect(other, PhotoUploadResult.waiting);
      expect(
        rig.c.read(unsentPhotoStateProvider(photo.bytesPath)),
        UnsentPhotoState.waiting,
      );
      expect(File(photo.bytesPath).existsSync(), isTrue);

      rig.server.route(
        'POST',
        route,
        status: 413,
        json: {
          'error': {
            'code': 'payload_too_large',
            'message': 'Too large for the vault.',
          },
        },
      );

      final tooLarge = await rig.driver.uploadQueuedPhoto(photo, attachments);

      expect(tooLarge, PhotoUploadResult.held);
      expect(
        rig.c.read(unsentPhotoStateProvider(photo.bytesPath)),
        UnsentPhotoState.held,
      );
      expect(File(photo.bytesPath).existsSync(), isTrue);
      expect(rig.queue.photos, hasLength(1));
    });

    test('a queued photo whose bytes file is gone is held and never uploaded and its record stays', () async {
      final rig = await _rig();
      final photo = await rig.putPhoto(wi255Photo);
      await rig.queue.flush();
      File(photo.bytesPath).deleteSync();

      final result = await rig.driver.uploadQueuedPhoto(
        photo,
        rig.c.read(vaultAccessProvider)!.attachments,
      );

      expect(result, PhotoUploadResult.held);
      expect(rig.uploads, isEmpty);
      expect(rig.queue.photos.map((p) => p.bytesPath), [photo.bytesPath]);
      expect(
        rig.c.read(unsentPhotoStateProvider(photo.bytesPath)),
        UnsentPhotoState.held,
      );
    });

    test(
      'a held photo that uploads once the server is fixed stops reading held',
      () async {
        final rig = await _rig();
        final route =
            '${_api(mobileVaultName, '/attachments')}?name=${wi255Photo.name}';
        rig.server.route(
          'POST',
          route,
          json: _uploadJson(
            wi255Photo,
            path: 'objects/00/${'0' * 64}/${wi255Photo.name}',
          ),
        );
        final photo = await rig.putPhoto(wi255Photo);
        final attachments = rig.c.read(vaultAccessProvider)!.attachments;
        expect(
          await rig.driver.uploadQueuedPhoto(photo, attachments),
          PhotoUploadResult.held,
        );
        expect(
          rig.c.read(unsentPhotoStateProvider(photo.bytesPath)),
          UnsentPhotoState.held,
        );

        rig.server.route('POST', route, json: _uploadJson(wi255Photo));
        expect(
          await rig.driver.uploadQueuedPhoto(photo, attachments),
          PhotoUploadResult.uploaded,
        );

        expect(rig.queue.photos, isEmpty);
        expect(rig.c.read(unsentPhotoStateProvider(photo.bytesPath)), isNull);
      },
    );
  });

  group('AC9 text that waits for a photo, pinned', () {
    test('text that references a photo queued for another vault is not held back for it', () async {
      final rig = await _rig();
      rig.nas.serveSave(_recipes, _recipesNote, version: 5);
      await rig.putPhoto(wi255Photo);
      rig.put(_recipesRef, _recipesNote, _referencing(wi255Photo));
      rig.put(mobileHomeRef, _notesNote, _referencing(wi255Photo));
      final client = rig.c.read(hostedSessionProvider)!.client;
      final VaultAccess recipes = HostedVaultAccess(
        client: client,
        vaultName: _recipes,
      );

      await rig.editor.retryQueuedFor(_recipesRef, recipes);
      await rig.settle();

      expect(rig.patches(_recipes, _recipesNote), hasLength(1));
      expect(rig.entry(_recipesRef, _recipesNote), isNull);

      await rig.editor.retryQueuedFor(
        mobileHomeRef,
        rig.c.read(vaultAccessProvider)!,
      );
      await rig.settle();

      expect(
        rig.patches(mobileVaultName, _notesNote),
        isEmpty,
        reason: 'the photo of this vault is not uploaded yet',
      );
      expect(rig.entry(mobileHomeRef, _notesNote), isNotNull);
    });

    test('a reconnect of the open vault creates its queued virtual Today exactly once', () async {
      final rig = await _rig();
      const date = '2026-11-30';
      const created = '01M6A6TODY0000000000000A67';
      final today = const VirtualTodayTab(date).id;
      const typed = 'Planted garlic\n';
      var creates = 0;
      rig.server.route(
        'GET',
        _api(mobileVaultName, '/notes/$created'),
        json: wi261NoteJson(
          id: created,
          title: date,
          body: typed,
          role: 'daily',
          version: 1,
        ),
      );
      rig.server.onRequest = (r) {
        if (r.method != 'POST' ||
            r.url.path != _api(mobileVaultName, '/notes')) {
          return null;
        }
        creates++;
        return Future.value(
          fakeJsonResponse(r, 200, {'note_id': created, 'version': 1}),
        );
      };
      // A queued, unsent Today of the open vault: the queue gives the
      // editor its draft for the date.
      rig.put(mobileHomeRef, today, typed, baseVersion: null, title: date);
      await rig.settle();
      expect(creates, 0, reason: 'putting it in the queue sends nothing');

      await rig.editor.retryQueuedFor(
        mobileHomeRef,
        rig.c.read(vaultAccessProvider)!,
      );
      await rig.settle();

      expect(creates, 1);
      expect(rig.entry(mobileHomeRef, today), isNull);
    });

    test('a virtual Today entry of another vault is never created through the open vault draft of the same date', () async {
      final rig = await _rig();
      const today = 'virtual-today:2026-11-30';
      rig.put(mobileHomeRef, today, 'Typed in notes\n', baseVersion: null);
      rig.put(_recipesRef, today, 'Typed in recipes\n', baseVersion: null);
      await rig.settle();
      final client = rig.c.read(hostedSessionProvider)!.client;
      final VaultAccess recipes = HostedVaultAccess(
        client: client,
        vaultName: _recipes,
      );
      final before = rig.requests.length;

      await rig.editor.retryQueuedFor(_recipesRef, recipes);
      await rig.settle();

      expect(
        rig.requests.length,
        before,
        reason: 'the create belongs to the open vault editor',
      );
      expect(rig.entry(_recipesRef, today), isNotNull);
    });

    test(
      'a vault queue is not sent through an access that cannot write',
      () async {
        final rig = await _rig();
        rig.nas.serveSave(_recipes, _recipesNote, version: 5);
        rig.put(_recipesRef, _recipesNote, 'Rye starter 50 g\n');
        final VaultAccess readOnly = LocalVaultAccess(vaultPath: '/v-no-cli');
        expect(readOnly.canWrite, isFalse);

        await rig.editor.retryQueuedFor(_recipesRef, readOnly);
        await rig.settle();

        final held = rig.entry(_recipesRef, _recipesNote);
        expect(held, isNotNull);
        expect(held!.heldStatus, isNull);
        expect(held.save.text, 'Rye starter 50 g\n');
        expect(rig.allPatches, isEmpty);
      },
    );
  });

  group('AC11 an apiMismatch server stays latched until a connected probe', () {
    /// An open vault whose server answers apiMismatch on a resume, with a
    /// photo and the text that references it queued; the resume ran.
    Future<(_Wi255Rig, UnsentPhoto)> latched() async {
      final rig = await _rig(store: InMemoryUnsentStore());
      rig.nas
        ..serveSave(mobileVaultName, _notesNote, version: 5)
        ..serveSave(_recipes, _recipesNote, version: 5);
      final photo = await rig.putPhoto(wi255Photo);
      rig.put(mobileHomeRef, _notesNote, _referencing(wi255Photo));
      rig.put(_recipesRef, _recipesNote, 'Plain recipes text\n');
      _info(rig, _infoOf(kApiVersion + 1));
      await rig.pauseAndResume();
      expect(
        rig.c.read(hostedConnectionStatusProvider(fakeServerId)),
        HostedConnectionStatus.incompatible,
      );
      expect(rig.uploads, isEmpty);
      return (rig, photo);
    }

    test('a poll tick the server answers after an apiMismatch probe sends no upload and no save and the photo keeps reading held', () async {
      final (rig, photo) = await latched();
      _serveRevision(rig);
      rig.c.listen(revisionPollerProvider, (_, _) {});
      await rig.settle();

      rig.clock.advance(const Duration(seconds: 2));
      await rig.settle();

      expect(
        rig.c.read(hostedConnectionStatusProvider(fakeServerId)),
        HostedConnectionStatus.connected,
        reason: 'an ordinary answer records connected again',
      );
      expect(rig.uploads, isEmpty);
      expect(rig.allPatches, isEmpty);
      expect(rig.queue.photos.map((p) => p.bytesPath), [photo.bytesPath]);
      expect(rig.entry(mobileHomeRef, _notesNote), isNotNull);
      expect(
        rig.c.read(unsentPhotoStateProvider(photo.bytesPath)),
        UnsentPhotoState.held,
      );
    });

    test('a later resume whose probe answers connected clears the latch and uploads the photo before the text', () async {
      final (rig, photo) = await latched();
      _serveRevision(rig);
      rig.c.listen(revisionPollerProvider, (_, _) {});
      await rig.settle();
      rig.clock.advance(const Duration(seconds: 2));
      await rig.settle();
      _info(rig, _infoOf(kApiVersion));

      await rig.pauseAndResume();

      expect(rig.uploads, hasLength(1));
      expect(rig.patches(mobileVaultName, _notesNote), hasLength(1));
      final upload = rig.indexOfFirst(
        (r) => r.method == 'POST' && r.url.path.endsWith('/attachments'),
      );
      expect(upload, lessThan(rig.indexOfFirst((r) => r.method == 'PATCH')));
      expect(rig.queue.photos, isEmpty);
      expect(rig.c.read(unsentPhotoStateProvider(photo.bytesPath)), isNull);
    });

    test(
      'uploadQueuedPhoto on a latched server holds the photo and sends nothing',
      () async {
        final (rig, photo) = await latched();

        final result = await rig.driver.uploadQueuedPhoto(
          photo,
          rig.c.read(vaultAccessProvider)!.attachments,
        );

        expect(result, PhotoUploadResult.held);
        expect(rig.uploads, isEmpty);
        expect(rig.queue.photos, hasLength(1));
      },
    );

    test('an incompatible turn from another probe makes the driver probe once and latch an apiMismatch', () async {
      final rig = await _rig(store: InMemoryUnsentStore());
      rig.nas
        ..serveSave(mobileVaultName, _notesNote, version: 5)
        ..serveSave(_recipes, _recipesNote, version: 5);
      final photo = await rig.putPhoto(wi255Photo);
      rig.put(mobileHomeRef, _notesNote, _referencing(wi255Photo));
      rig.put(_recipesRef, _recipesNote, 'Plain recipes text\n');
      _info(rig, _infoOf(kApiVersion + 1));
      final before = rig.probes.length;

      // The banner Retry's probe, not a resume.
      await rig.c
          .read(hostedClientForServerProvider(fakeServerId))!
          .probeServer();
      await rig.settle();

      expect(
        rig.probes.length - before,
        2,
        reason: 'the banner and the driver',
      );
      _serveRevision(rig);
      rig.clock.advance(const Duration(seconds: 2));
      await rig.settle();

      expect(rig.uploads, isEmpty);
      expect(rig.allPatches, isEmpty);
      expect(
        rig.c.read(unsentPhotoStateProvider(photo.bytesPath)),
        UnsentPhotoState.held,
      );
    });

    test('a not-memex answer from another probe is probed once and not latched so the next answered poll tick sends', () async {
      final rig = await _rig(store: InMemoryUnsentStore());
      rig.nas.serveSave(mobileVaultName, _notesNote, version: 5);
      await rig.putPhoto(wi255Photo);
      rig.put(mobileHomeRef, _notesNote, _referencing(wi255Photo));
      _info(rig, {'hello': 'a captive portal'});
      final before = rig.probes.length;

      await rig.c
          .read(hostedClientForServerProvider(fakeServerId))!
          .probeServer();
      await rig.settle();

      expect(
        rig.probes.length - before,
        2,
        reason: 'the banner and the driver',
      );
      expect(
        rig.c.read(hostedConnectionStatusProvider(fakeServerId)),
        HostedConnectionStatus.incompatible,
      );
      expect(rig.uploads, isEmpty);

      _serveRevision(rig);
      rig.c.listen(revisionPollerProvider, (_, _) {});
      await rig.settle();
      rig.clock.advance(const Duration(seconds: 2));
      await rig.settle();

      expect(rig.uploads, hasLength(1));
      expect(rig.patches(mobileVaultName, _notesNote), hasLength(1));
      expect(rig.queue.photos, isEmpty);
    });
  });

  group('AC4 a held photo is not sent again by a poll tick', () {
    test('a held photo gets no upload from a bare pass or a poll tick and a resume retries it', () async {
      final rig = await _rig(store: InMemoryUnsentStore());
      rig.c.listen(revisionPollerProvider, (_, _) {});
      _serveRevision(rig);
      final photo = await rig.putPhoto(wi255Photo);
      _routeMismatch(rig, wi255Photo);

      await rig.driver.runPass(fakeServerId);
      expect(rig.uploads, hasLength(1));
      expect(
        rig.c.read(unsentPhotoStateProvider(photo.bytesPath)),
        UnsentPhotoState.held,
      );

      await rig.driver.runPass(fakeServerId);
      rig.clock.advance(const Duration(seconds: 2));
      await rig.settle();
      rig.clock.advance(const Duration(seconds: 2));
      await rig.settle();

      expect(rig.uploads, hasLength(1), reason: 'no send for a held photo');

      _routeMatch(rig, wi255Photo);
      await rig.pauseAndResume();

      expect(rig.uploads, hasLength(2), reason: 'a resume retries it');
      expect(rig.queue.photos, isEmpty);
      expect(rig.c.read(unsentPhotoStateProvider(photo.bytesPath)), isNull);
    });

    test(
      'a held photo is retried when the open server returns to connected',
      () async {
        final rig = await _rig(store: InMemoryUnsentStore());
        await rig.putPhoto(wi255Photo);
        _routeMismatch(rig, wi255Photo);
        await rig.driver.runPass(fakeServerId);
        expect(rig.uploads, hasLength(1));
        final status = rig.c.read(
          hostedConnectionStatusProvider(fakeServerId).notifier,
        );

        status.state = HostedConnectionStatus.unreachable;
        await rig.settle();
        status.state = HostedConnectionStatus.connected;
        await rig.settle();

        expect(rig.uploads, hasLength(2));
      },
    );
  });

  group('AC10 the upload check follows the referenced content address', () {
    test(
      'a photo name that needs percent encoding uploads and leaves the queue',
      () async {
        final rig = await _rig(store: InMemoryUnsentStore());
        final photo = await rig.putPhoto(wi255SecondPhoto);

        final result = await rig.driver.uploadQueuedPhoto(
          photo,
          rig.c.read(vaultAccessProvider)!.attachments,
        );

        expect(wi255SecondPhoto.name, contains(' '));
        expect(result, PhotoUploadResult.uploaded);
        expect(rig.uploads, hasLength(1));
        expect(rig.uploads.single.url.queryParameters['name'], photo.name);
        expect(rig.queue.photos, isEmpty);
      },
    );

    test('a photo the server stores under another name is held with its bytes kept', () async {
      final rig = await _rig(store: InMemoryUnsentStore());
      final photo = await rig.queue.putPhoto(
        vault: mobileHomeRef,
        name: ' padded.jpg',
        sha256: wi255Photo.sha256,
        bytes: wi255Photo.bytes,
      );
      final sha = wi255Photo.sha256;
      final stored = 'objects/${sha.substring(0, 2)}/$sha/padded.jpg';
      rig.server.onRequest = (r) {
        if (r.method != 'POST' || !r.url.path.endsWith('/attachments')) {
          return null;
        }
        // memex-core's stored-name rule trimmed the name.
        return Future.value(
          fakeJsonResponse(r, 200, {
            'markdown': '![padded.jpg]($stored)',
            'path': stored,
            'name': 'padded.jpg',
            'size': wi255Photo.bytes.length,
            'type': 'image/jpeg',
          }),
        );
      };

      final result = await rig.driver.uploadQueuedPhoto(
        photo,
        rig.c.read(vaultAccessProvider)!.attachments,
      );

      expect(result, PhotoUploadResult.held);
      expect(rig.uploads, hasLength(1));
      expect(rig.queue.photos.map((p) => p.bytesPath), [photo.bytesPath]);
      expect(
        await rig.c.read(unsentStoreProvider).readPhotoBytes(photo),
        wi255Photo.bytes,
      );
      expect(
        rig.c.read(unsentPhotoStateProvider(photo.bytesPath)),
        UnsentPhotoState.held,
      );
    });
  });

  group('AC10 the upload check parses the stored path', () {
    test('an answer path that is the raw name under the content address but not a valid attachment path holds the photo', () async {
      final rig = await _rig(store: InMemoryUnsentStore());
      // A name with a slash never parses back as one attachment name, so no
      // reference built from it can resolve: the raw string compare of the
      // answer path with objects/<h2>/<sha>/<name> would accept it.
      const name = 'plans/garden.jpg';
      final photo = await rig.queue.putPhoto(
        vault: mobileHomeRef,
        name: name,
        sha256: wi255Photo.sha256,
        bytes: wi255Photo.bytes,
      );
      final sha = wi255Photo.sha256;
      final echoed = 'objects/${sha.substring(0, 2)}/$sha/$name';
      expect(parseAttachmentPath(echoed), isNull);
      rig.server.onRequest = (r) {
        if (r.method != 'POST' || !r.url.path.endsWith('/attachments')) {
          return null;
        }
        return Future.value(
          fakeJsonResponse(r, 200, {
            'markdown': '![garden.jpg]($echoed)',
            'path': echoed,
            'name': name,
            'size': wi255Photo.bytes.length,
            'type': 'image/jpeg',
          }),
        );
      };

      final result = await rig.driver.uploadQueuedPhoto(
        photo,
        rig.c.read(vaultAccessProvider)!.attachments,
      );

      expect(result, PhotoUploadResult.held);
      expect(rig.uploads, hasLength(1));
      expect(rig.queue.photos.map((p) => p.bytesPath), [photo.bytesPath]);
      expect(
        rig.c.read(unsentPhotoStateProvider(photo.bytesPath)),
        UnsentPhotoState.held,
      );
    });
  });

  group('AC9 the editor own saves wait for a queued photo (Req 52)', () {
    test('typing in an open queued note whose text references a queued photo sends no save until the photo uploads', () async {
      final rig = await _rig(store: InMemoryUnsentStore());
      rig.nas.serveSave(mobileVaultName, _notesNote, version: 5);
      await rig.putPhoto(wi255Photo);
      rig.put(mobileHomeRef, _notesNote, 'Starter at 9am\n');
      rig.editor.loadNote(_note(_notesNote, 'Starter at 9am\n'));
      final typed = _referencing(wi255Photo);

      rig.editor.onContentChanged(typed);
      rig.clock.advance(const Duration(milliseconds: 500));
      await rig.settle();

      expect(rig.patches(mobileVaultName, _notesNote), isEmpty);
      expect(rig.entry(mobileHomeRef, _notesNote)?.save.text, typed);
      expect(rig.c.read(editorControllerProvider).status, SaveStatus.dirty);

      await rig.driver.runPass(fakeServerId);
      await rig.settle();

      expect(rig.uploads, hasLength(1));
      final saves = rig.patches(mobileVaultName, _notesNote);
      expect(saves, hasLength(1));
      expect(_bodyOf(saves.single), typed);
      expect(rig.entry(mobileHomeRef, _notesNote), isNull);
    });

    test('typing in a queued virtual Today whose text references a queued photo sends no create until the photo uploads', () async {
      final rig = await _rig(store: InMemoryUnsentStore());
      const date = '2026-11-30';
      final today = const VirtualTodayTab(date).id;
      await rig.putPhoto(wi255Photo);
      rig.put(
        mobileHomeRef,
        today,
        'Morning\n',
        baseVersion: null,
        title: date,
      );
      rig.editor.loadNote(virtualTodayNote(date));
      final typed = _referencing(wi255Photo);

      rig.editor.onContentChanged(typed);
      rig.clock.advance(const Duration(milliseconds: 500));
      await rig.settle();

      final creates = [
        for (final r in rig.requests)
          if (r.method == 'POST' &&
              r.url.path == _api(mobileVaultName, '/notes'))
            r,
      ];
      expect(creates, isEmpty);
      expect(rig.entry(mobileHomeRef, today)?.save.text, typed);
      expect(rig.c.read(editorControllerProvider).status, SaveStatus.dirty);
    });

    test('a deferred retry of the open note that meanwhile references a queued photo is not sent before the upload', () async {
      final rig = await _rig(store: InMemoryUnsentStore());
      final first = Completer<void>();
      var patches = 0;
      rig.server.onRequest = (r) {
        if (r.method == 'POST' && r.url.path.endsWith('/attachments')) {
          // The upload never answers.
          return Completer<http.Response>().future;
        }
        if (r.method != 'PATCH') return null;
        patches++;
        if (patches == 1) {
          // The older write stays in flight.
          return first.future.then(
            (_) => fakeJsonResponse(r, 200, {
              'note_id': _notesNote,
              'version': 5,
              'updated_at': 1792535790000,
            }),
          );
        }
        // The next write cannot reach the server: its text is queued.
        return Future<http.Response>.error(
          fakeTransportException(FakeServerFailure.refused, r.url)!,
        );
      };
      rig.editor.loadNote(_note(_notesNote, 'a\n'));
      rig.editor.onContentChanged('b\n');
      rig.clock.advance(const Duration(milliseconds: 500));
      await rig.settle();
      expect(rig.patches(mobileVaultName, _notesNote), hasLength(1));
      // The same note again (a new editor load): a second write goes beside
      // the first, and fails.
      rig.editor.loadNote(_note(_notesNote, 'a\n'));
      rig.editor.onContentChanged('c\n');
      rig.clock.advance(const Duration(milliseconds: 500));
      await rig.settle();
      expect(rig.patches(mobileVaultName, _notesNote), hasLength(2));
      expect(rig.entry(mobileHomeRef, _notesNote)?.save.text, 'c\n');

      // The server answers again: the retry waits for the older write.
      rig.c.read(hostedConnectionStatusProvider(fakeServerId).notifier).state =
          HostedConnectionStatus.connected;
      await rig.settle();
      expect(rig.patches(mobileVaultName, _notesNote), hasLength(2));

      // Meanwhile the entry's text came to reference a queued photo.
      await rig.putPhoto(wi255Photo);
      rig.queue.updateText(mobileHomeRef, _notesNote, _referencing(wi255Photo));
      first.complete();
      await rig.settle();

      expect(
        rig.patches(mobileVaultName, _notesNote),
        hasLength(2),
        reason: 'no third save before the photo is uploaded',
      );
      expect(
        rig.entry(mobileHomeRef, _notesNote)?.save.text,
        _referencing(wi255Photo),
      );
    });

    test(
      'a retry of another vault leaves the open note debounced save alone',
      () async {
        final rig = await _rig(store: InMemoryUnsentStore());
        rig.nas
          ..serveSave(mobileVaultName, _notesNote, version: 5)
          ..serveSave(_recipes, _notesNote, version: 5);
        rig.editor.loadNote(_note(_notesNote, 'a\n'));
        rig.editor.onContentChanged('b\n');
        // The same note id queued in another vault of the server.
        rig.put(_recipesRef, _notesNote, 'Rye starter 50 g\n');

        await rig.driver.runPass(fakeServerId);
        await rig.settle();
        expect(rig.patches(_recipes, _notesNote), hasLength(1));
        expect(rig.patches(mobileVaultName, _notesNote), isEmpty);

        rig.clock.advance(const Duration(milliseconds: 500));
        await rig.settle();

        final saves = rig.patches(mobileVaultName, _notesNote);
        expect(saves, hasLength(1), reason: 'the open note still saved');
        expect(_bodyOf(saves.single), 'b\n');
      },
    );
  });
}
