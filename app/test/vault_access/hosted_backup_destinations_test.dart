// WI #210 (A3, Spec #197 R46, R51-R54, R70; rulings D3, D13, D25):
// `ClientHostedBackupApi.destinations()`, `saveDestinations()` and
// `runDestination()` against the fake vault server and W0b's frozen
// `api_v1/backup_destinations` and `api_v1/compat` rows (read per row, by
// response file, never by count). Every outcome is a sealed result: an
// unreachable server, a 401, a 404 `vault_not_found` and a body the app
// cannot read are results too, never thrown.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:open_memex_app/src/state/backup_models.dart';
import 'package:open_memex_app/src/state/backup_schedule.dart';
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/vault_open_hosted.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/vault_access/hosted/backup.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_client.dart';
import 'package:path/path.dart' as p;

import '../support/api_fixtures.dart';
import '../support/fake_clock.dart';
import '../support/fake_vault_server.dart';

const _domain = 'backup_destinations';
const _destinationsPath = '/vaults/seed/api/v1/backup/destinations';
String _runPath(String id) => '$_destinationsPath/$id/run';

const _locA = 'loc_5d0c8e3f1a7b2946';
const _locB = 'loc_b7e41f09c2d8a613';
const _missingId = '01M5F3KXA4C6E8G0J2P4N6R8T0';
const _unknownId = '01M5F3P2R4T6V8X0Z2B4D6F8H0';

DateTime _ms(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);

class _Wi210Env {
  _Wi210Env(this.server, this.container, this.clock);

  final FakeVaultServer server;
  final ProviderContainer container;
  final FakeClock clock;
  int vaultGoneCalls = 0;

  HostedClient client({String? accessToken}) =>
      server.connect(container, accessToken: accessToken);

  ClientHostedBackupApi api({
    String vaultName = seedVaultName,
    String? accessToken,
  }) => ClientHostedBackupApi(
    client: client(accessToken: accessToken),
    vaultName: vaultName,
    onVaultGone: () => vaultGoneCalls++,
  );
}

_Wi210Env _env() {
  final clock = FakeClock();
  final container = ProviderContainer(
    overrides: [
      clockProvider.overrideWithValue(clock),
      utcOffsetProvider.overrideWithValue(() => Duration.zero),
    ],
  );
  addTearDown(container.dispose);
  return _Wi210Env(FakeVaultServer(), container, clock);
}

/// The one row of `api_v1/<domain>` whose response file is [response].
FixtureRow _row(String domain, String response) {
  final rows = [
    for (final row in loadFixtureRows(p.join(apiV1FixturesDir, domain)))
      if (row.response == response) row,
  ];
  expect(rows, hasLength(1), reason: '$domain/$response is one fixture row');
  return rows.single;
}

/// The one row of `api_v1/<domain>` whose request file is [request].
FixtureRow _requestRow(String request) {
  final rows = [
    for (final row in loadFixtureRows(p.join(apiV1FixturesDir, _domain)))
      if (row.request == request) row,
  ];
  expect(rows, hasLength(1), reason: '$_domain/$request is one fixture row');
  return rows.single;
}

/// A server that answers with the one row of `<domain>/<response>`.
_Wi210Env _serving(String response, {String domain = _domain}) {
  final env = _env();
  env.server.serveRows([_row(domain, response)]);
  return env;
}

/// An older vault server (v0.7.x): it serves the legacy `…/backup` routes
/// and has no destinations routes, so they answer 404 `not_found`.
_Wi210Env _tooOldServer() {
  final env = _env();
  env.server.serveDomain('backup');
  env.server.serveRows([_row('compat', 'backup_destinations_not_found.json')]);
  return env;
}

Map<String, Object?> _fixture(String response) =>
    _row(_domain, response).readResponseJson()! as Map<String, Object?>;

/// A deep, mutable copy of [json].
Map<String, Object?> _copy(Map<String, Object?> json) =>
    jsonDecode(jsonEncode(json)) as Map<String, Object?>;

/// [t] as unix ms, checking it is UTC.
int? _wireTime(DateTime? t, String what) {
  if (t == null) return null;
  expect(t.isUtc, isTrue, reason: '$what is a UTC DateTime');
  return t.millisecondsSinceEpoch;
}

/// [view] back in its R51 wire shape, so a parse that drops or changes a
/// field differs from the fixture it came from.
Map<String, Object?> _wire(HostedDestinations view) => {
  'locations': [
    for (final l in view.locations) {'id': l.id, 'path': l.path},
  ],
  'default_keep': view.defaultKeep,
  'time_zone': {
    'name': view.timeZone.name,
    'utc_offset_minutes': view.timeZone.utcOffsetMinutes,
  },
  'saved': view.saved,
  'revision': view.revision,
  'destinations': [
    for (final d in view.destinations)
      {
        'id': d.id,
        'location': d.locationId,
        'path': d.path,
        'schedule': d.schedule.toJson(),
        'only_when_changed': d.onlyWhenChanged,
        'keep': d.keep,
        'in_progress': d.inProgress,
        'last_attempt_at': _wireTime(d.status.lastAttemptAt, 'last_attempt_at'),
        'last_success_at': _wireTime(d.status.lastSuccessAt, 'last_success_at'),
        'last_result': d.status.lastResult,
        'last_error': d.status.lastError,
        'last_file': d.status.lastFile,
        'last_file_created_at': _wireTime(
          d.status.lastFileCreatedAt,
          'last_file_created_at',
        ),
        'last_bytes': d.status.lastBytes,
        'next_run_at': _wireTime(d.nextRunAt, 'next_run_at'),
        'retry_at': _wireTime(d.retryAt, 'retry_at'),
      },
  ],
};

