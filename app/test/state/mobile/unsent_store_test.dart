// WI #254 (A5, D10, D7 (6), Spec #248 Req 47, 52, TD "Durable unsent
// queue"): the durable unsent store. FileUnsentStore keeps one ordered file
// per saved server under its dir, writes serialized (one in flight, the
// last state wins) and atomic (temp file, then rename), and keeps photo
// records with their bytes files. Every test reopens the dir with a fresh
// FileUnsentStore, as a relaunch does. Temp dirs only; each store's writes
// are awaited before its dir is deleted.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/mobile/unsent_store.dart';
import 'package:open_memex_app/src/state/pending_saves.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:path/path.dart' as p;

import '../../support/mobile_unsent_rig.dart';

const _nasId = 'nas-id';
const _home = HostedVaultRef(_nasId, 'home');
const _recipes = HostedVaultRef(_nasId, 'recipes');
const _studio = HostedVaultRef(wi254StudioId, 'work');

const _noteA = '01KA0000000000000000000254';
const _noteB = '01KB0000000000000000000254';
const _noteC = '01KC0000000000000000000254';

/// Bytes that read as a JPEG start, built at run time.
Uint8List _jpeg(int seed) => Uint8List.fromList([
  0xFF,
  0xD8,
  0xFF,
  0xE0,
  for (var i = 0; i < 64; i++) (seed * 31 + i) % 256,
  0xFF,
  0xD9,
]);

String _sha(int seed) =>
    List.filled(64, '${seed % 10}').join().replaceRange(0, 2, 'ab');

List<String> _ids(Iterable<QueuedSave> entries) => [
  for (final e in entries) e.save.noteId,
];

List<String> _texts(Iterable<QueuedSave> entries) => [
  for (final e in entries) e.save.text,
];

String _hex(String serverId) =>
    [for (final b in utf8.encode(serverId)) b.toRadixString(16).padLeft(2, '0')]
        .join();

/// The path of [serverId]'s queue file under [dir].
String _queuePathOf(Directory dir, String serverId) =>
    p.join(dir.path, 'queue-${_hex(serverId)}.json');

/// The names in [dir] (not below it) that start with `queue-`, sorted.
List<String> _queueNames(Directory dir) => [
  for (final e in dir.listSync())
    if (e is File && p.basename(e.path).startsWith('queue-'))
      p.basename(e.path),
]..sort();

/// Writes [serverId]'s queue (two entries, a draft and a photo) with a
/// store on [tmp] and returns the queue file's decoded JSON.
Future<Map<String, Object?>> _seedServer(
  UnsentTempDir tmp,
  String serverId,
  HostedVaultRef vault,
) async {
  final store = tmp.open();
  await store.writeEntries(serverId, [
    wi254Entry(vault: vault, noteId: _noteA, text: 'first queued'),
    wi254Entry(vault: vault, noteId: _noteB, text: 'second queued'),
  ]);
  await store.writeDraft(
    wi254Entry(vault: vault, noteId: _noteC, text: 'drafted'),
  );
  await store.addPhoto(
    vault: vault,
    name: 'IMG-20261130-091500.jpg',
    sha256: _sha(6),
    bytes: _jpeg(6),
  );
  await store.flush();
  return jsonDecode(File(_queuePathOf(tmp.dir, serverId)).readAsStringSync())
      as Map<String, Object?>;
}

/// Replaces [serverId]'s queue file body with [body].
void _overwriteQueue(UnsentTempDir tmp, String serverId, Object body) {
  File(_queuePathOf(tmp.dir, serverId))
      .writeAsStringSync(body is String ? body : jsonEncode(body));
}

