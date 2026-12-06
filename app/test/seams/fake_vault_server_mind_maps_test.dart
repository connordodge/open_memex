// WI #365 (B3, Spec #349 D5, D6; lesson #304): the fake vault server's
// mind-map additions.
// - `FakeVaultServer(features: [...])` answers `GET /api/v1/info` with that
//   `features` list; without the option the info body has no `features` key
//   (an older server).
// - `GET /vaults/<name>/api/v1/notes?limit=N&role=R` answers 200 with only
//   the rows the `?limit=N` request is served whose `role` is R (an empty
//   `notes` list when none), instead of a 404 for an unmatched query; a
//   request without `role` still matches the fixture rows as before.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_client.dart';
import 'package:path/path.dart' as p;

import '../support/api_fixtures.dart';
import '../support/fake_clock.dart';
import '../support/fake_vault_server.dart';

Future<http.Response> _wi365Get(FakeVaultServer server, String path) async {
  final request = http.Request('GET', Uri.parse('$fakeServerUrl$path'))
    ..headers['authorization'] = 'Bearer ${server.token}';
  return http.Response.fromStream(await server.client.send(request));
}

Map<String, Object?> _wi365Json(http.Response r) =>
    jsonDecode(r.body) as Map<String, Object?>;

/// A fixture domain in a temp dir whose `GET /vaults/seed/api/v1/notes?limit=200`
/// row answers [notes].
String _wi365Domain(List<Map<String, Object?>> notes) {
  final dir = Directory.systemTemp.createTempSync('om365_notes_');
  addTearDown(() => dir.deleteSync(recursive: true));
  File(p.join(dir.path, 'index.json')).writeAsStringSync(
    jsonEncode([
      {
        'method': 'GET',
        'path': '/vaults/seed/api/v1/notes?limit=200',
        'response': 'list.json',
        'status': 200,
      },
    ]),
  );
  File(p.join(dir.path, 'list.json'))
      .writeAsStringSync(jsonEncode({'notes': notes}));
  return dir.path;
}

Map<String, Object?> _wi365Row(String id, {Object? role}) => {
  'id': id,
  'title': 'Note $id',
  'snippet': 'About $id',
  'version': 1,
  'updated_at': 1764900000000,
  'role': ?role,
};

void main() {
  group('info features (AC18)', () {
    test('FakeVaultServer with features answers api v1 info with that list and without it has no features key', () async {
      final withFeatures = FakeVaultServer(features: ['mind_maps'])
        ..serveDomain('server');
      final info = await _wi365Get(withFeatures, '/api/v1/info');
      expect(info.statusCode, 200);
      expect(_wi365Json(info)['features'], ['mind_maps']);
      expect(_wi365Json(info)['api_version'], kApiVersion);
      expect(_wi365Json(info)['server_version'], isA<String>());

      final older = FakeVaultServer()..serveDomain('server');
      final plain = await _wi365Get(older, '/api/v1/info');
      expect(plain.statusCode, 200);
      expect(_wi365Json(plain).containsKey('features'), isFalse);
      expect(_wi365Json(plain)['api_version'], kApiVersion);
    });

    test('the features option reaches probeServer and can be set after the fake is built', () async {
      final server = FakeVaultServer()..serveDomain('server');
      server.features = ['mind_maps', 'canvas_edits'];
      final container = ProviderContainer(
        overrides: [
          clockProvider.overrideWithValue(FakeClock()),
          utcOffsetProvider.overrideWithValue(() => Duration.zero),
        ],
      );
      addTearDown(container.dispose);

      final probe = await server.connect(container).probeServer();

      expect(probe.kind, ServerProbeKind.connected);
      expect(probe.features, ['mind_maps', 'canvas_edits']);
    });

    test('a fake serving attachments answers its built-in info with the features too', () async {
      final server = FakeVaultServer(features: ['mind_maps'])
        ..serveAttachments(seedVaultName);
      final info = await _wi365Get(server, '/api/v1/info');
      expect(_wi365Json(info)['features'], ['mind_maps']);

      final older = FakeVaultServer()..serveAttachments(seedVaultName);
      final plain = await _wi365Get(older, '/api/v1/info');
      expect(_wi365Json(plain).containsKey('features'), isFalse);
    });
  });

  group('role query (AC19)', () {
    test('FakeVaultServer answers a notes role query with only the served rows of that role', () async {
      final server = FakeVaultServer()
        ..serveRows(
          loadFixtureRows(
            _wi365Domain([
              _wi365Row('m1', role: 'mind-map'),
              _wi365Row('t1', role: 'topic'),
              _wi365Row('n1'),
              _wi365Row('m2', role: 'mind-map'),
            ]),
          ),
        );

      final maps = await _wi365Get(
        server,
        '/vaults/seed/api/v1/notes?limit=200&role=mind-map',
      );
      expect(maps.statusCode, 200);
      expect(_wi365Json(maps)['notes'], [
        _wi365Row('m1', role: 'mind-map'),
        _wi365Row('m2', role: 'mind-map'),
      ]);

      final topics = await _wi365Get(
        server,
        '/vaults/seed/api/v1/notes?limit=200&role=topic',
      );
      expect(topics.statusCode, 200);
      expect(
        (_wi365Json(topics)['notes']! as List).map((r) => (r as Map)['id']),
        ['t1'],
      );

      final none = await _wi365Get(
        server,
        '/vaults/seed/api/v1/notes?limit=200&role=daily',
      );
      expect(none.statusCode, 200);
      expect(_wi365Json(none)['notes'], isEmpty);

      // Without role the row still matches as before: every note.
      final all = await _wi365Get(
        server,
        '/vaults/seed/api/v1/notes?limit=200',
      );
      expect(all.statusCode, 200);
      expect((_wi365Json(all)['notes']! as List).length, 4);
    });

    test('FakeVaultServer answers a role query over the notes fixture domain with 200 and its role rows', () async {
      final server = FakeVaultServer()..serveDomain('notes');
      final fixture =
          loadFixtureRows('$apiV1FixturesDir/notes')
                  .firstWhere(
                    (r) => r.path == '/vaults/seed/api/v1/notes?limit=200',
                  )
                  .readResponseJson()!
              as Map<String, Object?>;
      // Whatever roles the fixture rows carry (none today: its list rows have
      // no role key), a role query answers 200 with exactly the rows of that
      // role; the role-bearing rows are pinned by the test above.
      for (final role in ['mind-map', 'topic', 'daily']) {
        final expected = [
          for (final r in fixture['notes']! as List)
            if ((r as Map)['role'] == role) r,
        ];
        final answer = await _wi365Get(
          server,
          '/vaults/seed/api/v1/notes?limit=200&role=$role',
        );
        expect(answer.statusCode, 200, reason: role);
        expect(_wi365Json(answer)['notes'], expected, reason: role);
      }

      final all = await _wi365Get(
        server,
        '/vaults/seed/api/v1/notes?limit=200',
      );
      expect(all.statusCode, 200);
      expect(_wi365Json(all), fixture);
    });
  });
}
