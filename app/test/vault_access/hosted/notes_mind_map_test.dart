// WI #365 (B3, Spec #349 TD8, R74, R76, R77a; rulings D5, D8): the hosted
// half of the mind-map data contract, against INLINE JSON (D5: never the
// `api_v1` fixtures the Rust WIs re-bless).
//
// Pinned wire shapes (under `/vaults/<vault>/api/v1`):
//   GET /notes?limit=N[&role=R]   role sent only when given; rows read `role`
//                                 (absent = null); with `role` the client keeps
//                                 only rows whose role equals it (an older
//                                 server ignores `?role=`).
//   GET /titles?limit=N           rows read `role` (absent = null).
//   PATCH /notes/{note_id}        `mind_map` only when `mindMap` is non-null.
//   GET /unsorted                 rows with role `mind-map` are dropped.
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/vault_access/hosted/notes.dart';
import 'package:open_memex_app/src/vault_access/hosted/topics.dart';

import '../../support/fake_clock.dart';
import '../../support/fake_vault_server.dart';

const _wi365Vault = 'plan';
const _wi365Base = '/vaults/$_wi365Vault/api/v1';

class _Wi365Env {
  _Wi365Env(this.server, this.notes, this.topics);

  final FakeVaultServer server;
  final HostedNotesAccess notes;
  final HostedTopicsAccess topics;

  http.Request get last => server.requests.last;

  /// Answers every GET of [path] (under the vault base), whatever its query,
  /// with [json].
  void answerGet(String path, Object? json) {
    server.onRequest = (request) {
      if (request.method != 'GET' || request.url.path != '$_wi365Base$path') {
        return null;
      }
      return Future.value(fakeJsonResponse(request, 200, json));
    };
  }
}

_Wi365Env _wi365Env() {
  final server = FakeVaultServer();
  final container = ProviderContainer(
    overrides: [
      clockProvider.overrideWithValue(FakeClock()),
      utcOffsetProvider.overrideWithValue(() => Duration.zero),
    ],
  );
  addTearDown(container.dispose);
  final client = server.connect(container);
  return _Wi365Env(
    server,
    HostedNotesAccess(client: client, vaultName: _wi365Vault),
    HostedTopicsAccess(client: client, vaultName: _wi365Vault),
  );
}

Map<String, Object?> _wi365Row(String id, String title, {Object? role}) => {
  'id': id,
  'title': title,
  'snippet': 'About $title',
  'version': 2,
  'updated_at': 1764900000000,
  'role': ?role,
};

