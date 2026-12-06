// WI #365 (B3, Spec #349 TD8, R74, R76, R77a; rulings D5, D8): the local
// half of the mind-map data contract.
//
// - `VaultDb.listNotes({limit, role})` / `allTitles()` read the frontmatter
//   role (`CASE WHEN json_valid(frontmatter) THEN json_extract(...) END`) and
//   fill `role` only when it is a string; `role:` filters in SQL, newest
//   `updated_at` first, `LIMIT` as today. `LocalNotesAccess` passes through.
// - `MemexCli.updateNote(mindMap:)` appends `--mind-map-json <jsonEncode>`
//   only when `mindMap` is non-null; otherwise the argv is exactly today's.
// - `Note.mindMap`: the frontmatter `mind_map` when it is a JSON object.
// - Local Unsorted leaves out `role: mind-map` notes.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/db.dart';
import 'package:open_memex_app/src/db/topics_reads.dart';
import 'package:open_memex_app/src/vault_access/local/local_vault_access.dart';

import '../support/daily_seed.dart';
import '../support/fake_vault_db.dart';
import '../support/vault_access_writes.dart';

const _wi365Vault = '/vaults/My Vault';

FakeVaultDb _wi365Db() {
  final db = FakeVaultDb.v5();
  addTearDown(db.close);
  return db;
}

/// Two maps, a topic note, a role-less note and an invalid-JSON note, each
/// with its own `updated_at` (unix ms), in no Smart Folder.
FakeVaultDb _wi365MixedVault() {
  final db = _wi365Db();
  db.seedNote(
    id: 'map-old',
    title: 'Garden plan',
    content: '- Beds\n- Paths\n',
    role: 'mind-map',
    updatedAt: 1764900001000,
  );
  db.seedNote(
    id: 'topic-1',
    title: 'Soil notes',
    content: 'Loam drains well.',
    role: 'topic',
    updatedAt: 1764900002000,
  );
  db.seedNote(
    id: 'map-new',
    title: 'Trip ideas',
    content: '- Coast\n- Hills\n',
    role: 'mind-map',
    updatedAt: 1764900003000,
  );
  db.seedNote(
    id: 'plain-1',
    title: 'Loose thought',
    content: 'Buy twine.',
    updatedAt: 1764900004000,
  );
  db.seedNote(
    id: 'broken-1',
    title: 'Broken frontmatter',
    content: 'Still readable.',
    frontmatter: 'not json{',
    updatedAt: 1764900005000,
  );
  return db;
}

Note _wi365Note(String frontmatter) => Note(
  id: 'n-${frontmatter.length}',
  title: 'Trip ideas',
  contentMd: '- Central\n',
  frontmatter: frontmatter,
  version: 1 + frontmatter.length % 3,
  createdAt: 1764900000000,
  updatedAt: 1764900000000 + frontmatter.length,
  tags: ['plan'],
);

