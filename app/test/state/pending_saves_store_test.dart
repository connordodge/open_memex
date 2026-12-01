// WI #254 (A5, D10, Spec #248 Req 47, 52, 16): `PendingSaveQueue` with a
// durable `UnsentStore`. With a store every state change is written through
// (serialized, atomic), `restore()` loads entries, write-ahead drafts and
// photos, `removeServer` drops one server's items, and
// `unsentCountsProvider` counts a server's edits and photos. With no store
// (desktop) nothing changes. "Kill" is a ProviderContainer rebuilt over the
// same store dir, never a dispose. The editor runs over HostedVaultDoubles
// (a FakeVaultDb "server") with a FakeClock for the 500 ms debounce.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/main.dart';
import 'package:open_memex_app/src/editor/segments.dart';
import 'package:open_memex_app/src/mobile/mobile_app.dart';
import 'package:open_memex_app/src/mobile/mobile_overrides.dart';
import 'package:open_memex_app/src/state/app_platform.dart';
import 'package:open_memex_app/src/state/app_support_dir.dart';
import 'package:open_memex_app/src/state/mobile/unsent_journal.dart';
import 'package:open_memex_app/src/state/mobile/unsent_store.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/today_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:path/path.dart' as p;

import '../support/daily_seed.dart';
import '../support/fake_memex_cli.dart';
import '../support/fake_vault_db.dart';
import '../support/fake_vault_server.dart';
import '../support/font_fetch_hold.dart';
import '../support/hosted_notes_fakes.dart';
import '../support/mobile_pump.dart';
import '../support/mobile_unsent_rig.dart';
import '../support/today_cli_fakes.dart';

const _nasId = 'nas-id';
const _home = HostedVaultRef(_nasId, 'home');
const _recipes = HostedVaultRef(_nasId, 'recipes');
const _studio = HostedVaultRef(wi254StudioId, 'work');

const _noteA = '01KA0000000000000000000254';
const _noteB = '01KB0000000000000000000254';
const _agentDailyId = '01J9AGENT000000000000000254';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

Uint8List _jpeg(int seed) => Uint8List.fromList([
  0xFF,
  0xD8,
  for (var i = 0; i < 48; i++) (seed * 17 + i) % 256,
  0xFF,
  0xD9,
]);

String _sha(int seed) => List.filled(32, 'c$seed').join().substring(0, 64);

/// Puts [text] for [noteId] in [vault] on [queue], at the rig start time.
void _put(
  PendingSaveQueue queue,
  HostedVaultRef vault,
  String noteId,
  String text, {
  int? baseVersion = 3,
}) => queue.put(
  vault: vault,
  noteId: noteId,
  title: 'Note $noteId',
  text: text,
  baseVersion: baseVersion,
  now: wi254Start,
  serverName: 'nas',
);

List<String> _ids(Iterable<QueuedSave> entries) => [
  for (final e in entries) e.save.noteId,
];

/// The code of lib/main.dart with comments removed.
String _mainSource() =>
    File(p.join('lib', 'main.dart'))
        .readAsStringSync()
        .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
        .replaceAll(RegExp(r'//[^\n]*'), '');

/// A topic note "Plan" holding three lines at version 3.
FakeVaultDb _threeLineVault() => FakeVaultDb.v5()
  ..seedNote(
    id: wi254PlanId,
    title: 'Plan',
    content: 'Alpha\nBravo\nCharlie\n',
    role: 'topic',
    version: 3,
  );

/// Number of daily notes titled [date] on the fake server.
int _dailyNotesFor(FakeVaultDb db, String date) => db.db.select(
  "SELECT id FROM notes WHERE title = ? AND frontmatter LIKE '%daily%'",
  [date],
).length;

int _count(String haystack, String needle) =>
    needle.allMatches(haystack).length;