void main() {
  group('hosted listNotes role (AC6, AC7)', () {
    test('hosted listNotes with role sends limit and role and without role sends only limit', () async {
      final env = _wi365Env();
      env.answerGet('/notes', {'notes': <Object?>[]});

      await env.notes.listNotes(role: 'mind-map');
      expect(env.last.method, 'GET');
      expect(env.last.url.path, '$_wi365Base/notes');
      expect(env.last.url.queryParameters, {
        'limit': '200',
        'role': 'mind-map',
      });

      await env.notes.listNotes();
      expect(env.last.url.queryParameters, {'limit': '200'});
      expect(env.last.url.queryParameters.containsKey('role'), isFalse);

      await env.notes.listNotes(limit: 5, role: 'topic');
      expect(env.last.url.queryParameters, {'limit': '5', 'role': 'topic'});
    });

    test('hosted listNotes with role keeps only matching rows when an older server ignores the role query', () async {
      final env = _wi365Env();
      env.answerGet('/notes', {
        'notes': [
          _wi365Row('m1', 'Trip ideas', role: 'mind-map'),
          _wi365Row('t1', 'Soil notes', role: 'topic'),
          _wi365Row('n1', 'Loose thought'),
        ],
      });

      final maps = await env.notes.listNotes(role: 'mind-map');

      expect(maps.map((n) => n.id), ['m1']);
      expect(maps.single.role, 'mind-map');
      expect(maps.single.title, 'Trip ideas');
      expect(maps.single.snippet, 'About Trip ideas');
      expect(maps.single.version, 2);
      expect(maps.single.updatedAt, 1764900000000);
    });

    test('hosted listNotes without role keeps every row and reads each role or null', () async {
      final env = _wi365Env();
      env.answerGet('/notes', {
        'notes': [
          _wi365Row('m1', 'Trip ideas', role: 'mind-map'),
          _wi365Row('t1', 'Soil notes', role: 'topic'),
          _wi365Row('n1', 'Loose thought'),
          {..._wi365Row('x1', 'Explicit null'), 'role': null},
        ],
      });

      final all = await env.notes.listNotes();

      expect(all.map((n) => n.id), ['m1', 't1', 'n1', 'x1']);
      expect(all.map((n) => n.role), ['mind-map', 'topic', null, null]);
    });
  });

  group('hosted allTitles role (AC8)', () {
    test(
      'hosted allTitles reads role from each row and null when absent',
      () async {
        final env = _wi365Env();
        env.answerGet('/titles', {
          'titles': [
            {
              'id': 'm1',
              'title': 'Trip ideas',
              'updated_at': 3,
              'role': 'mind-map',
            },
            {
              'id': 'd1',
              'title': '2026-12-04',
              'updated_at': 2,
              'role': 'daily',
            },
            {'id': 'n1', 'title': 'Loose thought', 'updated_at': 1},
            {
              'id': 'x1',
              'title': 'Explicit null',
              'updated_at': 0,
              'role': null,
            },
          ],
        });

        final titles = await env.notes.allTitles();

        expect(env.last.url.path, '$_wi365Base/titles');
        expect(titles.map((t) => t.id), ['m1', 'd1', 'n1', 'x1']);
        expect(titles.map((t) => t.role), ['mind-map', 'daily', null, null]);
      },
    );
  });

  group('hosted updateNote mindMap (AC9)', () {
    test('hosted updateNote sends mind_map in the PATCH body only when a mind map is given', () async {
      final env = _wi365Env();
      env.server.route(
        'PATCH',
        '$_wi365Base/notes/n-9',
        json: {'note_id': 'n-9', 'version': 4, 'updated_at': 1764900000009},
      );

      final result = await env.notes.updateNote(
        noteId: 'n-9',
        expectedVersion: 3,
        contentMd: '- Central\n',
        mindMap: {
          'collapsed': [<int>[]],
        },
      );

      expect(result.version, 4);
      expect(env.last.method, 'PATCH');
      expect(env.last.url.path, '$_wi365Base/notes/n-9');
      expect(env.last.body, contains('"mind_map":{"collapsed":[[]]}'));
      expect(jsonDecode(env.last.body), {
        'expected_version': 3,
        'content_md': '- Central\n',
        'mind_map': {
          'collapsed': [<Object?>[]],
        },
      });

      await env.notes.updateNote(
        noteId: 'n-9',
        expectedVersion: 4,
        contentMd: '- Central\n  - Branch\n',
      );

      final plain = jsonDecode(env.last.body) as Map<String, Object?>;
      expect(plain, {
        'expected_version': 4,
        'content_md': '- Central\n  - Branch\n',
      });
      expect(plain.containsKey('mind_map'), isFalse);
    });

    test('hosted updateNote sends an empty mind map object as given', () async {
      final env = _wi365Env();
      env.server.route(
        'PATCH',
        '$_wi365Base/notes/n-9',
        json: {'note_id': 'n-9', 'version': 2, 'updated_at': 1764900000009},
      );

      await env.notes.updateNote(
        noteId: 'n-9',
        expectedVersion: 1,
        title: 'Trip ideas',
        contentMd: '',
        noRenameLinks: true,
        mindMap: const {},
      );

      expect(jsonDecode(env.last.body), {
        'expected_version': 1,
        'title': 'Trip ideas',
        'content_md': '',
        'no_rename_links': true,
        'mind_map': <String, Object?>{},
      });
    });
  });

  group('hosted getNote mind map (AC10)', () {
    test('a hosted getNote of a map reads its mind map from the frontmatter object', () async {
      final env = _wi365Env();
      env.server.route(
        'GET',
        '$_wi365Base/notes/m1',
        json: {
          'note_id': 'm1',
          'title': 'Trip ideas',
          'content_md': '- Coast\n',
          'frontmatter': {
            'role': 'mind-map',
            'mind_map': {'layout': 'right'},
          },
          'version': 2,
          'created_at': 1764900000000,
          'updated_at': 1764900000001,
          'tags': <String>[],
        },
      );

      final note = await env.notes.getNote('m1');

      expect(note!.role, 'mind-map');
      expect(note.mindMap, {'layout': 'right'});
    });
  });

  group('hosted unsorted (AC11)', () {
    test(
      'hosted unsortedNotes drops a mind-map row an older server still lists',
      () async {
        final env = _wi365Env();
        env.server.route(
          'GET',
          '$_wi365Base/unsorted',
          json: {
            'notes': [
              {'note_id': 'm1', 'title': 'Trip ideas', 'role': 'mind-map'},
              {'note_id': 't1', 'title': 'Soil notes', 'role': 'topic'},
              {'note_id': 'n1', 'title': 'Loose thought', 'role': null},
            ],
          },
        );

        final rows = await env.topics.unsortedNotes();

        expect(rows.map((r) => r.noteId).toSet(), {'t1', 'n1'});
        expect(
          {for (final r in rows) r.noteId: r.role},
          {'t1': 'topic', 'n1': null},
        );
      },
    );
  });
}
