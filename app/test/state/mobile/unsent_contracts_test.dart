// WI #254 (A5, D10, Spec #248 Req 46a, 47, 52): contracts the first A5 tests
// left unpinned. The launch queue's hand-off from main() to the root scope,
// the store-less queue's photo rule, unreadable queue files, the photo
// record-before-bytes order, a failed photo write cleaning up, restore's
// crash-safe write order, and the offline open's three early returns.
// Temp dirs only; each store's writes are awaited before its dir goes.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mobile/mobile_overrides.dart';
import 'package:open_memex_app/src/state/app_support_dir.dart';
import 'package:open_memex_app/src/state/mobile/unsent_store.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/state/vault_open_controller.dart';
import 'package:open_memex_app/src/state/vault_open_hosted.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:path/path.dart' as p;

import '../../support/fake_vault_server.dart';
import '../../support/font_fetch_hold.dart';
import '../../support/mobile_pump.dart';
import '../../support/mobile_unsent_rig.dart';

const _nasId = 'nas-id';
const _notes = HostedVaultRef(_nasId, 'notes');
const _recipes = HostedVaultRef(_nasId, 'recipes');

const _noteA = '01KA0000000000000000000254';
const _noteB = '01KB0000000000000000000254';

Uint8List _jpeg(int seed) => Uint8List.fromList([
  0xFF,
  0xD8,
  for (var i = 0; i < 32; i++) (seed * 13 + i) % 256,
  0xFF,
  0xD9,
]);

String _sha(int seed) => List.filled(64, 'a$seed').join().substring(0, 64);

Future<UnsentPhoto> _addPhoto(
  UnsentStore store,
  int seed, {
  HostedVaultRef vault = _notes,
}) => store.addPhoto(
  vault: vault,
  name: 'photo-$seed.jpg',
  sha256: _sha(seed),
  bytes: _jpeg(seed),
);