HostedDestinations _view(Object? result) => switch (result) {
  DestinationsOk(:final destinations) => destinations,
  DestinationsSaved(:final destinations) => destinations,
  DestinationRunStarted(:final destinations) => destinations,
  _ => fail('expected a parsed destinations view, got $result'),
};

/// The entries of `put.request.json` (and `put_conflict.request.json` at
/// revision 2), built from run-time values.
List<HostedDestinationEntry> _putEntries() {
  final keep = int.parse('30');
  return [
    HostedDestinationEntry(
      id: 'default',
      locationId: _locA,
      schedule: BackupScheduleDaily(BackupWallTime.parse('03:00')),
      onlyWhenChanged: true,
      keep: keep,
    ),
    HostedDestinationEntry(
      locationId: _locB,
      schedule: const BackupScheduleOff(),
      onlyWhenChanged: keep > 0,
      keep: keep - 18,
    ),
  ];
}

/// The one request [env]'s server got.
http.Request _onlyRequest(_Wi210Env env) {
  expect(env.server.requests, hasLength(1), reason: 'exactly one request');
  return env.server.requests.single;
}

/// The decoded JSON body of the one request [env]'s server got.
Object? _sentJson(_Wi210Env env) =>
    jsonDecode(utf8.decode(_onlyRequest(env).bodyBytes));

Object? _requestFixture(String request) =>
    jsonDecode(utf8.decode(_requestRow(request).readRequestBytes()!));

