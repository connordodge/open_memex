// WI #206 (A0, D13): the destinations seam's fakes behave like the real
// seams they stand in for: they record every call, answer from the state
// they hold, refuse what the real one refuses, and an unreachable vault
// server is a `DestinationsUnreachable` result on the destinations routes
// (as A3's client answers it).
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/memex_cli.dart';
import 'package:open_memex_app/src/state/backup_models.dart';
import 'package:open_memex_app/src/state/backup_schedule.dart';
import 'package:open_memex_app/src/state/desktop_backup_queue.dart';
import 'package:open_memex_app/src/state/vault_ref.dart';
import 'package:open_memex_app/src/vault_access/hosted/backup.dart';

import '../support/backup_fakes.dart';

final _t1 = DateTime.utc(2026, 11, 9, 9);
const _hosted = HostedVaultRef('srv-1', 'work');
const _local = LocalVaultRef('/Volumes/vaults/notes');

DesktopDestination _dest(String id) => DesktopDestination(
  id: id,
  kind: DesktopDestinationKind.folder,
  path: '/Volumes/usb-disk/$id',
  schedule: const BackupScheduleOff(),
  onlyWhenChanged: true,
  keep: 30,
);

HostedDestinationEntry _entry({String? id, String location = fakeLocationId}) =>
    HostedDestinationEntry(
      id: id,
      locationId: location,
      schedule: BackupScheduleDaily(const BackupWallTime(3, 0)),
      onlyWhenChanged: true,
      keep: 12,
    );