void main() {
  holdFontFetches();

  group('AC9 the launch queue reaches the root scope', () {
    test(
      'the queue main restored is the root scope queue and is taken once',
      () async {
        final tmp = UnsentTempDir.create();
        final seed = FileUnsentStore(unsentStoreDirIn(tmp.dir.path));
        tmp.track(seed);
        await seed.writeEntries(_nasId, [
          wi254Entry(
            vault: _notes,
            noteId: _noteA,
            text: 'Typed before the kill',
          ),
        ]);
        await seed.flush();

        final launch = mobileLaunchQueue(tmp.dir.path);
        tmp.track(launch.store!);
        expect(
          identical(mobileLaunchQueue(tmp.dir.path), launch),
          isTrue,
          reason: 'asking again before the root takes it gives the same queue',
        );
        await launch.restore();
        expect(launch.state.single.save.text, 'Typed before the kill');

        final first = ProviderContainer(
          overrides: [
            ...mobileRootOverrides,
            appSupportDirProvider.overrideWithValue(tmp.dir.path),
          ],
        );
        addTearDown(first.dispose);
        final rootQueue = first.read(pendingSaveQueueProvider.notifier);
        expect(identical(rootQueue, launch), isTrue);
        expect(
          identical(first.read(unsentStoreProvider), launch.store),
          isTrue,
          reason: 'the root scope writes to the store main restored from',
        );
        expect(first.read(pendingSaveQueueProvider).single.save.noteId, _noteA);

        final second = ProviderContainer(
          overrides: [
            ...mobileRootOverrides,
            appSupportDirProvider.overrideWithValue(tmp.dir.path),
          ],
        );
        addTearDown(second.dispose);
        final other = second.read(pendingSaveQueueProvider.notifier);
        expect(identical(other, launch), isFalse);
        expect(other.state, isEmpty, reason: 'a second root gets a new queue');
        expect(identical(other.store, launch.store), isTrue);

        expect(
          identical(mobileLaunchQueue(tmp.dir.path), launch),
          isFalse,
          reason: 'a taken launch queue is not handed out again',
        );
      },
    );

    test('a root scope over another store takes a new queue and leaves the launch queue for its own', () async {
      final tmp = UnsentTempDir.create();
      final launch = mobileLaunchQueue(tmp.dir.path);
      tmp.track(launch.store!);
      final elsewhere = InMemoryUnsentStore();

      final foreign = ProviderContainer(
        overrides: [
          ...mobileRootOverrides,
          appSupportDirProvider.overrideWithValue(tmp.dir.path),
          unsentStoreProvider.overrideWithValue(elsewhere),
        ],
      );
      addTearDown(foreign.dispose);
      final foreignQueue = foreign.read(pendingSaveQueueProvider.notifier);
      expect(identical(foreignQueue, launch), isFalse);
      expect(identical(foreignQueue.store, elsewhere), isTrue);

      final own = ProviderContainer(
        overrides: [
          ...mobileRootOverrides,
          appSupportDirProvider.overrideWithValue(tmp.dir.path),
        ],
      );
      addTearDown(own.dispose);
      expect(
        identical(own.read(pendingSaveQueueProvider.notifier), launch),
        isTrue,
      );
    });
  });

  group('AC11 photos', () {
    test(
      'a queue with no store holds no photos and throws a StateError',
      () async {
        final queue = PendingSaveQueue();
        addTearDown(queue.dispose);

        await expectLater(
          queue.putPhoto(
            vault: _notes,
            name: 'photo-1.jpg',
            sha256: _sha(1),
            bytes: _jpeg(1),
          ),
          throwsStateError,
        );
        expect(queue.photos, isEmpty);
      },
    );

    test('removePhoto drops the record before the bytes file so a record never outlives its bytes', () async {
      final tmp = UnsentTempDir.create();
      final seen = <({bool bytesExist, String json})>[];
      late String bytesPathUnderRemoval;
      final store = tmp.open(
        beforeRename: (temp) {
          seen.add((
            bytesExist: File(bytesPathUnderRemoval).existsSync(),
            json: File(temp).readAsStringSync(),
          ));
        },
      );
      bytesPathUnderRemoval = '';
      final keep = await _addPhoto(store, 1);
      final drop = await _addPhoto(store, 2);
      seen.clear();
      bytesPathUnderRemoval = drop.bytesPath;

      await store.removePhoto(drop);

      expect(seen, hasLength(1));
      expect(
        seen.single.bytesExist,
        isTrue,
        reason: 'the bytes file is still there when the record is dropped',
      );
      expect(seen.single.json, contains(p.basename(keep.bytesPath)));
      expect(seen.single.json, isNot(contains(p.basename(drop.bytesPath))));
      expect(File(drop.bytesPath).existsSync(), isFalse);
      expect(File(keep.bytesPath).existsSync(), isTrue);
    });

    test(
      'a photo whose record write fails leaves no bytes file and no record',
      () async {
        final tmp = UnsentTempDir.create();
        final store = tmp.open(
          beforeRename: (_) => throw StateError('interrupted'),
        );

        await expectLater(_addPhoto(store, 3), throwsStateError);

        expect(wi254FilesUnder(tmp.dir), isEmpty);
        final reopened = tmp.open();
        expect((await reopened.load()).photos, isEmpty);
      },
    );

    test('removePhoto never deletes a file outside the store folder', () async {
      final tmp = UnsentTempDir.create();
      final outside = UnsentTempDir.create();
      final store = tmp.open();
      final stray = File(p.join(outside.dir.path, 'stray.jpg'))
        ..writeAsBytesSync(_jpeg(4));

      await store.removePhoto(
        UnsentPhoto(
          vault: _notes,
          name: 'stray.jpg',
          sha256: _sha(4),
          bytesPath: stray.path,
        ),
      );

      expect(stray.existsSync(), isTrue);
    });

    test('readPhotoBytes of a photo whose file is gone is null', () async {
      final tmp = UnsentTempDir.create();
      final store = tmp.open();
      final photo = await _addPhoto(store, 5);
      expect(await store.readPhotoBytes(photo), _jpeg(5));
      File(photo.bytesPath).deleteSync();

      expect(await store.readPhotoBytes(photo), isNull);
    });

    test('the photos provider follows putPhoto and removePhoto', () async {
      final queue = PendingSaveQueue(store: InMemoryUnsentStore());
      final container = ProviderContainer(
        overrides: [pendingSaveQueueProvider.overrideWith((_) => queue)],
      );
      addTearDown(container.dispose);
      final seen = <int>[];
      container.listen(
        unsentPhotosProvider,
        (_, next) => seen.add(next.length),
        fireImmediately: true,
      );

      final photo = await queue.putPhoto(
        vault: _recipes,
        name: 'photo-6.jpg',
        sha256: _sha(6),
        bytes: _jpeg(6),
      );
      expect(container.read(unsentCountsProvider(_nasId)).photos, 1);
      await queue.removePhoto(photo);
      await pumpEventQueue();

      expect(seen, [0, 1, 0]);
      expect(container.read(unsentCountsProvider(_nasId)).photos, 0);
    });
  });

  group('AC12 removeServer without a store', () {
    test(
      'a queue with no store drops that server entries and keeps the rest',
      () async {
        final queue = PendingSaveQueue();
        addTearDown(queue.dispose);
        queue.put(
          vault: _notes,
          noteId: _noteA,
          title: 'A',
          text: 'on nas',
          baseVersion: 1,
          now: wi254Start,
          serverName: 'nas',
        );
        queue.put(
          vault: const HostedVaultRef(wi254StudioId, 'work'),
          noteId: _noteB,
          title: 'B',
          text: 'on studio',
          baseVersion: 1,
          now: wi254Start,
          serverName: 'studio',
        );

        await queue.removeServer(_nasId);

        expect([for (final q in queue.state) q.save.noteId], [_noteB]);
      },
    );
  });

  group('AC13 counts', () {
    test('UnsentCounts equality and hash follow edits and photos', () {
      UnsentCounts of(int edits, int photos) =>
          UnsentCounts(edits: edits + 0, photos: photos + 0);

      expect(of(1, 2), of(1, 2));
      expect(of(1, 2).hashCode, of(1, 2).hashCode);
      expect(of(1, 2), isNot(of(2, 2)));
      expect(of(1, 2), isNot(of(1, 3)));
      expect(of(1, 2).total, 3);
    });
  });

  group('AC2 file store', () {
    test(
      'queue files that cannot be read are skipped and a stray file is ignored',
      () async {
        final tmp = UnsentTempDir.create();
        final store = tmp.open();
        await store.writeEntries(_nasId, [
          wi254Entry(vault: _notes, noteId: _noteA, text: 'The one good file'),
        ]);
        await store.flush();
        final good = tmp.dir.listSync().whereType<File>().firstWhere(
          (f) => p.basename(f.path).startsWith('queue-'),
        );
        File(p.join(tmp.dir.path, 'queue-6262.json')).writeAsStringSync('{ no');
        File(p.join(tmp.dir.path, 'queue-6363.json'))
            .writeAsStringSync('[1, 2]');
        File(p.join(tmp.dir.path, 'queue-6464.json'))
            .writeAsStringSync(jsonEncode({'serverId': 'x'}));
        // A readable queue file under a name the store does not write.
        good.copySync(p.join(tmp.dir.path, 'queue-zz.json'));

        final loaded = await tmp.open().load();

        expect(
          [for (final e in loaded.entries) e.save.text],
          ['The one good file'],
        );
      },
    );

    test('an emptied server queue deletes its file', () async {
      final tmp = UnsentTempDir.create();
      final store = tmp.open();
      await store.writeEntries(_nasId, [
        wi254Entry(vault: _notes, noteId: _noteA, text: 'Soon sent'),
      ]);
      await store.flush();
      expect(wi254FilesUnder(tmp.dir), hasLength(1));

      await store.writeEntries(_nasId, const []);
      await store.flush();

      expect(wi254FilesUnder(tmp.dir), isEmpty);
      expect((await tmp.open().load()).entries, isEmpty);
    });

    test('removing a draft that is not there writes nothing', () async {
      final tmp = UnsentTempDir.create();
      var writes = 0;
      final store = tmp.open(beforeRename: (_) => writes++);
      await store.writeEntries(_nasId, [
        wi254Entry(vault: _notes, noteId: _noteA, text: 'Queued'),
      ]);
      expect(writes, 1);

      await store.removeDraft(_notes, _noteB);
      await store.removeDraft(_notes, _noteA);
      await store.removeDraft(const HostedVaultRef('unknown', 'notes'), _noteA);

      expect(writes, 1);
    });
  });

  group('AC7 restore order', () {
    test(
      'restore writes the entries a draft became before it drops the draft',
      () async {
        final inner = InMemoryUnsentStore();
        await inner.writeDraft(
          wi254Entry(vault: _notes, noteId: _noteA, text: 'Draft at the kill'),
        );
        final store = RecordingUnsentStore(inner);
        final queue = PendingSaveQueue(store: store);
        addTearDown(queue.dispose);

        await queue.restore();
        await queue.flush();

        expect(
          [for (final c in store.calls) c.kind],
          ['load', 'writeEntries', 'removeDraft', 'flush'],
        );
        expect(
          [
            for (final e in store.callsOf('writeEntries').single.entries!)
              e.save.text,
          ],
          ['Draft at the kill'],
        );
        expect((await inner.load()).drafts, isEmpty);
        expect(
          (await inner.load()).entries.single.save.text,
          'Draft at the kill',
        );
      },
    );

    test('restore of entries alone writes nothing back', () async {
      final inner = InMemoryUnsentStore();
      await inner.writeEntries(_nasId, [
        wi254Entry(vault: _notes, noteId: _noteA, text: 'Queued before'),
      ]);
      final store = RecordingUnsentStore(inner);
      final queue = PendingSaveQueue(store: store);
      addTearDown(queue.dispose);

      await queue.restore();
      await queue.flush();

      expect(queue.state.single.save.text, 'Queued before');
      expect(store.writes, isEmpty);
    });
  });

  group('AC15 offline open early returns', () {
    test(
      'a last vault whose server is no longer saved fails without opening',
      () async {
        final rig = await mobileContainer();

        final outcome = await openHostedVaultOffline(
          wi254RefOf(rig.container),
          mobileHomeRef,
        );

        expect(outcome, isA<VaultOpenFailure>());
        expect(rig.read(currentVaultProvider), isNull);
      },
    );

    test('a saved server with no token is rejected without opening', () async {
      final server = mobileServer(storeToken: false);
      final rig = await mobileContainer(servers: [server]);

      final outcome = await openHostedVaultOffline(
        wi254RefOf(rig.container),
        mobileHomeRef,
      );

      expect(
        outcome,
        isA<HostedTokenRejected>().having(
          (o) => o.serverName,
          'serverName',
          fakeServerName,
        ),
      );
      expect(rig.read(currentVaultProvider), isNull);
    });

    test(
      'an offline open superseded by a later open changes nothing',
      () async {
        final server = mobileServer();
        server.server.failure = FakeServerFailure.refused;
        final rig = await mobileContainer(servers: [server]);
        final ref = wi254RefOf(rig.container);

        final pending = openHostedVaultOffline(ref, mobileHomeRef);
        supersedeHostedOpens(ref);
        final outcome = await pending;

        expect(outcome, isA<VaultOpenCancelled>());
        expect(rig.read(currentVaultProvider), isNull);
      },
    );
  });
}