void main() {
  group('AC2 serialized atomic writes', () {
    test(
      'a write creates a queue directory whose parents do not exist yet',
      () async {
        final tmp = UnsentTempDir.create();
        final nested = Directory(p.join(tmp.dir.path, 'a', 'b', 'c'));
        expect(Directory(p.join(tmp.dir.path, 'a')).existsSync(), isFalse);
        final store = FileUnsentStore(nested.path);
        tmp.track(store);

        await store.writeEntries(_nasId, [
          wi254Entry(vault: _home, noteId: _noteA, text: 'first launch'),
        ]);
        await store.flush();

        expect(nested.existsSync(), isTrue);
        expect(File(_queuePathOf(nested, _nasId)).existsSync(), isTrue);
        final loaded = await FileUnsentStore(nested.path).load();
        expect(_texts(loaded.entries), ['first launch']);
      },
    );

    test('a server queue written by the file store loads back in order after a relaunch', () async {
      final tmp = UnsentTempDir.create();
      final store = tmp.open();
      await store.writeEntries(_nasId, [
        wi254Entry(vault: _home, noteId: _noteA, text: 'Starter at 9am'),
        wi254Entry(vault: _recipes, noteId: _noteB, text: 'Rye levain'),
      ]);
      await store.flush();

      final loaded = await tmp.open().load();

      expect(_ids(loaded.entries), [_noteA, _noteB]);
      expect(_texts(loaded.entries), ['Starter at 9am', 'Rye levain']);
      expect([for (final e in loaded.entries) e.vault], [_home, _recipes]);
    });

    test(
      'two writes asked for in one microtask leave the last state on disk',
      () async {
        final tmp = UnsentTempDir.create();
        final store = tmp.open();
        final a = wi254Entry(vault: _home, noteId: _noteA, text: 'first');
        final b = wi254Entry(vault: _home, noteId: _noteB, text: 'second');
        unawaited(store.writeEntries(_nasId, [a]));
        unawaited(store.writeEntries(_nasId, [a, b]));
        unawaited(store.writeEntries(_nasId, [b]));
        await store.flush();

        final loaded = await tmp.open().load();

        expect(_ids(loaded.entries), [_noteB]);
        expect(_texts(loaded.entries), ['second']);
      },
    );

    test('the file store never has two writes in flight and the last one asked for wins', () async {
      final tmp = UnsentTempDir.create();
      var inFlight = 0;
      var maxInFlight = 0;
      var renames = 0;
      final store = tmp.open(
        beforeRename: (_) async {
          inFlight++;
          renames++;
          maxInFlight = inFlight > maxInFlight ? inFlight : maxInFlight;
          for (var i = 0; i < 5; i++) {
            await Future<void>.delayed(Duration.zero);
          }
          inFlight--;
        },
      );
      final futures = [
        for (var i = 0; i < 6; i++)
          store.writeEntries(_nasId, [
            wi254Entry(vault: _home, noteId: _noteA, text: 'draft $i'),
          ]),
      ];
      await Future.wait(futures);
      await store.flush();

      expect(renames, greaterThanOrEqualTo(1));
      expect(maxInFlight, 1);
      final loaded = await tmp.open().load();
      expect(_texts(loaded.entries), ['draft 5']);
    });

    test('a write interrupted before the rename leaves the previous file intact and readable', () async {
      final tmp = UnsentTempDir.create();
      var calls = 0;
      final store = tmp.open(
        beforeRename: (tempPath) {
          calls++;
          if (calls != 2) return;
          // The app is killed half way through the temp file's write.
          final temp = File(tempPath);
          final bytes = temp.readAsBytesSync();
          temp.writeAsBytesSync(bytes.sublist(0, bytes.length ~/ 2));
          throw const FileSystemException('killed before the rename');
        },
      );
      await store.writeEntries(_nasId, [
        wi254Entry(vault: _home, noteId: _noteA, text: 'kept text'),
      ]);
      await store.flush();
      try {
        await store.writeEntries(_nasId, [
          wi254Entry(vault: _home, noteId: _noteA, text: 'kept text'),
          wi254Entry(vault: _home, noteId: _noteB, text: 'lost text'),
        ]);
        await store.flush();
      } on Object {
        // The interrupted write may report its failure.
      }

      expect(calls, 2);
      final relaunched = await tmp.open().load();
      expect(_ids(relaunched.entries), [_noteA]);
      expect(_texts(relaunched.entries), ['kept text']);

      // The store still writes after the failed one.
      await store.writeEntries(_nasId, [
        wi254Entry(vault: _home, noteId: _noteC, text: 'later text'),
      ]);
      await store.flush();
      expect(_texts((await tmp.open().load()).entries), ['later text']);
    });

    test(
      'the file store keeps one ordered queue file per saved server',
      () async {
        final tmp = UnsentTempDir.create();
        final store = tmp.open();
        await store.writeEntries(_nasId, [
          wi254Entry(vault: _home, noteId: _noteA, text: 'nas home text'),
          wi254Entry(vault: _recipes, noteId: _noteB, text: 'nas recipes text'),
        ]);
        await store.writeEntries(wi254StudioId, [
          wi254Entry(vault: _studio, noteId: _noteC, text: 'studio work text'),
        ]);
        await store.writeEntries(_nasId, [
          wi254Entry(vault: _home, noteId: _noteA, text: 'nas home text'),
          wi254Entry(vault: _recipes, noteId: _noteB, text: 'nas recipes text'),
        ]);
        await store.flush();

        final files = wi254FilesUnder(tmp.dir);
        expect(files, hasLength(2));
        final nas = wi254FilesContaining(tmp.dir, 'nas home text');
        final studio = wi254FilesContaining(tmp.dir, 'studio work text');
        expect(nas, hasLength(1));
        expect(studio, hasLength(1));
        expect(nas.single.path, isNot(studio.single.path));
        expect(
          wi254FilesContaining(tmp.dir, 'nas recipes text').single.path,
          nas.single.path,
        );
        expect(p.isWithin(tmp.dir.path, nas.single.path), isTrue);
      },
    );

    test(
      'every field of a queued entry survives a relaunch of the file store',
      () async {
        final tmp = UnsentTempDir.create();
        final since = DateTime(2026, 11, 30, 9, 15, 42, 123);
        final held = wi254Entry(
          vault: _recipes,
          noteId: _noteA,
          title: 'Rye — levain',
          text: 'Line one\nLine «two»\n',
          baseVersion: 12,
          since: since,
          serverName: 'nas',
          sendTitle: 'Rye — levain',
          heldStatus: SaveStatus.conflict,
          heldMessage: 'update failed: version conflict',
          baseText: 'Line one\n',
          baseTitle: 'Rye',
        );
        final today = wi254Entry(
          vault: _home,
          noteId: 'virtual-today:$wi254Today',
          title: wi254Today,
          text: 'Morning pages',
          baseVersion: null,
          since: since.add(const Duration(minutes: 1)),
        );
        final store = tmp.open();
        await store.writeEntries(_nasId, [held, today]);
        await store.flush();

        final loaded = (await tmp.open().load()).entries;

        expect(loaded, hasLength(2));
        final a = loaded.first;
        expect(a.vault, _recipes);
        expect(a.save.noteId, _noteA);
        expect(a.save.title, 'Rye — levain');
        expect(a.save.text, 'Line one\nLine «two»\n');
        expect(a.save.baseVersion, 12);
        expect(a.save.since.isAtSameMomentAs(since), isTrue);
        expect(a.save.serverName, 'nas');
        expect(a.sendTitle, 'Rye — levain');
        expect(a.heldStatus, SaveStatus.conflict);
        expect(a.heldMessage, 'update failed: version conflict');
        expect(a.baseText, 'Line one\n');
        expect(a.baseTitle, 'Rye');
        final b = loaded.last;
        expect(b.vault, _home);
        expect(b.save.noteId, 'virtual-today:$wi254Today');
        expect(b.save.baseVersion, isNull);
        expect(b.heldStatus, isNull);
        expect(b.heldMessage, isNull);
        expect(b.sendTitle, isNull);
        expect(b.baseText, isNull);
        expect(b.baseTitle, isNull);
      },
    );

    test('a draft replaces the earlier draft of its note and removeDraft drops only that draft', () async {
      final tmp = UnsentTempDir.create();
      final store = tmp.open();
      await store.writeDraft(
        wi254Entry(vault: _home, noteId: _noteA, text: 'typed once'),
      );
      await store.writeDraft(
        wi254Entry(vault: _home, noteId: _noteA, text: 'typed twice'),
      );
      await store.writeDraft(
        wi254Entry(vault: _recipes, noteId: _noteA, text: 'other vault'),
      );
      await store.flush();

      final first = await tmp.open().load();
      expect(first.entries, isEmpty);
      expect(
        {for (final d in first.drafts) '${d.vault.vaultName} ${d.save.text}'},
        {'home typed twice', 'recipes other vault'},
      );

      await store.removeDraft(_home, _noteA);
      await store.flush();
      final second = await tmp.open().load();
      expect(_texts(second.drafts), ['other vault']);
    });
  });

  group('AC2 an unreadable queue file is set aside and never overwritten', () {
    test('a queue file that fails to decode partway loads nothing and a later write leaves it set aside whole', () async {
      final tmp = UnsentTempDir.create();
      final json = await _seedServer(tmp, _nasId, _home);
      final entries = json['entries']! as List<Object?>;
      (entries[1]! as Map<String, Object?>)['heldStatus'] = 'notAStatus';
      _overwriteQueue(tmp, _nasId, json);
      final damaged = File(_queuePathOf(tmp.dir, _nasId)).readAsStringSync();

      final relaunched = tmp.open();
      final loaded = await relaunched.load();

      expect(loaded.entries, isEmpty, reason: 'not loaded in part');
      expect(loaded.drafts, isEmpty);
      expect(loaded.photos, isEmpty);
      final bad = File('${_queuePathOf(tmp.dir, _nasId)}.bad');
      expect(bad.existsSync(), isTrue);
      expect(bad.readAsStringSync(), damaged);
      expect(File(_queuePathOf(tmp.dir, _nasId)).existsSync(), isFalse);

      await relaunched.writeEntries(_nasId, [
        wi254Entry(vault: _home, noteId: _noteC, text: 'fresh text'),
      ]);
      await relaunched.writeDraft(
        wi254Entry(vault: _home, noteId: _noteB, text: 'fresh draft'),
      );
      await relaunched.flush();

      expect(bad.readAsStringSync(), damaged, reason: 'never overwritten');
      final again = await tmp.open().load();
      expect(_texts(again.entries), ['fresh text']);
      expect(_texts(again.drafts), ['fresh draft']);
      expect(
        wi254FilesUnder(Directory(p.join(tmp.dir.path, 'photos'))),
        hasLength(1),
        reason: 'the photo bytes file is kept for the set aside record',
      );
    });

    for (final (name, make) in <(String, Object Function(Map<String, Object?>))>[
      (
        'a queue file of another format version is set aside and not loaded',
        (json) => {...json, 'format': 2},
      ),
      (
        'a queue file with no format version is set aside and not loaded',
        (json) => {...json}..remove('format'),
      ),
      (
        'a queue file that is not JSON is set aside and not loaded',
        (json) => '{"format": 1, "entries": [',
      ),
      (
        'a queue file holding an entry of another server is set aside and not loaded',
        (json) {
          final copy = {...json};
          final entries = [...(copy['entries']! as List<Object?>)];
          entries[0] = {
            ...(entries[0]! as Map<String, Object?>),
            'server': 'other-id',
          };
          copy['entries'] = entries;
          return copy;
        },
      ),
      (
        'a queue file with a photo path outside the store is set aside and not loaded',
        (json) {
          final copy = {...json};
          final photos = [...(copy['photos']! as List<Object?>)];
          photos[0] = {
            ...(photos[0]! as Map<String, Object?>),
            'file': '../outside.jpg',
          };
          copy['photos'] = photos;
          return copy;
        },
      ),
    ]) {
      test(name, () async {
        final tmp = UnsentTempDir.create();
        final json = await _seedServer(tmp, _nasId, _home);
        _overwriteQueue(tmp, _nasId, make(json));
        final damaged = File(_queuePathOf(tmp.dir, _nasId)).readAsStringSync();

        final loaded = await tmp.open().load();

        expect(loaded.entries, isEmpty);
        expect(loaded.drafts, isEmpty);
        expect(loaded.photos, isEmpty);
        expect(_queueNames(tmp.dir), ['queue-${_hex(_nasId)}.json.bad']);
        expect(
          File('${_queuePathOf(tmp.dir, _nasId)}.bad').readAsStringSync(),
          damaged,
        );
      });
    }

    test(
      'a queue file named for another server is set aside and not loaded',
      () async {
        final tmp = UnsentTempDir.create();
        await _seedServer(tmp, _nasId, _home);
        final wrong = _queuePathOf(tmp.dir, 'other-id');
        File(_queuePathOf(tmp.dir, _nasId)).renameSync(wrong);

        final loaded = await tmp.open().load();

        expect(loaded.entries, isEmpty);
        expect(_queueNames(tmp.dir), ['queue-${_hex('other-id')}.json.bad']);
      },
    );

    test(
      'an unreadable file is set aside next to a readable one that still loads',
      () async {
        final tmp = UnsentTempDir.create();
        await _seedServer(tmp, _nasId, _home);
        final studio = await _seedServer(tmp, wi254StudioId, _studio);
        studio['format'] = 9;
        _overwriteQueue(tmp, wi254StudioId, studio);

        final loaded = await tmp.open().load();

        expect(_texts(loaded.entries), ['first queued', 'second queued']);
        expect(_ids(loaded.drafts), [_noteC]);
        expect(_queueNames(tmp.dir), [
          'queue-${_hex(_nasId)}.json',
          'queue-${_hex(wi254StudioId)}.json.bad',
        ]);
      },
    );

    test('a second unreadable file of one server is set aside under a new name and the first is kept', () async {
      final tmp = UnsentTempDir.create();
      await _seedServer(tmp, _nasId, _home);
      _overwriteQueue(tmp, _nasId, 'first damage');
      final first = tmp.open();
      await first.load();
      await first.writeEntries(_nasId, [
        wi254Entry(vault: _home, noteId: _noteA, text: 'new text'),
      ]);
      await first.flush();
      _overwriteQueue(tmp, _nasId, 'second damage');

      await tmp.open().load();

      final base = _queuePathOf(tmp.dir, _nasId);
      expect(File('$base.bad').readAsStringSync(), 'first damage');
      expect(File('$base.bad1').readAsStringSync(), 'second damage');
      expect(File(base).existsSync(), isFalse);
    });

    test('a file that cannot be set aside is kept and every write to its server fails until it can', () async {
      final tmp = UnsentTempDir.create();
      await _seedServer(tmp, _nasId, _home);
      _overwriteQueue(tmp, _nasId, 'damaged beyond reading');
      final base = _queuePathOf(tmp.dir, _nasId);
      // A folder in the way of the .bad name makes the rename fail.
      final blocker = Directory('$base.bad')..createSync();
      final store = tmp.open();

      expect((await store.load()).entries, isEmpty);
      await expectLater(
        store.writeEntries(_nasId, [
          wi254Entry(vault: _home, noteId: _noteA, text: 'must not land'),
        ]),
        throwsA(isA<FileSystemException>()),
      );
      expect(File(base).readAsStringSync(), 'damaged beyond reading');

      blocker.deleteSync();
      await store.writeEntries(_nasId, [
        wi254Entry(vault: _home, noteId: _noteA, text: 'lands now'),
      ]);
      await store.flush();

      expect(File('$base.bad').readAsStringSync(), 'damaged beyond reading');
      expect(_texts((await tmp.open().load()).entries), ['lands now']);
    });

    test('removeServer deletes that server set aside files and keeps another server set aside file', () async {
      final tmp = UnsentTempDir.create();
      await _seedServer(tmp, _nasId, _home);
      await _seedServer(tmp, wi254StudioId, _studio);
      _overwriteQueue(tmp, _nasId, 'damaged');
      _overwriteQueue(tmp, wi254StudioId, 'damaged too');
      final store = tmp.open();
      await store.load();
      // A second set aside file of nas.
      await store.writeEntries(_nasId, [
        wi254Entry(vault: _home, noteId: _noteA, text: 'again'),
      ]);
      await store.flush();
      _overwriteQueue(tmp, _nasId, 'damaged again');
      final second = tmp.open();
      await second.load();
      expect(_queueNames(tmp.dir), [
        'queue-${_hex(_nasId)}.json.bad',
        'queue-${_hex(_nasId)}.json.bad1',
        'queue-${_hex(wi254StudioId)}.json.bad',
      ]);

      await second.removeServer(_nasId);
      await second.flush();

      expect(_queueNames(tmp.dir), ['queue-${_hex(wi254StudioId)}.json.bad']);
    });
  });

  group('AC11 UnsentPhoto records and bytes files', () {
    test(
      'addPhoto writes its bytes file and record before it returns',
      () async {
        final tmp = UnsentTempDir.create();
        final store = tmp.open();
        final bytes = _jpeg(7);

        final photo = await store.addPhoto(
          vault: _recipes,
          name: 'IMG-20261130-091500.jpg',
          sha256: _sha(7),
          bytes: bytes,
        );

        // No flush: both are on disk once addPhoto completes.
        expect(photo.vault, _recipes);
        expect(photo.name, 'IMG-20261130-091500.jpg');
        expect(photo.sha256, _sha(7));
        expect(p.isWithin(tmp.dir.path, photo.bytesPath), isTrue);
        expect(File(photo.bytesPath).existsSync(), isTrue);
        expect(File(photo.bytesPath).readAsBytesSync(), bytes);
        final relaunched = tmp.open();
        final loaded = (await relaunched.load()).photos;
        expect(loaded, hasLength(1));
        expect(loaded.single.vault, _recipes);
        expect(loaded.single.name, 'IMG-20261130-091500.jpg');
        expect(loaded.single.sha256, _sha(7));
        expect(loaded.single.bytesPath, photo.bytesPath);
        expect(await relaunched.readPhotoBytes(loaded.single), bytes);
      },
    );

    test('removePhoto drops the photo record and its bytes file', () async {
      final tmp = UnsentTempDir.create();
      final store = tmp.open();
      final kept = await store.addPhoto(
        vault: _home,
        name: 'IMG-20261130-091500.jpg',
        sha256: _sha(1),
        bytes: _jpeg(1),
      );
      final dropped = await store.addPhoto(
        vault: _home,
        name: 'IMG-20261130-091500-2.jpg',
        sha256: _sha(2),
        bytes: _jpeg(2),
      );
      expect(File(dropped.bytesPath).existsSync(), isTrue);

      await store.removePhoto(dropped);
      await store.flush();

      expect(File(dropped.bytesPath).existsSync(), isFalse);
      expect(File(kept.bytesPath).existsSync(), isTrue);
      final loaded = (await tmp.open().load()).photos;
      expect([for (final ph in loaded) ph.name], ['IMG-20261130-091500.jpg']);
    });
  });

  group('AC12 removeServer in the store', () {
    test('removeServer drops that server entries drafts photo records and bytes files and keeps other servers', () async {
      final tmp = UnsentTempDir.create();
      final store = tmp.open();
      await store.writeEntries(_nasId, [
        wi254Entry(vault: _home, noteId: _noteA, text: 'nas edit'),
      ]);
      await store.writeEntries(wi254StudioId, [
        wi254Entry(vault: _studio, noteId: _noteB, text: 'studio edit'),
      ]);
      await store.writeDraft(
        wi254Entry(vault: _home, noteId: _noteC, text: 'nas draft'),
      );
      await store.writeDraft(
        wi254Entry(vault: _studio, noteId: _noteC, text: 'studio draft'),
      );
      final nasPhoto = await store.addPhoto(
        vault: _recipes,
        name: 'IMG-20261130-091500.jpg',
        sha256: _sha(3),
        bytes: _jpeg(3),
      );
      final studioPhoto = await store.addPhoto(
        vault: _studio,
        name: 'IMG-20261130-091501.jpg',
        sha256: _sha(4),
        bytes: _jpeg(4),
      );

      await store.removeServer(_nasId);
      await store.flush();

      expect(File(studioPhoto.bytesPath).existsSync(), isTrue);
      expect(nasPhoto.bytesPath, isNotEmpty);
      expect(File(nasPhoto.bytesPath).existsSync(), isFalse);
      expect(File(studioPhoto.bytesPath).readAsBytesSync(), _jpeg(4));
      final loaded = await tmp.open().load();
      expect(_texts(loaded.entries), ['studio edit']);
      expect(_texts(loaded.drafts), ['studio draft']);
      expect(
        [for (final ph in loaded.photos) ph.name],
        ['IMG-20261130-091501.jpg'],
      );
      expect(wi254FilesContaining(tmp.dir, 'nas edit'), isEmpty);
      expect(wi254FilesContaining(tmp.dir, 'nas draft'), isEmpty);
    });
  });

  group('the in memory fake keeps the store contract', () {
    test(
      'the in memory store keeps entries drafts and photos like the file store',
      () async {
        final store = InMemoryUnsentStore();
        await store.writeEntries(_nasId, [
          wi254Entry(vault: _home, noteId: _noteA, text: 'one'),
          wi254Entry(vault: _home, noteId: _noteB, text: 'two'),
        ]);
        await store.writeEntries(_nasId, [
          wi254Entry(vault: _home, noteId: _noteB, text: 'two'),
        ]);
        await store.writeDraft(
          wi254Entry(vault: _home, noteId: _noteC, text: 'drafted'),
        );
        final photo = await store.addPhoto(
          vault: _recipes,
          name: 'IMG-20261130-091500.jpg',
          sha256: _sha(5),
          bytes: _jpeg(5),
        );
        await store.flush();

        final loaded = await store.load();
        expect(_texts(loaded.entries), ['two']);
        expect(_texts(loaded.drafts), ['drafted']);
        expect([for (final ph in loaded.photos) ph.sha256], [_sha(5)]);
        expect(await store.readPhotoBytes(photo), _jpeg(5));

        await store.removeServer(_nasId);
        final empty = await store.load();
        expect(empty.entries, isEmpty);
        expect(empty.drafts, isEmpty);
        expect(empty.photos, isEmpty);
      },
    );
  });

  group('WI 366 mind map view state in the queue file', () {
    /// The keys a v0.11 queue entry holds, in order.
    const v011Keys = [
      'server',
      'vault',
      'noteId',
      'title',
      'text',
      'baseVersion',
      'sinceUs',
      'sinceUtc',
      'serverName',
      'sendTitle',
      'heldStatus',
      'heldMessage',
      'baseText',
      'baseTitle',
    ];

    QueuedSave mapEntry({
      required String noteId,
      Map<String, Object?>? mindMap,
      Map<String, Object?>? baseMindMap,
    }) => QueuedSave(
      vault: _home,
      save: PendingSave(
        noteId: noteId,
        title: 'Trip plan',
        text: 'Getting there\nWhere to stay\n',
        baseVersion: 3,
        since: wi254Start,
        serverName: 'nas',
      ),
      sendTitle: 'Trip plan',
      baseText: 'Getting there\nWhere to stay\n',
      baseTitle: 'Trip plan',
      mindMap: mindMap,
      baseMindMap: baseMindMap,
    );

    test('an entry and a draft with mindMap and baseMindMap round trip through the queue file', () async {
      final tmp = UnsentTempDir.create();
      final store = tmp.open();
      final fold = <String, Object?>{
        'layout': 'balanced',
        'collapsed': [
          ['Getting there'],
        ],
        'sides': {'Where to stay': 'left'},
      };
      final base = <String, Object?>{'layout': 'balanced'};

      await store.writeEntries(_nasId, [
        mapEntry(noteId: _noteA, mindMap: fold, baseMindMap: base),
      ]);
      await store.writeDraft(
        mapEntry(noteId: _noteB, mindMap: base, baseMindMap: fold),
      );
      await store.flush();

      final loaded = await tmp.open().load();
      expect(_ids(loaded.entries), [_noteA]);
      expect(loaded.entries.single.mindMap, fold);
      expect(loaded.entries.single.baseMindMap, base);
      expect(loaded.entries.single.save.text, 'Getting there\nWhere to stay\n');
      expect(loaded.drafts.single.save.noteId, _noteB);
      expect(loaded.drafts.single.mindMap, base);
      expect(loaded.drafts.single.baseMindMap, fold);
    });

    test('a text entry writes exactly the v0.11 keys and a map entry adds only its non-null view state keys in a format 1 file', () async {
      final tmp = UnsentTempDir.create();
      final store = tmp.open();
      final fold = <String, Object?>{
        'collapsed': [
          ['Where to stay'],
        ],
      };

      await store.writeEntries(_nasId, [
        wi254Entry(vault: _home, noteId: _noteA, text: 'plain text'),
        mapEntry(
          noteId: _noteB,
          mindMap: fold,
          baseMindMap: {'layout': 'right'},
        ),
        mapEntry(noteId: _noteC, mindMap: fold),
      ]);
      await store.flush();

      final json = jsonDecode(
        File(_queuePathOf(tmp.dir, _nasId)).readAsStringSync(),
      ) as Map<String, Object?>;
      expect(json['format'], 1);
      final entries = [
        for (final e in json['entries']! as List<Object?>)
          e! as Map<String, Object?>,
      ];
      expect(entries[0].keys.toList(), v011Keys);
      expect(entries[0].containsKey('mindMap'), isFalse);
      expect(entries[0].containsKey('baseMindMap'), isFalse);
      expect(entries[1]['mindMap'], fold);
      expect(entries[1]['baseMindMap'], {'layout': 'right'});
      expect(entries[2]['mindMap'], fold);
      expect(entries[2].containsKey('baseMindMap'), isFalse);
      expect(entries[2].keys.where((k) => !v011Keys.contains(k)).toList(), [
        'mindMap',
      ]);
    });

    test('a v0.11 queue file loads every entry with null view state and sets nothing aside', () async {
      final tmp = UnsentTempDir.create();
      tmp.dir.createSync(recursive: true);
      Map<String, Object?> v011Entry(String noteId, String text) => {
        'server': _nasId,
        'vault': 'home',
        'noteId': noteId,
        'title': 'Plan',
        'text': text,
        'baseVersion': 3,
        'sinceUs': wi254Start.microsecondsSinceEpoch,
        'sinceUtc': false,
        'serverName': 'nas',
        'sendTitle': 'Plan',
        'heldStatus': null,
        'heldMessage': null,
        'baseText': 'old',
        'baseTitle': 'Plan',
      };
      _overwriteQueue(tmp, _nasId, {
        'format': 1,
        'serverId': _nasId,
        'entries': [
          v011Entry(_noteA, 'first queued'),
          v011Entry(_noteB, 'second queued'),
        ],
        'drafts': [v011Entry(_noteC, 'drafted')],
        'photos': <Object?>[],
      });

      final loaded = await tmp.open().load();

      expect(_texts(loaded.entries), ['first queued', 'second queued']);
      expect(_texts(loaded.drafts), ['drafted']);
      for (final q in [...loaded.entries, ...loaded.drafts]) {
        expect(q.mindMap, isNull);
        expect(q.baseMindMap, isNull);
      }
      expect(_queueNames(tmp.dir), ['queue-${_hex(_nasId)}.json']);
    });

    test('an entry whose view state keys are not objects loads with null view state and nothing set aside', () async {
      final tmp = UnsentTempDir.create();
      tmp.dir.createSync(recursive: true);
      Map<String, Object?> entry(String noteId, Map<String, Object?> extra) => {
        'server': _nasId,
        'vault': 'home',
        'noteId': noteId,
        'title': 'Plan',
        'text': 'queued $noteId',
        'baseVersion': 3,
        'sinceUs': wi254Start.microsecondsSinceEpoch,
        'sinceUtc': false,
        'serverName': 'nas',
        'sendTitle': 'Plan',
        'heldStatus': null,
        'heldMessage': null,
        'baseText': 'old',
        'baseTitle': 'Plan',
        ...extra,
      };
      _overwriteQueue(tmp, _nasId, {
        'format': 1,
        'serverId': _nasId,
        'entries': [
          entry(_noteA, {'mindMap': 'folded', 'baseMindMap': 7}),
          entry(_noteB, {
            'mindMap': ['a'],
            'baseMindMap': null,
          }),
          entry(_noteC, {
            'mindMap': {'layout': 'right'},
          }),
        ],
        'drafts': <Object?>[],
        'photos': <Object?>[],
      });

      final loaded = await tmp.open().load();

      expect(_ids(loaded.entries), [_noteA, _noteB, _noteC]);
      expect(loaded.entries[0].mindMap, isNull);
      expect(loaded.entries[0].baseMindMap, isNull);
      expect(loaded.entries[1].mindMap, isNull);
      expect(loaded.entries[1].baseMindMap, isNull);
      expect(loaded.entries[2].mindMap, {'layout': 'right'});
      expect(loaded.entries[2].baseMindMap, isNull);
      expect(_queueNames(tmp.dir), ['queue-${_hex(_nasId)}.json']);
    });
  });
}