void main() {
  group('FakeHostedBackupApi destinations', () {
    test(
      'FakeHostedBackupApi lists the default destination of an unsaved vault',
      () async {
        final api = FakeHostedBackupApi();

        final r = await api.destinations();

        final body = (r as DestinationsOk).destinations;
        expect(body.saved, isFalse);
        expect(body.revision, 0);
        expect(body.locations.single.path, '/backups');
        expect(body.destinations.single.id, 'default');
        expect(body.destinations.single.path, '/backups/work');
        expect(
          body.destinations.single.schedule,
          const BackupScheduleEveryHours(24),
        );
        expect(api.calls, ['destinations']);
        expect(api.destinationsCalls, 1);
      },
    );

    test(
      'FakeHostedBackupApi saves against the revision and mints ids',
      () async {
        final api = FakeHostedBackupApi();

        final saved = await api.saveDestinations(0, [
          _entry(id: 'default'),
          _entry(),
        ]);
        // The same location twice is refused before anything is written.
        expect(saved, isA<DestinationsInvalid>());
        expect(api.server.revision, 0);

        api.server = fakeServerDestinations(
          locations: const [
            HostedBackupLocation(id: fakeLocationId, path: '/backups'),
            HostedBackupLocation(id: 'loc_2', path: '/mnt/archive'),
          ],
        );
        final ok = await api.saveDestinations(0, [
          _entry(id: 'default'),
          _entry(location: 'loc_2'),
        ]);
        final body = (ok as DestinationsSaved).destinations;
        expect(body.saved, isTrue);
        expect(body.revision, 1);
        expect(body.destinations.map((d) => d.id), ['default', 'dest-1']);
        expect(body.destinations[1].path, '/mnt/archive/work');
        expect(body.destinations[1].keep, 12);
        expect(
          (await api.destinations() as DestinationsOk).destinations,
          same(body),
        );

        // A stale revision is a conflict; an unknown id or location is invalid.
        expect(
          await api.saveDestinations(0, const []),
          isA<DestinationsConflict>(),
        );
        expect(
          await api.saveDestinations(1, [_entry(id: 'nope')]),
          isA<DestinationsInvalid>(),
        );
        expect(
          await api.saveDestinations(1, [_entry(location: 'loc_9')]),
          isA<DestinationsInvalid>(),
        );
        expect(api.saves.map((s) => s.revision), [0, 0, 0, 1, 1]);
        expect(api.server.revision, 1);
      },
    );

    test(
      'FakeHostedBackupApi refuses destinations on a server with no locations',
      () async {
        final api = FakeHostedBackupApi()
          ..server = fakeServerDestinations(locations: const []);
        expect(api.server.destinations, isEmpty);

        final r = await api.saveDestinations(0, [_entry()]);

        expect(
          r,
          isA<DestinationsInvalid>().having(
            (e) => e.code,
            'code',
            'backups_not_configured',
          ),
        );
        expect(
          await api.saveDestinations(0, const []),
          isA<DestinationsSaved>(),
        );
      },
    );

    test('FakeHostedBackupApi runs a destination once at a time', () async {
      final api = FakeHostedBackupApi();

      final first = await api.runDestination('default');
      final again = await api.runDestination('default');
      final missing = await api.runDestination('dest-9');

      expect(first, isA<DestinationRunStarted>());
      expect(
        (first as DestinationRunStarted)
            .destinations
            .destinations
            .single
            .inProgress,
        isTrue,
      );
      expect(again, isA<DestinationRunAlreadyRunning>());
      expect(missing, isA<DestinationRunNotFound>());
      expect(api.runs, ['default', 'default', 'dest-9']);

      api.finishRun(
        'default',
        BackupStatus(lastResult: 'created', lastSuccessAt: _t1),
      );
      final d = (await api.destinations() as DestinationsOk)
          .destinations
          .destinations
          .single;
      expect(d.inProgress, isFalse);
      expect(d.status.lastSuccessAt, _t1);
      expect(await api.runDestination('default'), isA<DestinationRunStarted>());
    });

    test('FakeHostedBackupApi answers unreachable as a result on the destinations routes', () async {
      final api = FakeHostedBackupApi()..goUnreachable();

      expect(await api.destinations(), isA<DestinationsUnreachable>());
      expect(
        await api.saveDestinations(0, const []),
        isA<DestinationsUnreachable>(),
      );
      expect(
        await api.runDestination('default'),
        isA<DestinationsUnreachable>(),
      );
      expect(api.calls, ['destinations', 'saveDestinations', 'runDestination']);

      api.comeBack();
      expect(await api.destinations(), isA<DestinationsOk>());
    });

    test('FakeHostedBackupApi scripts override the stateful answers', () async {
      final api = FakeHostedBackupApi()
        ..destinationsScript.add(const DestinationsServerTooOld())
        ..saveScript.add(const DestinationsVaultGone())
        ..runScript.add(const DestinationRunLocationMissing('gone'));

      expect(await api.destinations(), isA<DestinationsServerTooOld>());
      expect(
        await api.saveDestinations(0, const []),
        isA<DestinationsVaultGone>(),
      );
      expect(
        await api.runDestination('default'),
        isA<DestinationRunLocationMissing>(),
      );
      expect(await api.destinations(), isA<DestinationsOk>());
    });
  });

  group('FakeBackupRunner backupRemote', () {
    test(
      'FakeBackupRunner records backupRemote calls and scripted errors',
      () async {
        final runner = FakeBackupRunner()
          ..scriptBackup(const BackupTooOld())
          ..scriptBackupError(
            const MemexCliTimeout(['backup'], Duration(minutes: 45)),
          );

        final r = await runner.backupRemote(
          serverUrl: 'http://nas.example:7878',
          vaultName: 'work',
          accessToken: 'tok-1',
          destination: '/Volumes/usb-disk/b',
          keep: 14,
          ifChanged: true,
          stateFile: '/var/tmp/om206/work.backup-state.json',
        );
        await expectLater(
          runner.backupRemote(
            serverUrl: 'http://nas.example:7878',
            vaultName: 'work',
            accessToken: 'tok-1',
            destination: '/Volumes/usb-disk/b',
            keep: 14,
            ifChanged: false,
            stateFile: '/var/tmp/om206/work.backup-state.json',
          ),
          throwsA(isA<MemexCliTimeout>()),
        );

        expect(r, const BackupTooOld());
        expect(runner.remoteCalls, hasLength(2));
        expect(runner.backupCalls, isEmpty);
        expect(runner.remoteCalls.first.accessToken, 'tok-1');
        expect(runner.remoteCalls.first.ifChanged, isTrue);
        expect(runner.remoteCalls.first.toString().contains('tok-1'), isFalse);
        expect(runner.inFlight, 0);
      },
    );
  });

  group('FakeBackupStateReader readFile', () {
    test(
      'FakeBackupStateReader reads file entries apart from vault entries',
      () async {
        final reader = FakeBackupStateReader();
        const file = '/var/tmp/om206/work.backup-state.json';
        reader.setFileEntry(
          file,
          '/Volumes/usb-disk/b',
          BackupStatus(lastResult: 'created'),
        );

        expect(
          (await reader.readFile(
            stateFile: file,
            destination: '/Volumes/usb-disk/b',
          ))?.lastResult,
          'created',
        );
        expect(
          await reader.read(
            vaultPath: file,
            destination: '/Volumes/usb-disk/b',
          ),
          isNull,
        );
        reader.clearFileEntry(file, '/Volumes/usb-disk/b');
        expect(
          await reader.readFile(
            stateFile: file,
            destination: '/Volumes/usb-disk/b',
          ),
          isNull,
        );
        expect(reader.fileReads, hasLength(2));
      },
    );
  });

  group('FakeDesktopBackupQueue', () {
    test(
      'FakeDesktopBackupQueue refuses a destination already queued',
      () async {
        final queue = FakeDesktopBackupQueue();
        final ends = <DesktopRunEnd>[];
        queue.runEnds.listen(ends.add);

        expect(
          queue.enqueue(
            DesktopBackupJob(
              vault: _local,
              destination: _dest('a'),
              manual: false,
            ),
          ),
          isTrue,
        );
        expect(
          queue.enqueue(
            DesktopBackupJob(
              vault: _local,
              destination: _dest('a'),
              manual: true,
            ),
          ),
          isFalse,
        );
        expect(
          queue.enqueue(
            DesktopBackupJob(
              vault: _hosted,
              destination: _dest('b'),
              manual: true,
            ),
          ),
          isTrue,
        );
        expect(queue.enqueueCalls, 3);
        expect(queue.enqueued.map((j) => j.destination.id), ['a', 'b']);
        expect(queue.isQueuedOrRunning('a'), isTrue);

        queue.finish(
          'a',
          _t1,
          failure: DestinationFailure(
            code: 'internal',
            at: _t1,
            recorded: false,
          ),
        );

        expect(queue.isQueuedOrRunning('a'), isFalse);
        expect(queue.failureOf('a')?.code, 'internal');
        expect(ends.single.job.destination.id, 'a');
        expect(ends.single.at, _t1);
        expect(
          queue.enqueue(
            DesktopBackupJob(
              vault: _local,
              destination: _dest('a'),
              manual: false,
            ),
          ),
          isTrue,
        );
        queue.finish('a', _t1);
        expect(queue.failureOf('a'), isNull);
        expect(() => queue.finish('z', _t1), throwsStateError);
      },
    );
  });

  group('FakeBackupsController', () {
    test(
      'FakeBackupsController records each call and shows set views',
      () async {
        final c = FakeBackupsController();
        addTearDown(c.dispose);
        final view = VaultBackupsView(vault: _hosted, warningLine: 'x');

        c.setView(view);
        await c.backUpNow(_hosted);
        await c.backUpDestinationNow(_hosted, 'default');
        final saved = await c.saveServerDestinations(
          _hosted,
          revision: 3,
          entries: [_entry()],
        );
        final added = await c.addDesktopDestination(_local, _dest('a'));
        c.updateResult = false;
        final updated = await c.updateDesktopDestination(_local, _dest('a'));
        await c.removeDesktopDestination(_local, 'a');
        c
          ..openSheet(_hosted)
          ..closeSheet(_hosted)
          ..pickerOpened([_hosted, _local]);

        expect(c.viewOf(_hosted), same(view));
        expect(c.viewOf(_local).desktop, isEmpty);
        expect(saved, isA<DestinationsSaved>());
        expect(added, isTrue);
        expect(updated, isFalse);
        expect(c.calls.map((x) => x.method), [
          'backUpNow',
          'backUpDestinationNow',
          'saveServerDestinations',
          'addDesktopDestination',
          'updateDesktopDestination',
          'removeDesktopDestination',
          'openSheet',
          'closeSheet',
          'pickerOpened',
        ]);
        expect(c.callsTo('backUpDestinationNow').single.argument, 'default');
        expect(c.callsTo('pickerOpened').single.argument, [_hosted, _local]);
      },
    );

    test('FakeBackupsController holds back up now until released', () async {
      final c = FakeBackupsController();
      addTearDown(c.dispose);
      final hold = c.holdBackUpNow();
      var done = false;

      final run = c.backUpNow(_hosted).then((_) => done = true);
      await Future<void>.delayed(Duration.zero);
      expect(c.calls, hasLength(1));
      expect(done, isFalse);
      hold.complete();
      await run;
      expect(done, isTrue);
    });
  });
}