void main() {
  group('local listNotes role (AC1, AC2, AC3)', () {
    test('local listNotes with role mind-map returns only the maps newest first and listNotes returns all five with roles', () async {
      final db = _wi365MixedVault();
      final notes = LocalVaultAccess(vaultPath: _wi365Vault, db: db).notes;

      final maps = await notes.listNotes(role: 'mind-map');
      expect(maps.map((n) => n.id), ['map-new', 'map-old']);
      expect(maps.map((n) => n.role), ['mind-map', 'mind-map']);
      expect(maps.first.title, 'Trip ideas');
      expect(maps.first.updatedAt, 1764900003000);

      final all = await notes.listNotes();
      expect(all.map((n) => n.id), [
        'broken-1',
        'plain-1',
        'map-new',
        'topic-1',
        'map-old',
      ]);
      expect(all.map((n) => n.role), [
        null,
        null,
        'mind-map',
        'topic',
        'mind-map',
      ]);

      // VaultDb answers the same as the access layer.
      expect(db.listNotes(role: 'mind-map').map((n) => n.id), [
        'map-new',
        'map-old',
      ]);
    });

    test(
      'local listNotes with role topic returns only the topic note',
      () async {
        final db = _wi365MixedVault();
        final notes = LocalVaultAccess(vaultPath: _wi365Vault, db: db).notes;

        final topics = await notes.listNotes(role: 'topic');

        expect(topics.map((n) => n.id), ['topic-1']);
        expect(topics.single.role, 'topic');
        expect(await notes.listNotes(role: 'daily'), isEmpty);
      },
    );

    test('local listNotes with limit 1 and role mind-map returns only the newer map', () async {
      final db = _wi365MixedVault();
      final notes = LocalVaultAccess(vaultPath: _wi365Vault, db: db).notes;

      final maps = await notes.listNotes(limit: 1, role: 'mind-map');

      expect(maps.map((n) => n.id), ['map-new']);
      expect(maps.single.role, 'mind-map');
      // The limit applies after the role filter, not before it: the two
      // newest notes overall are not maps.
      expect(
        (await notes.listNotes(limit: 2, role: 'mind-map')).map((n) => n.id),
        ['map-new', 'map-old'],
      );
    });

    test('a numeric frontmatter role reads as null in listNotes and allTitles without throwing', () async {
      final db = _wi365Db();
      db.seedNote(
        id: 'num-role',
        title: 'Numbered',
        frontmatter: '{"role":7}',
        updatedAt: 1764900001000,
      );
      db.seedNote(
        id: 'map-1',
        title: 'Map',
        role: 'mind-map',
        updatedAt: 1764900002000,
      );
      final notes = LocalVaultAccess(vaultPath: _wi365Vault, db: db).notes;

      final all = await notes.listNotes();
      final byId = {for (final n in all) n.id: n};
      expect(byId.keys.toSet(), {'num-role', 'map-1'});
      expect(byId['num-role']!.role, isNull);
      expect(byId['map-1']!.role, 'mind-map');

      final titles = {for (final t in await notes.allTitles()) t.id: t};
      expect(titles['num-role']!.role, isNull);
      expect(titles['map-1']!.role, 'mind-map');

      expect((await notes.listNotes(role: 'mind-map')).map((n) => n.id), [
        'map-1',
      ]);
    });

    test('an array or object frontmatter role reads as null in listNotes and allTitles', () async {
      final db = _wi365Db();
      db.seedNote(
        id: 'arr-role',
        title: 'Listed',
        frontmatter: '{"role":["mind-map"]}',
        updatedAt: 1764900001000,
      );
      db.seedNote(
        id: 'obj-role',
        title: 'Mapped',
        frontmatter: '{"role":{"kind":"mind-map"}}',
        updatedAt: 1764900002000,
      );
      db.seedNote(
        id: 'map-1',
        title: 'Map',
        role: 'mind-map',
        updatedAt: 1764900003000,
      );
      final notes = LocalVaultAccess(vaultPath: _wi365Vault, db: db).notes;

      final byId = {for (final n in await notes.listNotes()) n.id: n};
      expect(byId.keys.toSet(), {'arr-role', 'obj-role', 'map-1'});
      expect(byId['arr-role']!.role, isNull);
      expect(byId['obj-role']!.role, isNull);
      expect(byId['map-1']!.role, 'mind-map');

      final titles = {for (final t in await notes.allTitles()) t.id: t};
      expect(titles['arr-role']!.role, isNull);
      expect(titles['obj-role']!.role, isNull);
      expect(titles['map-1']!.role, 'mind-map');

      expect((await notes.listNotes(role: 'mind-map')).map((n) => n.id), [
        'map-1',
      ]);
    });
  });

  group('local allTitles role (AC4)', () {
    test(
      'local allTitles rows carry the mind-map topic daily or null role',
      () async {
        final db = _wi365MixedVault();
        db.seedDailyNote('2026-12-04', updatedAt: 1764900006000);
        final notes = LocalVaultAccess(vaultPath: _wi365Vault, db: db).notes;

        final titles = await notes.allTitles();

        expect(titles.map((t) => t.id), [
          'daily-2026-12-04',
          'broken-1',
          'plain-1',
          'map-new',
          'topic-1',
          'map-old',
        ]);
        expect(titles.map((t) => t.role), [
          'daily',
          null,
          null,
          'mind-map',
          'topic',
          'mind-map',
        ]);
        expect(db.allTitles().first.role, 'daily');
      },
    );
  });

  group('MemexCli updateNote mindMap (AC5)', () {
    test('updateNote with a mind map sends the mind-map-json flag and its JSON with the body on stdin', () async {
      final cli = vaultAccessSampleCli();

      final result = await cli.updateNote(
        vaultPath: _wi365Vault,
        noteId: 'n-70',
        expectedVersion: 7,
        contentMd: '- Central\n  - Branch\n',
        mindMap: {'layout': 'right'},
      );
      await cli.updateNote(
        vaultPath: _wi365Vault,
        noteId: 'n-70',
        expectedVersion: 7,
        contentMd: '- Central\n  - Branch\n',
      );

      expect(result.version, 8);
      final [withMap, without] = cli.callsFor('update');
      expect(withMap.flag('mind-map-json'), '{"layout":"right"}');
      expect(withMap.stdinBody, '- Central\n  - Branch\n');
      // The flag and its value are the only difference from today's argv.
      final i = withMap.args.indexOf('--mind-map-json');
      expect([
        ...withMap.args.sublist(0, i),
        ...withMap.args.sublist(i + 2),
      ], without.args);
      // Without a mind map the argv is exactly today's.
      expect(without.args, [
        'update',
        '--vault',
        _wi365Vault,
        '--note-id',
        'n-70',
        '--expected-version',
        '7',
      ]);
      expect(without.hasFlag('mind-map-json'), isFalse);
      expect(without.stdinBody, '- Central\n  - Branch\n');
    });

    test(
      'updateNote with an empty or nested mind map still sends it encoded',
      () async {
        final cli = vaultAccessSampleCli();
        final nested = <String, Object?>{
          'layout': 'balanced',
          'collapsed': [
            [0, 1],
            <int>[],
          ],
          'sides': {'0': 'left'},
        };

        await cli.updateNote(
          vaultPath: _wi365Vault,
          noteId: 'n-70',
          expectedVersion: 2,
          contentMd: '',
          mindMap: const {},
        );
        await cli.updateNote(
          vaultPath: _wi365Vault,
          noteId: 'n-70',
          expectedVersion: 3,
          title: 'Trip ideas',
          contentMd: '- Coast\n',
          noRenameLinks: true,
          mindMap: nested,
        );

        final [empty, full] = cli.callsFor('update');
        expect(empty.flag('mind-map-json'), '{}');
        expect(full.flag('mind-map-json'), jsonEncode(nested));
        expect(full.flag('title'), 'Trip ideas');
        expect(full.hasFlag('no-rename-links'), isTrue);
      },
    );

    test(
      'LocalNotesAccess updateNote passes the mind map through to the CLI',
      () async {
        final cli = vaultAccessSampleCli();
        final notes = LocalVaultAccess(vaultPath: _wi365Vault, cli: cli).notes;

        await notes.updateNote(
          noteId: 'n-70',
          expectedVersion: 7,
          contentMd: '- Central\n',
          mindMap: {
            'collapsed': [<int>[]],
          },
        );
        await notes.updateNote(
          noteId: 'n-70',
          expectedVersion: 8,
          contentMd: '- Central\n',
        );

        final [withMap, without] = cli.callsFor('update');
        expect(withMap.flag('mind-map-json'), '{"collapsed":[[]]}');
        expect(withMap.flag('vault'), _wi365Vault);
        expect(without.hasFlag('mind-map-json'), isFalse);
      },
    );
  });

  group('Note.mindMap (AC10)', () {
    test('Note mindMap decodes an object and is null for a missing key a string or invalid JSON', () {
      final map = _wi365Note(
        '{"role":"mind-map","mind_map":{"layout":"right"}}',
      );
      expect(map.mindMap, {'layout': 'right'});
      expect(map.role, 'mind-map');

      expect(_wi365Note('{"role":"mind-map"}').mindMap, isNull);
      expect(_wi365Note('{"mind_map":"right"}').mindMap, isNull);
      expect(_wi365Note('not json{').mindMap, isNull);
    });

    test('Note mindMap is null for a list a null value or a non-object frontmatter', () {
      expect(_wi365Note('{"mind_map":[{"layout":"right"}]}').mindMap, isNull);
      expect(_wi365Note('{"mind_map":null}').mindMap, isNull);
      expect(_wi365Note('{"mind_map":7}').mindMap, isNull);
      expect(_wi365Note('[{"mind_map":{"layout":"right"}}]').mindMap, isNull);
      expect(_wi365Note('').mindMap, isNull);
    });

    test('Note mindMap keeps nested values of the stored object', () {
      final note = _wi365Note(
        jsonEncode({
          'role': 'mind-map',
          'mind_map': {
            'layout': 'balanced',
            'collapsed': [
              [0],
              [1, 2],
            ],
            'sides': {'0': 'left'},
          },
        }),
      );

      expect(note.mindMap, {
        'layout': 'balanced',
        'collapsed': [
          [0],
          [1, 2],
        ],
        'sides': {'0': 'left'},
      });
    });

    test(
      'a local getNote of a map reads its mind map from the frontmatter',
      () async {
        final db = _wi365Db();
        db.seedNote(
          id: 'map-1',
          title: 'Trip ideas',
          content: '- Coast\n',
          frontmatter: '{"role":"mind-map","mind_map":{"layout":"right"}}',
        );
        final notes = LocalVaultAccess(vaultPath: _wi365Vault, db: db).notes;

        final note = await notes.getNote('map-1');

        expect(note!.mindMap, {'layout': 'right'});
      },
    );
  });

  group('local unsorted (AC11)', () {
    test('local unsortedNotes omits a mind map in no Smart Folder and keeps role-less and topic notes', () {
      final db = _wi365MixedVault();

      final rows = db.unsortedNotes();
      final byId = {for (final r in rows) r.noteId: r};

      expect(byId.keys.toSet(), {'topic-1', 'plain-1', 'broken-1'});
      expect(byId['topic-1']!.role, 'topic');
      expect(byId['plain-1']!.role, isNull);
    });
  });
}