void main() {
  holdFontFetches();

  group('AC1 desktop keeps the in memory queue', () {
    test('a queue with no store keeps its entries in memory and restore changes nothing', () async {
      final queue = PendingSaveQueue();
      addTearDown(queue.dispose);
      _put(queue, _home, _noteA, 'kept in memory');
      queue.hold(_home, _noteA, SaveStatus.conflict, 'held');

      await queue.restore();
      await queue.flush();

      expect(queue.store, isNull);
      expect(_ids(queue.state), [_noteA]);
      expect(queue.state.single.heldStatus, SaveStatus.conflict);
      expect(queue.photos, isEmpty);
    });

    test('the desktop root never reaches the unsent store and the mobile root writes every queue change to it', () async {
      final desktopStore = RecordingUnsentStore();
      final desktop = ProviderContainer(
        overrides: [
          ...appRootOverrides,
          appPlatformProvider.overrideWithValue(AppPlatform.desktop),
          unsentStoreProvider.overrideWithValue(desktopStore),
        ],
      );
      addTearDown(desktop.dispose);
      final tmp = UnsentTempDir.create();
      final mobileStore = RecordingUnsentStore();
      final mobile = ProviderContainer(
        overrides: [
          ...mobileRootOverrides,
          appPlatformProvider.overrideWithValue(AppPlatform.ios),
          appSupportDirProvider.overrideWithValue(tmp.dir.path),
          unsentStoreProvider.overrideWithValue(mobileStore),
        ],
      );
      addTearDown(mobile.dispose);

      for (final c in [desktop, mobile]) {
        final queue = c.read(pendingSaveQueueProvider.notifier);
        _put(queue, _home, _noteA, 'typed offline');
        queue.hold(_home, _noteA, SaveStatus.conflict, 'held');
        queue.remove(_home, _noteA);
        await queue.restore();
        await queue.flush();
      }

      expect(desktopStore.calls, isEmpty);
      expect(desktop.read(pendingSaveQueueProvider.notifier).store, isNull);
      expect(desktop.read(unsentJournalProvider), isNull);
      expect(mobileStore.callsOf('writeEntries'), hasLength(3));
      expect(
        identical(
          mobile.read(pendingSaveQueueProvider.notifier).store,
          mobileStore,
        ),
        isTrue,
      );
      expect(mobile.read(unsentJournalProvider), isNotNull);
    });
  });

  group('AC2 write through', () {
    test(
      'every put hold and remove writes the server queue once and in order',
      () async {
        final store = RecordingUnsentStore();
        final queue = PendingSaveQueue(store: store);
        addTearDown(queue.dispose);

        _put(queue, _home, _noteA, 'a1');
        _put(queue, _recipes, _noteB, 'b1');
        queue.hold(_home, _noteA, SaveStatus.conflict, 'held a');
        queue.updateText(_recipes, _noteB, 'b2');
        queue.rebase(_recipes, _noteB, 9, baseText: 'b1');
        queue.release(_home, _noteA);
        queue.remove(_recipes, _noteB);
        _put(queue, _studio, _noteA, 'studio a');
        await queue.flush();

        final writes = store.callsOf('writeEntries');
        expect(
          [for (final w in writes) w.detail],
          [
            _nasId,
            _nasId,
            _nasId,
            _nasId,
            _nasId,
            _nasId,
            _nasId,
            wi254StudioId,
          ],
        );
        expect(
          [for (final w in writes) _ids(w.entries!)],
          [
            [_noteA],
            [_noteA, _noteB],
            [_noteA, _noteB],
            [_noteA, _noteB],
            [_noteA, _noteB],
            [_noteA, _noteB],
            [_noteA],
            [_noteA],
          ],
        );
        expect(writes[2].entries!.first.heldStatus, SaveStatus.conflict);
        expect(writes[2].entries!.first.heldMessage, 'held a');
        expect(writes[3].entries!.last.save.text, 'b2');
        expect(writes[4].entries!.last.save.baseVersion, 9);
        expect(writes[5].entries!.first.heldStatus, isNull);
        expect(writes[7].entries!.single.vault, _studio);
        expect(store.writes, hasLength(8));
      },
    );

    test(
      'a queue change that leaves the queue as it was writes nothing',
      () async {
        final store = RecordingUnsentStore();
        final queue = PendingSaveQueue(store: store);
        addTearDown(queue.dispose);
        _put(queue, _home, _noteA, 'same');
        await queue.flush();
        expect(store.callsOf('writeEntries'), hasLength(1));
        store.calls.clear();

        queue.remove(_home, _noteB);
        queue.hold(_home, _noteB, SaveStatus.error, 'nothing queued');
        queue.updateText(_home, _noteA, 'same');
        queue.release(_home, _noteA);
        await queue.flush();

        expect(store.writes, isEmpty);
      },
    );

    test(
      'two queue changes in one microtask leave the last state on disk',
      () async {
        final tmp = UnsentTempDir.create();
        final queue = PendingSaveQueue(store: tmp.open());
        addTearDown(queue.dispose);

        _put(queue, _home, _noteA, 'first');
        _put(queue, _home, _noteB, 'second');
        queue.remove(_home, _noteA);
        await queue.flush();

        final loaded = await tmp.open().load();
        expect(_ids(loaded.entries), [_noteB]);
        expect(loaded.entries.single.save.text, 'second');
      },
    );
  });

  group('AC7 kill and restore', () {
    test('a container rebuilt over the same store while a save is in flight restores the note text title and base version', () async {
      final tmp = UnsentTempDir.create();
      final db = wi254PlainVault();
      final before = await unsentEditorRig(db: db, store: tmp.open());
      before.ctrl.loadNote(before.stored(wi254PlanId));
      before.notes.writeGate = Completer<void>();
      await before.typeAndSave('new text');
      expect(before.notes.writes, ['updateNote:$wi254PlanId@3']);
      await before.store.flush();

      // Killed: the first container is never disposed or told.
      final after = await unsentEditorRig(
        db: db,
        store: tmp.open(),
        closeDb: false,
        connected: false,
        restore: Wi254Restore.beforeEditor,
      );

      final q = after.entry(wi254PlanId);
      expect(q, isNotNull, reason: 'the in-flight text is queued');
      expect(q!.vault, hostedPlanVault);
      expect(q.save.text, 'new text');
      expect(q.save.title, 'Plan');
      expect(q.save.baseVersion, 3);
      expect(q.baseText, 'old');
      expect(q.save.serverName, hostedServerName);
      final counts = after.c.read(unsentCountsProvider(hostedServerId));
      expect(counts.edits, 1);
      expect(counts.photos, 0);
      expect(counts.total, 1);
      expect(
        after.c.read(pendingSaveLabelProvider(wi254PlanId)),
        pendingSaveLabel(hostedServerName),
      );
    });

    test('a restored entry saves when the server answers', () async {
      final tmp = UnsentTempDir.create();
      final db = wi254PlainVault();
      final before = await unsentEditorRig(db: db, store: tmp.open());
      before.ctrl.loadNote(before.stored(wi254PlanId));
      before.notes.writeGate = Completer<void>();
      await before.typeAndSave('new text');
      await before.store.flush();

      final after = await unsentEditorRig(
        db: db,
        store: tmp.open(),
        closeDb: false,
        connected: false,
        restore: Wi254Restore.beforeEditor,
      );
      expect(after.entries, hasLength(1));
      await after.serverAnswers();
      await after.fireDebounce();

      expect(after.stored(wi254PlanId).contentMd, 'new text');
      expect(after.stored(wi254PlanId).version, 4);
      expect(after.entries, isEmpty);
      expect(after.c.read(unsentCountsProvider(hostedServerId)).edits, 0);
    });

    test('restoring twice keeps one entry per note', () async {
      final store = InMemoryUnsentStore();
      await store.writeEntries(_nasId, [
        wi254Entry(vault: _home, noteId: _noteA, text: 'queued'),
      ]);
      await store.writeDraft(
        wi254Entry(vault: _home, noteId: _noteB, text: 'drafted'),
      );
      final queue = PendingSaveQueue(store: store);
      addTearDown(queue.dispose);

      await queue.restore();
      await queue.restore();

      expect(_ids(queue.state)..sort(), [_noteA, _noteB]..sort());
    });

    test(
      'a restored draft of a note that is also queued becomes one entry',
      () async {
        final store = InMemoryUnsentStore();
        await store.writeEntries(_nasId, [
          wi254Entry(vault: _home, noteId: _noteA, text: 'typed'),
        ]);
        await store.writeDraft(
          wi254Entry(vault: _home, noteId: _noteA, text: 'typed'),
        );
        final queue = PendingSaveQueue(store: store);
        addTearDown(queue.dispose);

        await queue.restore();

        expect(_ids(queue.state), [_noteA]);
        expect(queue.state.single.save.text, 'typed');
      },
    );
  });

  group('AC8 held state survives restore', () {
    for (final (name, status, message) in [
      (
        'a held conflict keeps its status and message through restore',
        SaveStatus.conflict,
        'update failed: version conflict',
      ),
      (
        'a held 401 keeps its status and message through restore',
        SaveStatus.error,
        'nas rejected the access token',
      ),
    ]) {
      test(name, () async {
        final tmp = UnsentTempDir.create();
        final queue = PendingSaveQueue(store: tmp.open());
        addTearDown(queue.dispose);
        _put(queue, _home, _noteA, 'held text');
        queue.hold(_home, _noteA, status, message);
        await queue.flush();

        final relaunched = PendingSaveQueue(store: tmp.open());
        addTearDown(relaunched.dispose);
        await relaunched.restore();

        expect(_ids(relaunched.state), [_noteA]);
        expect(relaunched.state.single.heldStatus, status);
        expect(relaunched.state.single.heldMessage, message);
        expect(relaunched.state.single.save.text, 'held text');
      });
    }

    test('a conflict held by a retry is restored held and no server body is stored', () async {
      final tmp = UnsentTempDir.create();
      final db = _threeLineVault();
      final h = await unsentEditorRig(db: db, store: tmp.open());
      h.ctrl.loadNote(h.stored(wi254PlanId));
      h.serverDown();
      await h.typeAndSave('Alpha\nBravo mine\nCharlie\n');
      db.db.execute(
        'UPDATE notes SET content_md = ?, version = ? WHERE id = ?',
        ['Alpha\nBravo from the desk upstairs\nCharlie\n', 4, wi254PlanId],
      );

      await h.serverAnswers();
      await h.store.flush();

      expect(h.entry(wi254PlanId)!.heldStatus, SaveStatus.conflict);
      expect(wi254FilesContaining(tmp.dir, 'Bravo mine'), isNotEmpty);
      expect(wi254FilesContaining(tmp.dir, 'from the desk upstairs'), isEmpty);

      final relaunched = PendingSaveQueue(store: tmp.open());
      addTearDown(relaunched.dispose);
      await relaunched.restore();
      final q = relaunched.state.single;
      expect(q.save.noteId, wi254PlanId);
      expect(q.heldStatus, SaveStatus.conflict);
      expect(q.heldMessage, h.entry(wi254PlanId)!.heldMessage);
      expect(q.save.text, 'Alpha\nBravo mine\nCharlie\n');
    });
  });

  group('AC9 load order', () {
    test(
      'main awaits the unsent queue restore in the mobile arm before runApp',
      () {
        final code = _mainSource();
        final mainStart = code.indexOf('Future<void> main()');
        expect(mainStart, isNonNegative);
        final run = code.indexOf('runApp(', mainStart);
        expect(run, greaterThan(mainStart));
        final beforeRun = code.substring(mainStart, run);
        expect(
          RegExp(
            r'AppPlatform\.ios[\s\S]{0,300}?\bawait\s[\s\S]{0,200}?\brestore\(',
          ).hasMatch(beforeRun),
          isTrue,
          reason: 'an ios-only `await ...restore()` runs before runApp',
        );
      },
    );

    testWidgets(
      'the first Mobile app frame already sees the queue entries restored before runApp',
      (tester) async {
        final store = InMemoryUnsentStore();
        final restored = wi254Entry(
          vault: mobileHomeRef,
          noteId: 'virtual-today:2026-10-19',
          title: '2026-10-19',
          text: 'Restored pages',
          baseVersion: null,
          serverName: fakeServerName,
        );
        await tester.runAsync(
          () => store.writeEntries(fakeServerId, [restored]),
        );
        final server = mobileServer();
        server.server.failure = FakeServerFailure.refused;
        final rig = (await tester.runAsync(
          () => mobileContainer(
            servers: [server],
            lastVault: mobileHomeRef,
            overrides: [
              pendingSaveQueueProvider.overrideWith(
                (_) => PendingSaveQueue(store: store),
              ),
            ],
          ),
        ))!;
        await tester.runAsync(
          () => rig.read(pendingSaveQueueProvider.notifier).restore(),
        );

        final seen = <int>[];
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: rig.container,
            child: Consumer(
              builder: (context, ref, _) {
                seen.add(ref.read(pendingSaveQueueProvider).length);
                return const MobileApp();
              },
            ),
          ),
        );

        expect(seen.first, 1);
        expect(rig.read(unsentCountsProvider(fakeServerId)).edits, 1);
        await settleMobile(tester);
        expect(_ids(rig.read(pendingSaveQueueProvider)), [
          'virtual-today:2026-10-19',
        ]);
      },
      variant: _ios,
    );
  });

  group('AC10 virtual Today restore', () {
    for (final (name, agentNoteFirst, order) in [
      (
        'a restored virtual Today entry saves into the daily note that exists by then with the daily merge',
        true,
        Wi254Restore.beforeEditor,
      ),
      (
        'a virtual Today entry restored after the editor started saves into the existing daily note once',
        true,
        Wi254Restore.afterEditor,
      ),
      (
        'a restored virtual Today entry creates the daily note when none exists yet',
        false,
        Wi254Restore.beforeEditor,
      ),
    ]) {
      test(name, () async {
        final tmp = UnsentTempDir.create();
        final db = FakeVaultDb.v5();
        FakeMemexCli cli() => FakeMemexCli()
          ..onUpdateWrites(db)
          ..onAddDailyCreatesOnce(db);
        final before = await unsentEditorRig(
          db: db,
          store: tmp.open(),
          cli: cli(),
        );
        before.c.read(tabsProvider.notifier).openToday(date: wi254Today);
        before.ctrl.loadNote(virtualTodayNote(wi254Today));
        before.serverDown();
        await before.typeAndSave('Morning pages');
        final virtualId = const VirtualTodayTab(wi254Today).id;
        expect(before.entry(virtualId), isNotNull);
        await before.store.flush();
        if (agentNoteFirst) {
          db.seedNote(
            id: _agentDailyId,
            title: wi254Today,
            content: assembleDailyBody('Agent saw it.\n', const []),
            role: 'daily',
            version: 1,
          );
          db.seedBlock(
            _agentDailyId,
            'a-agent',
            ord: 0,
            text: 'Agent saw it.',
            source: 'agent',
          );
        }

        final after = await unsentEditorRig(
          db: db,
          store: tmp.open(),
          cli: cli(),
          closeDb: false,
          connected: false,
          restore: order,
        );
        expect(after.entry(virtualId), isNotNull);
        await after.serverAnswers();
        await after.fireDebounce();
        await after.fireDebounce();

        expect(_dailyNotesFor(db, wi254Today), 1);
        final dailyId = agentNoteFirst ? _agentDailyId : createdDailyId;
        final body = after.stored(dailyId).contentMd;
        expect(_count(body, 'Morning pages'), 1);
        if (agentNoteFirst) expect(_count(body, 'Agent saw it.'), 1);
        expect(after.entries, isEmpty);
      });
    }
  });

  group('AC10 virtual Today restore, killed after the create', () {
    /// A first container that queued "Morning pages" for Today while the
    /// server was down; [seed] then puts the server in the state the kill
    /// left it in. Returns the db and the store dir.
    Future<(FakeVaultDb, UnsentTempDir)> killedWithTodayQueued(
      void Function(FakeVaultDb db) seed,
    ) async {
      final tmp = UnsentTempDir.create();
      final db = FakeVaultDb.v5();
      final before = await unsentEditorRig(
        db: db,
        store: tmp.open(),
        cli: FakeMemexCli()
          ..onUpdateWrites(db)
          ..onAddDailyCreatesOnce(db),
      );
      before.c.read(tabsProvider.notifier).openToday(date: wi254Today);
      before.ctrl.loadNote(virtualTodayNote(wi254Today));
      before.serverDown();
      await before.typeAndSave('Morning pages');
      expect(before.entry(const VirtualTodayTab(wi254Today).id), isNotNull);
      await before.store.flush();
      seed(db);
      return (db, tmp);
    }

    // The server made the daily note with our text, then the app was
    // killed before the response: the restored text is already in it.
    void seedCreatedByUs(FakeVaultDb db) => db.seedNote(
      id: createdDailyId,
      title: wi254Today,
      content: assembleDailyBody('Morning pages\n', const []),
      role: 'daily',
      version: 1,
    );

    for (final (name, order) in [
      (
        'a restored virtual Today entry whose text the server already holds in the daily note appears once when the editor was built before the restore',
        Wi254Restore.afterEditor,
      ),
      (
        'a restored virtual Today entry whose text the server already holds in the daily note appears once when the editor was built after the restore',
        Wi254Restore.beforeEditor,
      ),
    ]) {
      test(name, () async {
        final (db, tmp) = await killedWithTodayQueued(seedCreatedByUs);
        final after = await unsentEditorRig(
          db: db,
          store: tmp.open(),
          cli: FakeMemexCli()
            ..onUpdateWrites(db)
            ..onAddDailyCreatesOnce(db),
          closeDb: false,
          connected: false,
          restore: order,
        );
        expect(after.entry(const VirtualTodayTab(wi254Today).id), isNotNull);

        await after.serverAnswers();
        await after.fireDebounce();
        await after.fireDebounce();

        expect(_dailyNotesFor(db, wi254Today), 1);
        expect(
          _count(after.stored(createdDailyId).contentMd, 'Morning pages'),
          1,
        );
        expect(after.entries, isEmpty);
      });
    }

    for (final (name, seed, noteId)
        in <(String, void Function(FakeVaultDb), String)>[
          (
            'a restored virtual Today entry saves into its daily note once when the vault opens after the editor was built',
            (db) {
              db.seedNote(
                id: _agentDailyId,
                title: wi254Today,
                content: assembleDailyBody('Agent saw it.\n', const []),
                role: 'daily',
                version: 1,
              );
              db.seedBlock(
                _agentDailyId,
                'a-agent',
                ord: 0,
                text: 'Agent saw it.',
                source: 'agent',
              );
            },
            _agentDailyId,
          ),
          (
            'a restored virtual Today entry creates its daily note once when the vault opens after the editor was built',
            (db) {},
            createdDailyId,
          ),
          (
            'a restored virtual Today entry whose text the server already holds appears once when the vault opens after the editor was built',
            seedCreatedByUs,
            createdDailyId,
          ),
        ]) {
      test(name, () async {
        final (db, tmp) = await killedWithTodayQueued(seed);
        final after = await unsentEditorRig(
          db: db,
          store: tmp.open(),
          cli: FakeMemexCli()
            ..onUpdateWrites(db)
            ..onAddDailyCreatesOnce(db),
          closeDb: false,
          restore: Wi254Restore.beforeEditor,
          openVault: false,
        );
        expect(after.c.read(currentVaultProvider), isNull);
        expect(after.entry(const VirtualTodayTab(wi254Today).id), isNotNull);

        await after.openVault();
        await after.serverAnswers();
        await after.fireDebounce();
        await after.fireDebounce();

        expect(_dailyNotesFor(db, wi254Today), 1);
        final body = after.stored(noteId).contentMd;
        expect(_count(body, 'Morning pages'), 1);
        expect(after.entries, isEmpty);
      });
    }
  });

  group('AC11 queued photos', () {
    test('putPhoto writes the bytes file and record before it returns and the photo survives restore with its bytes', () async {
      final tmp = UnsentTempDir.create();
      final queue = PendingSaveQueue(store: tmp.open());
      addTearDown(queue.dispose);
      final bytes = _jpeg(9);

      final photo = await queue.putPhoto(
        vault: _recipes,
        name: 'IMG-20261130-091500.jpg',
        sha256: _sha(9),
        bytes: bytes,
      );

      expect(File(photo.bytesPath).existsSync(), isTrue);
      expect(File(photo.bytesPath).readAsBytesSync(), bytes);
      expect([for (final ph in queue.photos) ph.sha256], [_sha(9)]);
      final relaunchedStore = tmp.open();
      final relaunched = PendingSaveQueue(store: relaunchedStore);
      addTearDown(relaunched.dispose);
      await relaunched.restore();
      final restored = relaunched.photos.single;
      expect(restored.vault, _recipes);
      expect(restored.name, 'IMG-20261130-091500.jpg');
      expect(restored.sha256, _sha(9));
      expect(File(restored.bytesPath).readAsBytesSync(), bytes);
      expect(await relaunchedStore.readPhotoBytes(restored), bytes);
    });
  });

  group('AC12 removeServer', () {
    test('removeServer deletes that server entries photo records and bytes files and leaves other servers untouched', () async {
      final tmp = UnsentTempDir.create();
      final queue = PendingSaveQueue(store: tmp.open());
      addTearDown(queue.dispose);
      _put(queue, _home, _noteA, 'nas home edit');
      _put(queue, _recipes, _noteB, 'nas recipes edit');
      _put(queue, _studio, _noteA, 'studio edit');
      final nasPhoto = await queue.putPhoto(
        vault: _recipes,
        name: 'IMG-20261130-091500.jpg',
        sha256: _sha(1),
        bytes: _jpeg(1),
      );
      final studioPhoto = await queue.putPhoto(
        vault: _studio,
        name: 'IMG-20261130-091501.jpg',
        sha256: _sha(2),
        bytes: _jpeg(2),
      );

      await queue.removeServer(_nasId);
      await queue.flush();

      expect([for (final q in queue.state) q.vault], [_studio]);
      expect([for (final ph in queue.photos) ph.vault], [_studio]);
      expect(File(studioPhoto.bytesPath).existsSync(), isTrue);
      expect(nasPhoto.bytesPath, isNotEmpty);
      expect(File(nasPhoto.bytesPath).existsSync(), isFalse);
      expect(File(studioPhoto.bytesPath).readAsBytesSync(), _jpeg(2));
      final relaunched = PendingSaveQueue(store: tmp.open());
      addTearDown(relaunched.dispose);
      await relaunched.restore();
      expect([for (final q in relaunched.state) q.save.text], ['studio edit']);
      expect(
        [for (final ph in relaunched.photos) ph.name],
        ['IMG-20261130-091501.jpg'],
      );
    });
  });

  group('AC13 unsentCountsProvider', () {
    test('unsentCountsProvider counts one edit in home and one photo in recipes as 1 edit 1 photo total 2', () async {
      final c = ProviderContainer(
        overrides: [
          pendingSaveQueueProvider.overrideWith(
            (_) => PendingSaveQueue(store: InMemoryUnsentStore()),
          ),
        ],
      );
      addTearDown(c.dispose);
      final seen = <UnsentCounts>[];
      c.listen(
        unsentCountsProvider(_nasId),
        (_, next) => seen.add(next),
        fireImmediately: true,
      );
      expect(seen.single.edits, 0);
      expect(seen.single.photos, 0);
      expect(seen.single.total, 0);
      final queue = c.read(pendingSaveQueueProvider.notifier);

      _put(
        queue,
        _home,
        'virtual-today:$wi254Today',
        'Typed offline',
        baseVersion: null,
      );
      await queue.putPhoto(
        vault: _recipes,
        name: 'IMG-20261130-091500.jpg',
        sha256: _sha(6),
        bytes: _jpeg(6),
      );
      _put(queue, _studio, _noteA, 'studio edit');
      await pumpEventQueue();

      final nas = c.read(unsentCountsProvider(_nasId));
      expect(nas.edits, 1);
      expect(nas.photos, 1);
      expect(nas.total, 2);
      expect(seen.last.total, 2);
      final studio = c.read(unsentCountsProvider(wi254StudioId));
      expect(studio.edits, 1);
      expect(studio.photos, 0);
      expect(studio.total, 1);

      // A held entry is still unsent.
      queue.hold(_home, 'virtual-today:$wi254Today', SaveStatus.conflict, 'x');
      expect(c.read(unsentCountsProvider(_nasId)).edits, 1);
      expect(c.read(unsentCountsProvider('no-such-server')).total, 0);
    });

    test('UnsentCounts total is edits plus photos', () {
      final edits = DateTime(2026, 11, 30).day ~/ 10; // 3, at run time
      final counts = UnsentCounts(edits: edits, photos: edits + 1);
      expect(counts.total, 7);
      expect(UnsentCounts(edits: 0, photos: edits).total, 3);
    });
  });
}