void main() {
  group('destinations parsing', () {
    test(
      'destinations parses every GET fixture row with no field lost',
      () async {
        final rows = [
          for (final row in loadFixtureRows(p.join(apiV1FixturesDir, _domain)))
            if (row.method == 'GET' && row.status == 200) row,
        ];
        expect(
          rows.map((r) => r.response),
          containsAll(<String>[
            'get_never_saved.json',
            'get_saved.json',
            'get_no_locations.json',
          ]),
        );
        for (final row in rows) {
          final env = _env()..server.serveRows([row]);

          final result = await env.api().destinations();

          expect(result, isA<DestinationsOk>(), reason: row.response);
          expect(
            _wire(_view(result)),
            row.readResponseJson(),
            reason: '${row.response}: every field read as sent',
          );
          expect(env.server.requests, hasLength(1), reason: row.response);
          expect(env.server.requests.single.method, 'GET');
          expect(env.server.requests.single.url.path, _destinationsPath);
        }
      },
    );

    test(
      'destinations reads a saved list with UTC times and int revision',
      () async {
        final env = _serving('get_saved.json');

        final view = _view(await env.api().destinations());

        expect(view.saved, isTrue);
        expect(view.revision, 3);
        expect(view.defaultKeep, 30);
        expect(view.timeZone.name, 'America/Denver');
        expect(view.timeZone.utcOffsetMinutes, -420);
        expect(
          [for (final l in view.locations) (l.id, l.path)],
          [(_locA, '/vaults/.backups'), (_locB, '/backups')],
        );
        expect(view.destinations.map((d) => d.id), [
          'default',
          '01M5F3J8T6W2YB4D7G9K1N3Q5S',
          _missingId,
        ]);

        final first = view.destinations[0];
        expect(first.locationId, _locA);
        expect(first.path, '/vaults/.backups/seed');
        expect(first.schedule, const BackupScheduleDaily(BackupWallTime(3, 0)));
        expect(first.onlyWhenChanged, isTrue);
        expect(first.keep, 30);
        expect(first.inProgress, isFalse);
        expect(first.status.lastAttemptAt, _ms(1794218400000));
        expect(first.status.lastAttemptAt!.isUtc, isTrue);
        expect(first.status.lastSuccessAt, _ms(1794218400000));
        expect(first.status.lastResult, 'created');
        expect(first.status.lastError, isNull);
        expect(
          first.status.lastFile,
          'seed-20261109T100000Z-01M5DK9Z8CWPQGFA893JX9VRZF.memex.zip',
        );
        expect(first.status.lastFileCreatedAt, _ms(1794218400000));
        expect(first.status.lastBytes, 52480);
        expect(first.nextRunAt, _ms(1794304800000));
        expect(first.nextRunAt!.isUtc, isTrue);
        expect(first.retryAt, isNull);

        final second = view.destinations[1];
        expect(
          second.schedule,
          const BackupScheduleWeekly(BackupWeekday.sun, BackupWallTime(4, 30)),
        );
        expect(second.onlyWhenChanged, isFalse);
        expect(second.keep, 12);
        expect(second.status.lastResult, 'backup_destination_unavailable');
        expect(
          second.status.lastError,
          'backup destination unavailable: /backups/seed is not writable',
        );
        expect(second.status.lastAttemptFailed, isTrue);
        expect(second.retryAt, _ms(1794227400000));
        expect(second.retryAt!.isUtc, isTrue);
        expect(second.nextRunAt, _ms(1794742200000));
      },
    );

    test('destinations reads a missing location as the D25 overlay', () async {
      final env = _serving('get_saved.json');

      final view = _view(await env.api().destinations());

      final missing = view.destinations.singleWhere((d) => d.id == _missingId);
      expect(missing.locationId, 'loc_2f9a6c1d8e4b7035');
      expect(
        view.locations.map((l) => l.id),
        isNot(contains('loc_2f9a6c1d8e4b7035')),
      );
      expect(missing.path, '/mnt/old-disk/seed');
      expect(missing.schedule, const BackupScheduleEveryHours(6));
      expect(missing.status.lastResult, 'backup_location_missing');
      expect(
        missing.status.lastError,
        'backup location missing: /mnt/old-disk is not a --backup-dir of this '
        'server',
      );
      expect(missing.status.lastAttemptAt, _ms(1794031200000));
      expect(missing.status.lastSuccessAt, _ms(1794031200000));
      expect(missing.nextRunAt, isNull);
      expect(missing.retryAt, isNull);
    });

    test(
      'destinations reads a never saved vault with its default destination',
      () async {
        final env = _serving('get_never_saved.json');

        final view = _view(await env.api().destinations());

        expect(view.saved, isFalse);
        expect(view.revision, 0);
        final only = view.destinations.single;
        expect(only.id, 'default');
        expect(only.schedule, const BackupScheduleEveryHours(24));
        expect(only.status, const BackupStatus());
        expect(only.status.hasBackup, isFalse);
        expect(only.nextRunAt, _ms(1794225600000));
        expect(only.retryAt, isNull);
      },
    );

    test(
      'destinations reads a server with no locations as an empty list',
      () async {
        final env = _serving('get_no_locations.json');

        final view = _view(await env.api().destinations());

        expect(view.locations, isEmpty);
        expect(view.destinations, isEmpty);
        expect(view.saved, isFalse);
        expect(view.revision, 0);
        expect(view.timeZone.utcOffsetMinutes, -420);
      },
    );

    test('destination bodies carry all four schedule shapes', () async {
      final env = _env()
        ..server.serveRows([_row(_domain, 'get_saved.json')])
        ..server.serveRows([_requestRow('put.request.json')]);
      final api = env.api();

      final got = _view(await api.destinations());
      final saved = _view(await api.saveDestinations(0, _putEntries()));

      expect(
        {
          for (final d in [...got.destinations, ...saved.destinations])
            d.schedule,
        },
        {
          const BackupScheduleOff(),
          const BackupScheduleEveryHours(6),
          const BackupScheduleDaily(BackupWallTime(3, 0)),
          const BackupScheduleWeekly(BackupWeekday.sun, BackupWallTime(4, 30)),
        },
      );
    });

    test(
      'destinations reads a server zone without a TZ name as null',
      () async {
        final body = _copy(_fixture('get_saved.json'));
        (body['time_zone']! as Map<String, Object?>)['name'] = null;
        (body['time_zone']! as Map<String, Object?>)['utc_offset_minutes'] = 0;
        final env = _env()..server.route('GET', _destinationsPath, json: body);

        final view = _view(await env.api().destinations());

        expect(view.timeZone.name, isNull);
        expect(view.timeZone.utcOffsetMinutes, 0);
        expect(view.destinations, hasLength(3));
      },
    );

    test('destinations asks for the vault name given to the api', () async {
      final env = _env();
      env.server.route(
        'GET',
        '/vaults/My%20Vault%20%C3%A9/api/v1/backup/destinations',
        json: _fixture('get_no_locations.json'),
      );

      final result = await env.api(vaultName: 'My Vault é').destinations();

      expect(result, isA<DestinationsOk>());
      expect(_view(result).defaultKeep, 30);
    });

    test('destinations sends the saved server token and no body', () async {
      final env = _serving('get_saved.json');

      await env.api().destinations();

      final request = _onlyRequest(env);
      expect(request.method, 'GET');
      expect(request.headers['authorization'], 'Bearer $fakeServerToken');
      expect(request.body, isEmpty);
    });
  });

  group('transport results', () {
    test(
      'a 404 not_found on destinations says the server is too old',
      () async {
        final env = _env()
          ..server.serveRows([
            _row('compat', 'backup_destinations_not_found.json'),
          ]);

        final result = await env.api().destinations();

        expect(result, isA<DestinationsServerTooOld>());
        expect(
          env.server.requests,
          hasLength(1),
          reason: 'it asked the server',
        );
        expect(env.server.requests.single.method, 'GET');
        expect(env.server.requests.single.url.path, _destinationsPath);
        expect(env.vaultGoneCalls, 0);
      },
    );

    test(
      'a 404 not_found on save and run says the server is too old',
      () async {
        final env = _tooOldServer();
        final api = env.api();

        final saved = await api.saveDestinations(0, _putEntries());
        final run = await api.runDestination('default');

        expect(saved, isA<DestinationsServerTooOld>());
        expect(run, isA<DestinationsServerTooOld>());
        expect(
          [for (final r in env.server.requests) '${r.method} ${r.url.path}'],
          ['PUT $_destinationsPath', 'POST ${_runPath('default')}'],
        );
        expect(env.vaultGoneCalls, 0);
      },
    );

    test('a 404 vault_not_found on each call says the vault is gone', () async {
      final env = _serving('get_saved.json');
      env.server.removeVault('seed');
      final api = env.api();

      expect(await api.destinations(), isA<DestinationsVaultGone>());
      expect(env.vaultGoneCalls, 1);
      expect(
        await api.saveDestinations(3, _putEntries()),
        isA<DestinationsVaultGone>(),
      );
      expect(env.vaultGoneCalls, 2);
      expect(await api.runDestination('default'), isA<DestinationsVaultGone>());
      expect(env.vaultGoneCalls, 3);
      expect(
        [for (final r in env.server.requests) '${r.method} ${r.url.path}'],
        [
          'GET $_destinationsPath',
          'PUT $_destinationsPath',
          'POST ${_runPath('default')}',
        ],
      );
    });

    test(
      'vault_not_found and not_found are told apart on the same api',
      () async {
        final env = _tooOldServer();
        final api = env.api();

        expect(await api.destinations(), isA<DestinationsServerTooOld>());
        env.server.removeVault('seed');
        expect(await api.destinations(), isA<DestinationsVaultGone>());
        expect(env.vaultGoneCalls, 1);
      },
    );

    test('a wrong token says unauthorized on each call', () async {
      final env = _env()
        ..server.serveRows([
          _row(_domain, 'get_saved.json'),
          _requestRow('put.request.json'),
          _row(_domain, 'run_accepted.json'),
        ]);
      final api = env.api(accessToken: 'not-the-token');

      expect(await api.destinations(), isA<DestinationsUnauthorized>());
      expect(
        await api.saveDestinations(0, _putEntries()),
        isA<DestinationsUnauthorized>(),
      );
      expect(
        await api.runDestination('default'),
        isA<DestinationsUnauthorized>(),
      );
      expect(env.server.requests, hasLength(3));
      expect(env.vaultGoneCalls, 0);
    });

    for (final c in [
      (
        'a refused connection is unreachable on each call',
        FakeServerFailure.refused,
      ),
      (
        'a failed host lookup is unreachable on each call',
        FakeServerFailure.hostLookup,
      ),
      (
        'an unreachable network is unreachable on each call',
        FakeServerFailure.networkUnreachable,
      ),
    ]) {
      test(c.$1, () async {
        final env = _env()..server.failure = c.$2;
        final api = env.api();

        expect(await api.destinations(), isA<DestinationsUnreachable>());
        expect(
          await api.saveDestinations(0, _putEntries()),
          isA<DestinationsUnreachable>(),
        );
        expect(
          await api.runDestination('default'),
          isA<DestinationsUnreachable>(),
        );
        expect(
          [for (final r in env.server.requests) '${r.method} ${r.url.path}'],
          [
            'GET $_destinationsPath',
            'PUT $_destinationsPath',
            'POST ${_runPath('default')}',
          ],
        );
      });
    }

    test(
      'a server that never answers is unreachable after 10 seconds',
      () async {
        final env = _env()..server.failure = FakeServerFailure.timeout;
        final api = env.api();
        final outcomes = <Object?>[];
        for (final call in <Future<Object?> Function()>[
          api.destinations,
          () => api.saveDestinations(0, _putEntries()),
          () => api.runDestination('default'),
        ]) {
          unawaited(
            call().then<void>(
              outcomes.add,
              onError: (Object e) => outcomes.add(e),
            ),
          );
        }
        await pumpEventQueue();
        expect(env.server.requests, hasLength(3));
        expect(outcomes, isEmpty, reason: 'nothing before the timeout');

        env.clock.advance(const Duration(seconds: 10));
        await pumpEventQueue();

        expect(outcomes, [
          isA<DestinationsUnreachable>(),
          isA<DestinationsUnreachable>(),
          isA<DestinationsUnreachable>(),
        ]);
      },
    );

    test(
      'a server error is an error result with its code and message',
      () async {
        final env = _env();
        final error = {
          'error': {'code': 'internal', 'message': 'disk on fire'},
        };
        env.server
          ..route('GET', _destinationsPath, status: 500, json: error)
          ..route('PUT', _destinationsPath, status: 500, json: error)
          ..route('POST', _runPath('default'), status: 500, json: error);
        final api = env.api();

        for (final result in [
          await api.destinations(),
          await api.saveDestinations(0, _putEntries()),
          await api.runDestination('default'),
        ]) {
          expect(result, isA<DestinationsError>());
          final e = result as DestinationsError;
          expect(e.code, 'internal');
          expect(e.message, 'disk on fire', reason: 'the server text alone');
        }
      },
    );

    test('a 404 with another code is an error, not a too old server', () async {
      final env = _env();
      env.server.route(
        'GET',
        _destinationsPath,
        status: 404,
        json: {
          'error': {'code': 'something_else', 'message': 'nope'},
        },
      );

      final result = await env.api().destinations();

      expect(result, isA<DestinationsError>());
      expect((result as DestinationsError).code, 'something_else');
      expect(env.vaultGoneCalls, 0);
    });
  });

  group('saveDestinations', () {
    test(
      'saveDestinations sends the revision and entries exactly as R53',
      () async {
        final env = _env()..server.serveDomain(_domain);

        await env.api().saveDestinations(0, _putEntries());

        final request = _onlyRequest(env);
        expect(request.method, 'PUT');
        expect(request.url.path, _destinationsPath);
        expect(request.headers['content-type'], startsWith('application/json'));
        expect(request.headers['authorization'], 'Bearer $fakeServerToken');
        expect(_sentJson(env), _requestFixture('put.request.json'));
        final sent = _sentJson(env)! as Map<String, Object?>;
        final entries = (sent['destinations']! as List).cast<Map>();
        expect(
          entries[1].containsKey('id'),
          isFalse,
          reason: 'a new entry has no id key',
        );
        for (final e in entries) {
          expect(
            e.containsKey('path'),
            isFalse,
            reason: 'the app never sends a path (R13)',
          );
        }
      },
    );

    test('saveDestinations parses 200 into the saved list', () async {
      final env = _env()..server.serveDomain(_domain);

      final result = await env.api().saveDestinations(0, _putEntries());

      expect(result, isA<DestinationsSaved>());
      final view = _view(result);
      expect(_wire(view), _fixture('put_saved.json'));
      expect(view.saved, isTrue);
      expect(view.revision, 1);
      expect(view.destinations[1].id, '01M5F3J8T6W2YB4D7G9K1N3Q5S');
      expect(view.destinations[1].schedule, const BackupScheduleOff());
      expect(view.destinations[1].nextRunAt, isNull);
      expect(env.server.requests.map((r) => r.method), [
        'PUT',
      ], reason: 'the PUT body is the list: no GET after it');
    });

    test('saveDestinations at a stale revision is a conflict', () async {
      final env = _env()..server.serveDomain(_domain);

      final result = await env.api().saveDestinations(2, _putEntries());

      expect(result, isA<DestinationsConflict>());
      expect(_sentJson(env), _requestFixture('put_conflict.request.json'));
      expect(env.server.requests, hasLength(1));
    });

    test(
      'saveDestinations of a bad list is invalid with the server message',
      () async {
        final env = _env()..server.serveDomain(_domain);

        final result = await env.api().saveDestinations(3, [
          HostedDestinationEntry(
            id: 'default',
            locationId: _locA,
            schedule: BackupScheduleDaily(BackupWallTime.parse('03:00')),
            onlyWhenChanged: true,
            keep: 30,
          ),
          const HostedDestinationEntry(
            locationId: _locA,
            schedule: BackupScheduleEveryHours(6),
            onlyWhenChanged: true,
            keep: 30,
          ),
        ]);

        expect(_sentJson(env), _requestFixture('put_invalid.request.json'));
        expect(result, isA<DestinationsInvalid>());
        final invalid = result as DestinationsInvalid;
        expect(invalid.code, 'invalid_argument');
        expect(
          invalid.message,
          'backup destinations 1 and 2 use the same location '
          'loc_5d0c8e3f1a7b2946',
          reason: "the server's text, without the client's label",
        );
      },
    );

    test('saveDestinations on a server without backup dir is invalid not configured', () async {
      final env = _env()..server.serveDomain(_domain);

      final result = await env.api().saveDestinations(0, const [
        HostedDestinationEntry(
          locationId: _locA,
          schedule: BackupScheduleDaily(BackupWallTime(3, 0)),
          onlyWhenChanged: true,
          keep: 30,
        ),
      ]);

      expect(
        _sentJson(env),
        _requestFixture('put_not_configured.request.json'),
      );
      expect(result, isA<DestinationsInvalid>());
      final invalid = result as DestinationsInvalid;
      expect(invalid.code, 'backups_not_configured');
      expect(
        invalid.message,
        'backups are not configured on this vault server; '
        'start it with --backup-dir',
        reason: "the server's text, without the client's label",
      );
    });

    test(
      'saveDestinations of an empty list sends an empty destinations array',
      () async {
        final env = _env();
        env.server.route(
          'PUT',
          _destinationsPath,
          json: _fixture('get_no_locations.json'),
        );

        final result = await env.api().saveDestinations(4, const []);

        expect(_sentJson(env), {'revision': 4, 'destinations': <Object?>[]});
        expect(result, isA<DestinationsSaved>());
      },
    );

    test('saveDestinations sends a weekly and an every hours schedule in the R52 shape', () async {
      final env = _env();
      env.server.route(
        'PUT',
        _destinationsPath,
        json: _fixture('put_saved.json'),
      );

      await env.api().saveDestinations(7, [
        HostedDestinationEntry(
          id: '01M5F3J8T6W2YB4D7G9K1N3Q5S',
          locationId: _locB,
          schedule: BackupScheduleWeekly(
            BackupWeekday.values.byName('sun'),
            BackupWallTime.parse('04:30'),
          ),
          onlyWhenChanged: false,
          keep: 12,
        ),
        HostedDestinationEntry(
          locationId: _locA,
          schedule: BackupScheduleEveryHours(int.parse('8')),
          onlyWhenChanged: true,
          keep: 365,
        ),
      ]);

      expect(_sentJson(env), {
        'revision': 7,
        'destinations': [
          {
            'id': '01M5F3J8T6W2YB4D7G9K1N3Q5S',
            'location': _locB,
            'schedule': {'kind': 'weekly', 'day': 'sun', 'at': '04:30'},
            'only_when_changed': false,
            'keep': 12,
          },
          {
            'location': _locA,
            'schedule': {'kind': 'every_hours', 'hours': 8},
            'only_when_changed': true,
            'keep': 365,
          },
        ],
      });
    });

    test('a 409 with another code on save is not a conflict', () async {
      final env = _env();
      env.server.route(
        'PUT',
        _destinationsPath,
        status: 409,
        json: {
          'error': {'code': 'backup_in_progress', 'message': 'running'},
        },
      );

      final result = await env.api().saveDestinations(0, _putEntries());

      expect(result, isA<DestinationsError>());
      expect((result as DestinationsError).code, 'backup_in_progress');
    });

    test('a 400 with another code on save is an error, not invalid', () async {
      final env = _env();
      env.server.route(
        'PUT',
        _destinationsPath,
        status: 400,
        json: {
          'error': {'code': 'bad_request', 'message': 'malformed json'},
        },
      );

      final result = await env.api().saveDestinations(0, _putEntries());

      expect(result, isA<DestinationsError>());
      expect((result as DestinationsError).code, 'bad_request');
    });
  });

  group('runDestination', () {
    test('runDestination 202 is started with the list', () async {
      final env = _serving('run_accepted.json');

      final result = await env.api().runDestination('default');

      expect(result, isA<DestinationRunStarted>());
      final view = _view(result);
      expect(_wire(view), _fixture('run_accepted.json'));
      final first = view.destinations.first;
      expect(first.id, 'default');
      expect(first.inProgress, isTrue);
      expect(first.nextRunAt, isNull);
      expect(first.retryAt, isNull);
      expect(view.destinations[1].inProgress, isFalse);
      final request = _onlyRequest(env);
      expect(request.method, 'POST');
      expect(request.url.path, _runPath('default'));
      expect(request.headers['authorization'], 'Bearer $fakeServerToken');
      expect(request.body, isEmpty);
    });

    test('runDestination sends one POST and never polls', () async {
      final env = _serving('run_accepted.json');

      await env.api().runDestination('default');

      expect(env.server.requests.map((r) => r.method), ['POST']);
    });

    test('runDestination while it runs says already running', () async {
      final env = _serving('run_in_progress.json');

      final result = await env.api().runDestination('default');

      expect(result, isA<DestinationRunAlreadyRunning>());
      expect(env.server.requests.single.url.path, _runPath('default'));
    });

    test('runDestination of an unknown id says not found', () async {
      final env = _serving('run_not_found.json');

      final result = await env.api().runDestination(_unknownId);

      expect(result, isA<DestinationRunNotFound>());
      expect(env.server.requests.single.url.path, _runPath(_unknownId));
      expect(env.vaultGoneCalls, 0);
    });

    test(
      'runDestination of a missing location says location missing',
      () async {
        final env = _serving('run_location_missing.json');

        final result = await env.api().runDestination(_missingId);

        expect(result, isA<DestinationRunLocationMissing>());
        expect(
          (result as DestinationRunLocationMissing).message,
          'backup location missing: /mnt/old-disk is not a --backup-dir of '
          'this server',
          reason: "the server's text, without the client's label",
        );
        expect(env.server.requests.single.url.path, _runPath(_missingId));
      },
    );

    test('runDestination encodes the id as one path segment', () async {
      final env = _env();
      env.server.route(
        'POST',
        '/vaults/seed/api/v1/backup/destinations/my%20id%2F1/run',
        status: 202,
        json: _fixture('run_accepted.json'),
      );

      final result = await env.api().runDestination('my id/1');

      expect(result, isA<DestinationRunStarted>());
    });

    test('a 409 with another code on run is not already running', () async {
      final env = _env();
      env.server.route(
        'POST',
        _runPath('default'),
        status: 409,
        json: {
          'error': {'code': 'backup_settings_conflict', 'message': 'nope'},
        },
      );

      final result = await env.api().runDestination('default');

      expect(result, isA<DestinationsError>());
      expect((result as DestinationsError).code, 'backup_settings_conflict');
    });

    test(
      'a 404 with another code on run is not destination not found',
      () async {
        final env = _env();
        env.server.route(
          'POST',
          _runPath('default'),
          status: 404,
          json: {
            'error': {'code': 'something_else', 'message': 'nope'},
          },
        );

        final result = await env.api().runDestination('default');

        expect(result, isA<DestinationsError>());
        expect((result as DestinationsError).code, 'something_else');
      },
    );
  });

  group('a body the app cannot read', () {
    Map<String, Object?> saved() => _copy(_fixture('get_saved.json'));
    Map<String, Object?> dest(Map<String, Object?> body, int i) =>
        (body['destinations']! as List)[i] as Map<String, Object?>;

    final cases = <(String, void Function(Map<String, Object?>))>[
      ('revision', (b) => b['revision'] = '3'),
      ('saved', (b) => b['saved'] = 'true'),
      ('default_keep', (b) => b['default_keep'] = '30'),
      ('locations', (b) => b['locations'] = {'id': _locA}),
      ('location id', (b) => ((b['locations']! as List)[0] as Map)['id'] = 7),
      (
        'location path',
        (b) => ((b['locations']! as List)[1] as Map)['path'] = false,
      ),
      ('time_zone', (b) => b['time_zone'] = 'America/Denver'),
      ('time_zone name', (b) => (b['time_zone']! as Map)['name'] = -7),
      (
        'utc_offset_minutes',
        (b) => (b['time_zone']! as Map)['utc_offset_minutes'] = '-420',
      ),
      ('destinations', (b) => b['destinations'] = 'none'),
      ('a destination', (b) => (b['destinations']! as List)[0] = 'default'),
      ('id', (b) => dest(b, 0)['id'] = 1),
      ('location', (b) => dest(b, 0)['location'] = 5),
      ('path', (b) => dest(b, 0)['path'] = false),
      ('schedule', (b) => dest(b, 0)['schedule'] = 'daily'),
      ('schedule kind', (b) => dest(b, 0)['schedule'] = {'kind': 'monthly'}),
      (
        'schedule hours',
        (b) => dest(b, 2)['schedule'] = {'kind': 'every_hours', 'hours': '6'},
      ),
      ('only_when_changed', (b) => dest(b, 0)['only_when_changed'] = 'yes'),
      ('keep', (b) => dest(b, 0)['keep'] = '30'),
      ('in_progress', (b) => dest(b, 0)['in_progress'] = 1),
      ('last_attempt_at', (b) => dest(b, 0)['last_attempt_at'] = '2026-11-09'),
      ('last_success_at', (b) => dest(b, 0)['last_success_at'] = 1.5),
      ('last_result', (b) => dest(b, 0)['last_result'] = 42),
      ('last_error', (b) => dest(b, 1)['last_error'] = ['x']),
      ('last_file', (b) => dest(b, 0)['last_file'] = true),
      ('last_file_created_at', (b) => dest(b, 0)['last_file_created_at'] = '0'),
      ('last_bytes', (b) => dest(b, 0)['last_bytes'] = '52480'),
      ('next_run_at', (b) => dest(b, 1)['next_run_at'] = 'soon'),
      ('retry_at', (b) => dest(b, 1)['retry_at'] = true),
      (
        'next_run_at out of range',
        (b) => dest(b, 0)['next_run_at'] = 9000000000000000,
      ),
      (
        'retry_at out of range',
        (b) => dest(b, 1)['retry_at'] = -9000000000000000,
      ),
    ];

    test('a wrong typed field in a GET body is an error result', () async {
      for (final (field, mutate) in cases) {
        final body = saved();
        mutate(body);
        final env = _env()..server.route('GET', _destinationsPath, json: body);

        final result = await env.api().destinations();

        expect(result, isA<DestinationsError>(), reason: field);
        expect(
          (result as DestinationsError).message,
          isNotEmpty,
          reason: field,
        );
      }
    });

    test(
      'a wrong typed field in a PUT or run body is an error result',
      () async {
        for (final (field, mutate) in cases) {
          final body = saved();
          mutate(body);
          final env = _env();
          env.server
            ..route('PUT', _destinationsPath, json: body)
            ..route('POST', _runPath('default'), status: 202, json: body);
          final api = env.api();

          final saveResult = await api.saveDestinations(3, _putEntries());
          final runResult = await api.runDestination('default');

          expect(saveResult, isA<DestinationsError>(), reason: 'PUT $field');
          expect(runResult, isA<DestinationsError>(), reason: 'run $field');
        }
      },
    );

    test('a body that is not an object is an error result', () async {
      final env = _env();
      env.server
        ..route('GET', _destinationsPath, body: '[]')
        ..route('PUT', _destinationsPath, body: '"saved"')
        ..route('POST', _runPath('default'), status: 202, body: 'null');
      final api = env.api();

      expect(await api.destinations(), isA<DestinationsError>());
      expect(
        await api.saveDestinations(0, _putEntries()),
        isA<DestinationsError>(),
      );
      expect(await api.runDestination('default'), isA<DestinationsError>());
    });

    test('a page that is not a memex server is an error result', () async {
      final env = _env()..server.servesHtml = true;
      final api = env.api();

      expect(await api.destinations(), isA<DestinationsError>());
      expect(
        await api.saveDestinations(0, _putEntries()),
        isA<DestinationsError>(),
      );
      expect(await api.runDestination('default'), isA<DestinationsError>());
      expect(env.server.requests, hasLength(3));
    });

    test('a refusal message never carries the client label', () async {
      final env = _env();
      env.server
        ..route(
          'GET',
          _destinationsPath,
          status: 500,
          json: {
            'error': {'code': 'internal', 'message': 'disk on fire'},
          },
        )
        ..route(
          'PUT',
          _destinationsPath,
          status: 400,
          json: {
            'error': {'code': 'something_else', 'message': 'no way'},
          },
        )
        ..route(
          'POST',
          _runPath('default'),
          status: 409,
          json: {
            'error': {'code': 'something_else', 'message': 'not now'},
          },
        );
      final api = env.api();

      final errors = [
        await api.destinations(),
        await api.saveDestinations(0, _putEntries()),
        await api.runDestination('default'),
      ].cast<DestinationsError>();

      expect(errors.map((e) => e.message), [
        'disk on fire',
        'no way',
        'not now',
      ]);
    });
  });

  group('verify: unpinned contracts of the parser', () {
    Map<String, Object?> saved() => _copy(_fixture('get_saved.json'));
    Map<String, Object?> dest(Map<String, Object?> body, int i) =>
        (body['destinations']! as List)[i] as Map<String, Object?>;

    /// Required keys: removing one, or sending null for it, is a typed error.
    final required = <(String, void Function(Map<String, Object?>, bool))>[
      for (final key in [
        'locations',
        'default_keep',
        'time_zone',
        'saved',
        'revision',
        'destinations',
      ])
        (key, (b, drop) => drop ? b.remove(key) : b[key] = null),
      (
        'utc_offset_minutes',
        (b, drop) => drop
            ? (b['time_zone']! as Map).remove('utc_offset_minutes')
            : (b['time_zone']! as Map)['utc_offset_minutes'] = null,
      ),
      for (final key in ['id', 'path'])
        (
          'location $key',
          (b, drop) => drop
              ? ((b['locations']! as List)[0] as Map).remove(key)
              : ((b['locations']! as List)[0] as Map)[key] = null,
        ),
      for (final key in [
        'id',
        'location',
        'path',
        'schedule',
        'only_when_changed',
        'keep',
        'in_progress',
      ])
        (
          'destination $key',
          (b, drop) => drop ? dest(b, 1).remove(key) : dest(b, 1)[key] = null,
        ),
    ];

    test(
      'a missing or null required field is an error result on each call',
      () async {
        for (final drop in [true, false]) {
          for (final (field, mutate) in required) {
            final body = saved();
            mutate(body, drop);
            final env = _env();
            env.server
              ..route('GET', _destinationsPath, json: body)
              ..route('PUT', _destinationsPath, json: body)
              ..route('POST', _runPath('default'), status: 202, json: body);
            final api = env.api();
            final reason = '${drop ? 'missing' : 'null'} $field';

            for (final result in [
              await api.destinations(),
              await api.saveDestinations(3, _putEntries()),
              await api.runDestination('default'),
            ]) {
              expect(result, isA<DestinationsError>(), reason: reason);
              expect((result as DestinationsError).code, 'internal');
              expect(result.message, isNotEmpty, reason: reason);
            }
          }
        }
      },
    );

    test('unknown keys from a newer server are ignored', () async {
      final body = saved()
        ..['future_top'] = {'a': 1}
        ..['time_zone'] = {
          ...(saved()['time_zone']! as Map<String, Object?>),
          'future_zone': true,
        };
      for (final l in body['locations']! as List) {
        (l as Map)['future_location'] = 'x';
      }
      for (final d in body['destinations']! as List) {
        (d as Map)['future_destination'] = [1, 2];
      }
      final env = _env()
        ..server.route('GET', _destinationsPath, json: body)
        ..server.route('PUT', _destinationsPath, json: body)
        ..server.route('POST', _runPath('default'), status: 202, json: body);
      final api = env.api();

      final views = [
        _view(await api.destinations()),
        _view(await api.saveDestinations(3, _putEntries())),
        _view(await api.runDestination('default')),
      ];

      for (final view in views) {
        expect(_wire(view), _fixture('get_saved.json'));
      }
    });

    test('a missing optional key reads as null', () async {
      final body = saved();
      (body['time_zone']! as Map).remove('name');
      for (final d in body['destinations']! as List) {
        for (final key in [
          'next_run_at',
          'retry_at',
          'last_attempt_at',
          'last_success_at',
          'last_result',
          'last_error',
          'last_file',
          'last_file_created_at',
          'last_bytes',
        ]) {
          (d as Map).remove(key);
        }
      }
      final env = _env()..server.route('GET', _destinationsPath, json: body);

      final view = _view(await env.api().destinations());

      expect(view.timeZone.name, isNull);
      expect(view.destinations, hasLength(3));
      for (final d in view.destinations) {
        expect(d.nextRunAt, isNull);
        expect(d.retryAt, isNull);
        expect(d.status.lastAttemptAt, isNull);
        expect(d.status.lastSuccessAt, isNull);
        expect(d.status.lastResult, isNull);
        expect(d.status.lastError, isNull);
        expect(d.status.lastFile, isNull);
        expect(d.status.lastFileCreatedAt, isNull);
        expect(d.status.lastBytes, isNull);
        expect(d.status.lastAttemptFailed, isFalse);
      }
    });

    test(
      'a time at the edge of DateTime is read and one past it is an error',
      () async {
        final edge = int.parse('8640000000000000');
        Future<DestinationsResult> read(String key, int ms) async {
          final body = saved();
          dest(body, 1)[key] = ms;
          final env = _env()
            ..server.route('GET', _destinationsPath, json: body);
          return env.api().destinations();
        }

        final top = _view(await read('next_run_at', edge));
        expect(top.destinations[1].nextRunAt, _ms(edge));
        expect(top.destinations[1].nextRunAt!.isUtc, isTrue);
        final bottom = _view(await read('retry_at', -edge));
        expect(bottom.destinations[1].retryAt, _ms(-edge));
        expect(await read('next_run_at', edge + 1), isA<DestinationsError>());
        expect(await read('retry_at', -edge - 1), isA<DestinationsError>());
        expect(
          await read('next_run_at', int.parse('9223372036854775807')),
          isA<DestinationsError>(),
        );
        expect(
          await read('retry_at', int.parse('-9223372036854775808')),
          isA<DestinationsError>(),
        );
      },
    );

    test(
      'a destination status mirrors in_progress and has no keep or enabled',
      () async {
        final env = _env();
        env.server.route(
          'POST',
          _runPath('default'),
          status: 202,
          json: _fixture('run_accepted.json'),
        );
        env.server.route('GET', _destinationsPath, json: saved());

        final running = _view(await env.api().runDestination('default'));
        final idle = _view(await env.api().destinations());

        expect(running.destinations[0].inProgress, isTrue);
        expect(running.destinations[0].status.inProgress, isTrue);
        expect(running.destinations[1].status.inProgress, isFalse);
        for (final d in [...running.destinations, ...idle.destinations]) {
          expect(d.status.inProgress, d.inProgress, reason: d.id);
          expect(d.status.keep, isNull, reason: '${d.id}: not --backup-keep');
          expect(d.status.enabled, isNull, reason: d.id);
        }
      },
    );

    test(
      'an unreadable answer has the internal code and names the call',
      () async {
        final env = _env();
        env.server
          ..route('GET', _destinationsPath, body: '[]')
          ..route('PUT', _destinationsPath, body: '"saved"')
          ..route('POST', _runPath('default'), status: 202, body: 'null');
        final api = env.api();

        final results = [
          await api.destinations(),
          await api.saveDestinations(0, _putEntries()),
          await api.runDestination('default'),
        ];

        for (final r in results) {
          expect(r, isA<DestinationsError>());
          expect((r as DestinationsError).code, 'internal');
        }
        final bad = _env();
        bad.server
          ..route('GET', _destinationsPath, json: {'revision': 'x'})
          ..route('PUT', _destinationsPath, json: {'revision': 'x'})
          ..route('POST', _runPath('default'), status: 202, json: {'x': 1});
        final badApi = bad.api();
        final errors = [
          await badApi.destinations(),
          await badApi.saveDestinations(0, _putEntries()),
          await badApi.runDestination('default'),
        ].cast<DestinationsError>();
        expect(errors.map((e) => e.code), ['internal', 'internal', 'internal']);
        expect(errors[0].message, contains('backup destinations failed'));
        expect(errors[1].message, contains('backup destinations save failed'));
        expect(errors[2].message, contains('backup destination run failed'));
      },
    );
  });

  group('hostedBackupApiProvider destinations', () {
    const hosted = HostedVaultRef(fakeServerId, seedVaultName);

    test('hostedBackupApiProvider reaches the destinations routes of the open vault', () async {
      final env = _env()
        ..server.serveRows([
          _row(_domain, 'get_saved.json'),
          _row(_domain, 'run_accepted.json'),
        ]);
      final c = ProviderContainer(
        overrides: [
          clockProvider.overrideWithValue(env.clock),
          utcOffsetProvider.overrideWithValue(() => Duration.zero),
          currentVaultProvider.overrideWith((_) => hosted),
          hostedSessionProvider.overrideWith(
            (_) => HostedSession(hosted, env.client()),
          ),
        ],
      );
      addTearDown(c.dispose);
      final api = c.read(hostedBackupApiProvider)!;

      final got = await api.destinations();
      final run = await api.runDestination('default');

      expect(_view(got).revision, 3);
      expect(run, isA<DestinationRunStarted>());
      expect(
        [for (final r in env.server.requests) '${r.method} ${r.url.path}'],
        ['GET $_destinationsPath', 'POST ${_runPath('default')}'],
      );
    });
  });

  group('legacy routes beside the destinations routes', () {
    test(
      'a too old server still answers the legacy status and start',
      () async {
        final env = _tooOldServer();
        final api = env.api();

        expect(await api.destinations(), isA<DestinationsServerTooOld>());
        final status = await api.status();
        final start = await api.start();

        expect(status, isA<HostedBackupOk>());
        expect(start, isA<HostedBackupOk>());
        expect(
          [for (final r in env.server.requests) '${r.method} ${r.url.path}'],
          [
            'GET $_destinationsPath',
            'GET /vaults/seed/api/v1/backup',
            'POST /vaults/seed/api/v1/backup',
          ],
        );
      },
    );
  });
}
