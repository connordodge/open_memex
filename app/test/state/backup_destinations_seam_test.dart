// WI #206 (A0, Spec #197, ruling D13): the destinations seam's contracts.
// The labels and the warning line (R38, R49, R50, D25), the limits and the
// duplicate rule (R5), `DesktopDestination`'s stored JSON (D14), the value
// types every filler compares, and each new seam provider read once with no
// override. Every value is built at run time, so the constructors under test
// really run. Example values are invented (`nas`, `connor@example.com`).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/backup_controller.dart';
import 'package:open_memex_app/src/state/backup_messages.dart';
import 'package:open_memex_app/src/state/backup_models.dart';
import 'package:open_memex_app/src/state/backup_schedule.dart';
import 'package:open_memex_app/src/state/backup_settings_state.dart';
import 'package:open_memex_app/src/state/desktop_backup_queue.dart';
import 'package:open_memex_app/src/state/settings.dart';
import 'package:open_memex_app/src/state/vault_ref.dart';
import 'package:open_memex_app/src/vault_access/hosted/backup.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/backup_fakes.dart';
import '../support/token_store_fakes.dart';

// Unix ms of 2026-11-09 09:00:00 UTC.
const _t1Ms = 1794214800000;
final _t1 = DateTime.fromMillisecondsSinceEpoch(_t1Ms, isUtc: true);

/// Run-time strings: `'nas'` etc. built so no `const` canonicalisation can
/// hide a missing `==`.
String _rt(String s) => String.fromCharCodes(s.codeUnits);

ServerPlace _server(String path, {String? id, String server = 'nas'}) =>
    ServerPlace(
      serverName: _rt(server),
      locationId: _rt(id ?? 'loc_${path.hashCode.toRadixString(16)}'),
      locationPath: _rt(path),
    );

const _google = BackupProvider.googleDrive;

CloudPlace _cloud(BackupProvider provider, {String? account, String? path}) =>
    CloudPlace(
      provider: provider,
      account: account == null ? null : _rt(account),
      path: _rt(path ?? '/Volumes/cloud/${provider.wireId}/Open Memex Backups'),
    );

FolderPlace _folder(String path) => FolderPlace(_rt(path));

/// A row built at run time: [failed] gives it a recorded failure,
/// [waiting] a waiting reason.
DestinationView _row(
  BackupPlace place, {
  bool failed = false,
  String code = 'backup_destination_unavailable',
  DestinationWaiting? waiting,
  String? id,
}) => DestinationView(
  id: _rt(id ?? 'd-${place.hashCode}'),
  place: place,
  schedule: BackupScheduleEveryHours(int.parse('6')),
  onlyWhenChanged: true,
  keep: int.parse('14'),
  status: BackupStatus(
    lastAttemptAt: _t1,
    lastResult: failed ? code : 'created',
  ),
  failure: failed
      ? DestinationFailure(
          code: _rt(code),
          message: _rt('can\'t write'),
          at: _t1,
        )
      : null,
  waiting: waiting,
  dueSince: waiting == null ? null : _t1,
);

DesktopDestination _desktop({
  String id = 'dest-1',
  DesktopDestinationKind kind = DesktopDestinationKind.cloud,
  BackupProvider? provider = _google,
  String? account = 'connor@example.com',
  String path = '/Volumes/cloud/My Drive/Open Memex Backups',
  BackupSchedule? schedule,
  bool onlyWhenChanged = false,
  int keep = 14,
}) => DesktopDestination(
  id: _rt(id),
  kind: kind,
  provider: provider,
  account: account == null ? null : _rt(account),
  path: _rt(path),
  schedule:
      schedule ??
      BackupScheduleWeekly(
        BackupWeekday.sun,
        BackupWallTime(21, int.parse('0')),
      ),
  onlyWhenChanged: onlyWhenChanged,
  keep: keep,
);

Map<String, Object?> _desktopJson({
  Object? kind = 'cloud',
  Object? provider = 'google_drive',
  Object? keep = 14,
  Object? schedule = const {'kind': 'daily', 'at': '03:00'},
}) => {
  'id': 'dest-1',
  'kind': kind,
  'provider': provider,
  'account': 'connor@example.com',
  'path': '/Volumes/cloud/My Drive/Open Memex Backups',
  'schedule': schedule,
  'only_when_changed': true,
  'keep': keep,
};

HostedServerDestination _hostedDest(int i) => HostedServerDestination(
  id: _rt('dest-$i'),
  locationId: _rt('loc_$i'),
  path: _rt('/backups/$i/work'),
  schedule: const BackupScheduleOff(),
  onlyWhenChanged: true,
  keep: 30,
);

void main() {
  // ------------------------------------------------------------------
  // AC1. destinationTitle (R38)
  // ------------------------------------------------------------------
  group('destinationTitle', () {
    test(
      'destinationTitle names a server destination by server and location path',
      () {
        expect(destinationTitle(_server('/backups')), 'nas · /backups');
        expect(
          destinationTitle(_server('/mnt/archive', server: 'Garage NAS')),
          'Garage NAS · /mnt/archive',
        );
      },
    );

    test('destinationTitle names iCloud Drive', () {
      expect(destinationTitle(_cloud(BackupProvider.icloud)), 'iCloud Drive');
    });

    test('destinationTitle names Google Drive with its account', () {
      expect(
        destinationTitle(_cloud(_google, account: 'connor@example.com')),
        'Google Drive · connor@example.com',
      );
    });

    test('destinationTitle names OneDrive with its name', () {
      expect(
        destinationTitle(_cloud(BackupProvider.oneDrive, account: 'Personal')),
        'OneDrive · Personal',
      );
    });

    test(
      'destinationTitle names a chosen folder by its last path component',
      () {
        expect(
          destinationTitle(_folder('/Volumes/usb-disk/backups')),
          'backups',
        );
        expect(destinationTitle(_folder('/Volumes/usb-disk/')), 'usb-disk');
        // A title keeps the name's case.
        expect(
          destinationTitle(_folder('/Volumes/Offsite/My Backups')),
          'My Backups',
        );
      },
    );

    test('destinationTitle names the root folder by its path', () {
      expect(destinationTitle(_folder('/')), '/');
    });

    test('destinationTitle names a cloud folder without an account by its provider', () {
      expect(destinationTitle(_cloud(_google)), 'Google Drive');
      expect(destinationTitle(_cloud(BackupProvider.oneDrive)), 'OneDrive');
    });
  });

  group('destinationRunningLabel', () {
    test('destinationRunningLabel lower-cases cloud providers and drops the account', () {
      expect(
        destinationRunningLabel(_cloud(BackupProvider.icloud)),
        'icloud drive',
      );
      expect(
        destinationRunningLabel(_cloud(_google, account: 'connor@example.com')),
        'google drive',
      );
      expect(
        destinationRunningLabel(
          _cloud(BackupProvider.oneDrive, account: 'Personal'),
        ),
        'onedrive',
      );
    });

    test('destinationRunningLabel keeps a server place as server and location path', () {
      expect(
        destinationRunningLabel(_server('/mnt/archive')),
        'nas · /mnt/archive',
      );
    });

    test('destinationRunningLabel names a chosen folder by its last path component', () {
      expect(
        destinationRunningLabel(_folder('/Volumes/usb-disk/')),
        'usb-disk',
      );
      expect(destinationRunningLabel(_folder('/Volumes/x/offsite')), 'offsite');
    });
  });

  // ------------------------------------------------------------------
  // AC2. backupWarningLine (R49, R50, D25)
  // ------------------------------------------------------------------
  group('backupWarningLine', () {
    test('backupWarningLine names the one failed cloud destination', () {
      expect(
        backupWarningLine([
          _row(_server('/backups')),
          _row(_cloud(_google, account: 'connor@example.com'), failed: true),
          _row(_folder('/Volumes/usb-disk/backups')),
        ]),
        'google drive backup failed',
      );
    });

    test('backupWarningLine names the one failed server destination', () {
      expect(
        backupWarningLine([
          _row(_server('/backups')),
          _row(_server('/mnt/archive'), failed: true),
          _row(_cloud(_google, account: 'connor@example.com')),
        ]),
        'nas · /mnt/archive backup failed',
      );
      // One of one reads the same way.
      expect(
        backupWarningLine([_row(_server('/mnt/archive'), failed: true)]),
        'nas · /mnt/archive backup failed',
      );
    });

    test('backupWarningLine counts several failures as k of n', () {
      expect(
        backupWarningLine([
          _row(_server('/backups'), failed: true),
          _row(_server('/mnt/archive')),
          _row(_cloud(_google, account: 'connor@example.com'), failed: true),
        ]),
        '2 of 3 backups failed',
      );
      expect(
        backupWarningLine([
          _row(_server('/backups'), failed: true),
          _row(_server('/mnt/archive'), failed: true),
          _row(_cloud(BackupProvider.icloud), failed: true),
        ]),
        '3 of 3 backups failed',
      );
      // n counts every destination, a waiting one included.
      expect(
        backupWarningLine([
          _row(_server('/backups'), failed: true),
          _row(_cloud(BackupProvider.icloud), failed: true),
          _row(
            _cloud(_google, account: 'connor@example.com'),
            waiting: DestinationWaiting.serverUnreachable,
          ),
          _row(_folder('/Volumes/usb-disk/backups')),
        ]),
        '2 of 4 backups failed',
      );
    });

    test('backupWarningLine never counts a waiting destination', () {
      // A waiting row whose last recorded attempt failed still never warns.
      final waitingFailed = _row(
        _server('/mnt/archive'),
        failed: true,
        waiting: DestinationWaiting.serverUnreachable,
      );
      expect(
        backupWarningLine([
          waitingFailed,
          _row(_cloud(_google, account: 'connor@example.com'), failed: true),
          _row(_server('/backups')),
        ]),
        'google drive backup failed',
      );
      // Only waiting: no warning.
      expect(
        backupWarningLine([
          waitingFailed,
          _row(
            _folder('/Volumes/offsite'),
            waiting: DestinationWaiting.vaultFolderMissing,
          ),
        ]),
        isNull,
      );
    });

    test(
      'backupWarningLine is null when nothing failed and warns once one fails',
      () {
        expect(backupWarningLine(const []), isNull);
        final rows = [
          _row(_server('/backups')),
          _row(_cloud(BackupProvider.icloud)),
        ];
        expect(backupWarningLine(rows), isNull);

        expect(
          backupWarningLine([
            ...rows,
            _row(_folder('/Volumes/usb-disk'), failed: true),
          ]),
          'usb-disk backup failed',
        );
      },
    );

    test('backupWarningLine counts backup_location_missing as a failure', () {
      // D25: the server overlay keeps the stored times; the warning keys on
      // last_result alone, and the failure carries no time.
      final missing = DestinationView(
        id: _rt('01M5F3KXA4C6E8G0J2P4N6R8T0'),
        place: _server('/mnt/old-disk'),
        schedule: BackupScheduleEveryHours(int.parse('6')),
        onlyWhenChanged: true,
        keep: 30,
        status: BackupStatus(
          lastAttemptAt: _t1,
          lastSuccessAt: _t1,
          lastResult: _rt('backup_location_missing'),
        ),
        failure: DestinationFailure(
          code: _rt('backup_location_missing'),
          message: _rt(
            'backup location missing: /mnt/old-disk is not a --backup-dir',
          ),
        ),
      );

      // D29: a location-missing failure reads "backup location missing", never
      // "failed" (and never "failed at" or "tries again").
      final line = backupWarningLine([_row(_server('/backups')), missing]);
      expect(line, 'nas · /mnt/old-disk backup location missing');
      expect(line, isNot(contains('failed')));
      expect(line, isNot(contains('tries again')));
    });

    test('backupWarningLine reads one location missing from the failure code or the last result alone', () {
      // D29 keys on last_result == "backup_location_missing"; the failure
      // carries the same code, so either alone gives the same line.
      final byCode = _row(
        _server('/mnt/old-disk'),
        failed: true,
        code: 'backup_location_missing',
      );
      expect(
        backupWarningLine([byCode]),
        'nas · /mnt/old-disk backup location missing',
      );

      // The failure's code alone, with a last result that says otherwise.
      final byFailureCodeOnly = DestinationView(
        id: _rt('01M5F3KXA4C6E8G0J2P4N6R8T3'),
        place: _server('/mnt/old-disk'),
        schedule: BackupScheduleEveryHours(int.parse('6')),
        onlyWhenChanged: true,
        keep: 30,
        status: BackupStatus(lastAttemptAt: _t1, lastResult: _rt('created')),
        failure: DestinationFailure(
          code: _rt('backup_location_missing'),
          message: _rt('not a --backup-dir'),
        ),
      );
      expect(
        backupWarningLine([byFailureCodeOnly]),
        'nas · /mnt/old-disk backup location missing',
      );

      final byResultOnly = DestinationView(
        id: _rt('01M5F3KXA4C6E8G0J2P4N6R8T1'),
        place: _server('/mnt/old-disk'),
        schedule: BackupScheduleEveryHours(int.parse('6')),
        onlyWhenChanged: true,
        keep: 30,
        status: BackupStatus(
          lastAttemptAt: _t1,
          lastResult: _rt('backup_location_missing'),
        ),
        failure: DestinationFailure(
          code: _rt('backup_failed'),
          message: _rt('could not write'),
          at: _t1,
        ),
      );
      expect(
        backupWarningLine([byResultOnly]),
        'nas · /mnt/old-disk backup location missing',
      );
    });

    test('backupWarningLine counts a location missing destination among several failures as k of n', () {
      final missing = _row(
        _server('/mnt/old-disk'),
        failed: true,
        code: 'backup_location_missing',
      );
      expect(
        backupWarningLine([
          _row(_server('/backups')),
          missing,
          _row(_cloud(_google, account: 'connor@example.com'), failed: true),
        ]),
        '2 of 3 backups failed',
      );
    });

    test(
      'backupWarningLine ignores a failed last result without a failure',
      () {
        final statusOnly = DestinationView(
          id: _rt('01M5F3KXA4C6E8G0J2P4N6R8T2'),
          place: _server('/mnt/archive'),
          schedule: BackupScheduleEveryHours(int.parse('6')),
          onlyWhenChanged: true,
          keep: 30,
          status: BackupStatus(
            lastAttemptAt: _t1,
            lastResult: _rt('backup_failed'),
          ),
        );
        expect(backupWarningLine([statusOnly]), isNull);
        expect(
          backupWarningLine([
            statusOnly,
            _row(_cloud(BackupProvider.icloud), failed: true),
          ]),
          'iCloud Drive backup failed'.toLowerCase(),
        );
      },
    );

    // D25 review r1 #2: the server overlay keeps the stored times, so failure
    // pending is false and a controller keying failures on it sets no
    // DestinationFailure. The warning keys on last_result alone.
    DestinationView missingByStatusOnly({
      DestinationWaiting? waiting,
      String path = '/mnt/old-disk',
    }) => DestinationView(
      id: _rt('01M5F3KXA4C6E8G0J2P4N6R8T4'),
      place: _server(path),
      schedule: BackupScheduleEveryHours(int.parse('6')),
      onlyWhenChanged: true,
      keep: 30,
      status: BackupStatus(
        lastAttemptAt: _t1,
        lastSuccessAt: _t1,
        lastResult: _rt('backup_location_missing'),
      ),
      waiting: waiting,
      dueSince: waiting == null ? null : _t1,
    );

    test(
      'backupWarningLine warns for a location missing result with no failure',
      () {
        final view = missingByStatusOnly();
        expect(view.failure, isNull);
        expect(
          backupWarningLine([view]),
          'nas · /mnt/old-disk backup location missing',
        );
        // Among others it counts as one failure.
        expect(
          backupWarningLine([_row(_server('/backups')), view]),
          'nas · /mnt/old-disk backup location missing',
        );
        expect(
          backupWarningLine([
            _row(_cloud(_google, account: 'connor@example.com'), failed: true),
            view,
            _row(_server('/backups')),
          ]),
          '2 of 3 backups failed',
        );
      },
    );

    test(
      'backupWarningLine never counts a waiting location missing result',
      () {
        final waiting = missingByStatusOnly(
          waiting: DestinationWaiting.serverUnreachable,
        );
        expect(backupWarningLine([waiting]), isNull);
      },
    );
  });

  // ------------------------------------------------------------------
  // D29a. The card summary for a vault whose only destination is missing
  // ------------------------------------------------------------------
  group('backupLocationMissingSummary', () {
    DestinationView missing({
      bool withFailure = false,
      String result = 'backup_location_missing',
      DestinationWaiting? waiting,
      BackupPlace? place,
    }) => DestinationView(
      id: _rt('01M5F3KXA4C6E8G0J2P4N6R8T5'),
      place: place ?? _server('/mnt/old-disk'),
      schedule: BackupScheduleEveryHours(int.parse('6')),
      onlyWhenChanged: true,
      keep: 30,
      status: BackupStatus(lastAttemptAt: _t1, lastResult: _rt(result)),
      failure: withFailure
          ? DestinationFailure(
              code: _rt('backup_location_missing'),
              message: _rt('not a --backup-dir'),
            )
          : null,
      waiting: waiting,
      dueSince: waiting == null ? null : _t1,
    );

    test('backupLocationMissingSummary reads the one missing location as the warning line does', () {
      for (final withFailure in [false, true]) {
        final only = missing(withFailure: withFailure);
        expect(
          backupLocationMissingSummary([only]),
          'nas · /mnt/old-disk backup location missing',
        );
        expect(backupLocationMissingSummary([only]), backupWarningLine([only]));
      }
    });

    test('backupLocationMissingSummary is null unless there is exactly one destination', () {
      expect(backupLocationMissingSummary(const []), isNull);
      expect(
        backupLocationMissingSummary([missing(), _row(_server('/backups'))]),
        isNull,
      );
      expect(backupLocationMissingSummary([missing(), missing()]), isNull);
    });

    test('backupLocationMissingSummary is null for one destination that is not location missing', () {
      expect(backupLocationMissingSummary([_row(_server('/backups'))]), isNull);
      // An ordinary failure is not a missing location.
      expect(
        backupLocationMissingSummary([_row(_server('/backups'), failed: true)]),
        isNull,
      );
      // A waiting destination is never a failure (R23).
      expect(
        backupLocationMissingSummary([
          missing(waiting: DestinationWaiting.serverUnreachable),
        ]),
        isNull,
      );
    });
  });

  // ------------------------------------------------------------------
  // D29. One-destination card strings
  // ------------------------------------------------------------------
  group('D29 card strings', () {
    final now = DateTime(2026, 11, 9, 12, 0);

    test('backupRunningTitle reads one destination as 1 destination', () {
      expect(backupRunningTitle(1), 'backing up to 1 destination…');
    });

    test('backupRunningTitle counts several destinations', () {
      expect(backupRunningTitle(2), 'backing up to 2 destinations…');
      expect(backupRunningTitle(8), 'backing up to 8 destinations…');
    });

    test(
      'destinationFailedAtLine reads a failure today as failed at 09:00',
      () {
        expect(
          destinationFailedAtLine(
            _cloud(_google, account: 'connor@example.com'),
            DateTime(2026, 11, 9, 9, 0),
            now,
          ),
          'Google Drive failed at 09:00',
        );
        expect(
          destinationFailedAtLine(
            _server('/mnt/archive'),
            DateTime(2026, 11, 9, 9, 0),
            now,
          ),
          'nas · /mnt/archive failed at 09:00',
        );
      },
    );

    test('destinationFailedAtLine never reads 0 of 1 for a single failure', () {
      final line = destinationFailedAtLine(
        _server('/mnt/archive'),
        DateTime(2026, 11, 9, 9, 0),
        now,
      );
      expect(line, isNot(contains(' of ')));
      expect(line, isNot(contains('destinations backed up')));
    });

    test('destinationFailedAtLine dates a failure before today', () {
      expect(
        destinationFailedAtLine(
          _cloud(BackupProvider.icloud),
          DateTime(2026, 11, 8, 9, 0),
          now,
        ),
        'iCloud Drive failed yesterday at 09:00',
      );
      expect(
        destinationFailedAtLine(
          _cloud(BackupProvider.oneDrive, account: 'Personal'),
          DateTime(2026, 11, 7, 9, 0),
          now,
        ),
        'OneDrive failed 7 nov at 09:00',
      );
    });

    test('destinationFailedAtLine names a chosen folder by its own name', () {
      expect(
        destinationFailedAtLine(
          _folder('/Volumes/usb-disk/My Backups'),
          DateTime(2026, 11, 9, 9, 5),
          now,
        ),
        'My Backups failed at 09:05',
      );
    });
  });

  group('destinationFailedAtLine and the warning line', () {
    test('destinationRunningLabel and destinationFailedAtLine agree on a server place', () {
      final place = _server('/mnt/archive');
      expect(
        destinationFailedAtLine(
          place,
          DateTime(2026, 11, 9, 9, 0),
          DateTime(2026, 11, 9, 12, 0),
        ),
        startsWith(destinationRunningLabel(place)),
      );
    });
  });

  // ------------------------------------------------------------------
  // AC3. Limits and duplicates (R5)
  // ------------------------------------------------------------------
  group('limits', () {
    test('canAddDesktopDestination allows up to 8 desktop destinations', () {
      List<DesktopDestination> list(int n) => [
        for (var i = 0; i < n; i++)
          _desktop(id: 'dest-$i', path: '/Volumes/d$i'),
      ];
      expect(maxDestinationsPerKind, 8);
      expect(canAddDesktopDestination(list(0)), isTrue);
      expect(canAddDesktopDestination(list(7)), isTrue);
      expect(canAddDesktopDestination(list(8)), isFalse);
      expect(canAddDesktopDestination(list(9)), isFalse);
    });

    test('canAddServerDestination allows up to 8 server destinations', () {
      List<HostedServerDestination> list(int n) => [
        for (var i = 0; i < n; i++) _hostedDest(i),
      ];
      expect(canAddServerDestination(list(0)), isTrue);
      expect(canAddServerDestination(list(7)), isTrue);
      expect(canAddServerDestination(list(8)), isFalse);
      expect(canAddServerDestination(list(9)), isFalse);
    });
  });

  group('isDuplicateDestination', () {
    test('isDuplicateDestination matches the same resolved path', () {
      final existing = <BackupPlace>[
        _cloud(
          _google,
          account: 'connor@example.com',
          path: '/Volumes/g/Open Memex Backups',
        ),
        _folder('/Volumes/usb-disk/backups'),
      ];

      expect(
        isDuplicateDestination(_folder('/Volumes/usb-disk/backups'), existing),
        isTrue,
      );
      // A trailing slash is the same folder.
      expect(
        isDuplicateDestination(_folder('/Volumes/usb-disk/backups/'), existing),
        isTrue,
      );
      // A chosen folder that is a cloud destination's folder.
      expect(
        isDuplicateDestination(
          _folder('/Volumes/g/Open Memex Backups'),
          existing,
        ),
        isTrue,
      );
      // A cloud place compares by its path too.
      expect(
        isDuplicateDestination(
          _cloud(BackupProvider.icloud, path: '/Volumes/usb-disk/backups'),
          existing,
        ),
        isTrue,
      );
      expect(
        isDuplicateDestination(_folder('/Volumes/usb-disk/other'), existing),
        isFalse,
      );
      expect(
        isDuplicateDestination(_folder('/Volumes/usb-disk'), existing),
        isFalse,
      );
      expect(
        isDuplicateDestination(_folder('/Volumes/usb-disk/backups'), const []),
        isFalse,
      );
    });

    test('isDuplicateDestination ignores a run of trailing slashes and keeps the root', () {
      final existing = <BackupPlace>[_folder('/Volumes/usb-disk/backups')];
      expect(
        isDuplicateDestination(
          _folder('/Volumes/usb-disk/backups//'),
          existing,
        ),
        isTrue,
      );
      expect(
        isDuplicateDestination(_folder('/Volumes/usb-disk/backup'), existing),
        isFalse,
      );
      expect(isDuplicateDestination(_folder('/'), [_folder('/')]), isTrue);
      expect(isDuplicateDestination(_folder('//'), [_folder('/')]), isTrue);
      expect(isDuplicateDestination(_folder('/'), existing), isFalse);
      // The root keeps its slash: it is not the empty path.
      expect(isDuplicateDestination(_folder(''), [_folder('/')]), isFalse);
      expect(isDuplicateDestination(_folder('/'), [_folder('')]), isFalse);
    });

    test('isDuplicateDestination matches a symlink once resolved', () async {
      final probe = FakeCloudFolderProbe()
        ..addDirectory('/Volumes/usb-disk/backups')
        ..addSymlink('$fakeHome/usb-link', '/Volumes/usb-disk/backups');
      final resolved = await probe.resolveSymbolicLinks('$fakeHome/usb-link');

      expect(
        isDuplicateDestination(_folder(resolved), [
          _folder('/Volumes/usb-disk/backups'),
        ]),
        isTrue,
      );
    });

    test(
      'isDuplicateDestination compares server places by location id only',
      () {
        final existing = <BackupPlace>[
          _server('/backups', id: 'loc_b7e41f09c2d8a613'),
          _folder('/Volumes/usb-disk/backups'),
        ];

        expect(
          isDuplicateDestination(
            _server('/backups', id: 'loc_b7e41f09c2d8a613'),
            existing,
          ),
          isTrue,
        );
        // The same id is the same location, however its path is written.
        expect(
          isDuplicateDestination(
            _server('/backups/', id: 'loc_b7e41f09c2d8a613'),
            existing,
          ),
          isTrue,
        );
        expect(
          isDuplicateDestination(
            _server('/mnt/archive', id: 'loc_2f9a6c1d8e4b7035'),
            existing,
          ),
          isFalse,
        );
        // A server place never equals a desktop one with the same path.
        expect(
          isDuplicateDestination(_server('/Volumes/usb-disk/backups'), [
            _folder('/Volumes/usb-disk/backups'),
          ]),
          isFalse,
        );
        expect(
          isDuplicateDestination(_folder('/backups'), [
            _server('/backups', id: 'loc_b7e41f09c2d8a613'),
          ]),
          isFalse,
        );
      },
    );
  });

  // ------------------------------------------------------------------
  // AC4. DesktopDestination JSON (D14)
  // ------------------------------------------------------------------
  group('DesktopDestination', () {
    test('DesktopDestination JSON round-trips every field', () {
      final cloud = _desktop(
        schedule: BackupScheduleWeekly(
          BackupWeekday.sun,
          BackupWallTime(21, int.parse('0')),
        ),
      );
      expect(cloud.toJson(), {
        'id': 'dest-1',
        'kind': 'cloud',
        'provider': 'google_drive',
        'account': 'connor@example.com',
        'path': '/Volumes/cloud/My Drive/Open Memex Backups',
        'schedule': {'kind': 'weekly', 'day': 'sun', 'at': '21:00'},
        'only_when_changed': false,
        'keep': 14,
      });

      final folder = _desktop(
        id: 'dest-2',
        kind: DesktopDestinationKind.folder,
        provider: null,
        account: null,
        path: '/Volumes/usb-disk/backups',
        schedule: const BackupScheduleOff(),
        onlyWhenChanged: true,
        keep: 365,
      );
      expect(folder.toJson(), {
        'id': 'dest-2',
        'kind': 'folder',
        'path': '/Volumes/usb-disk/backups',
        'schedule': {'kind': 'off'},
        'only_when_changed': true,
        'keep': 365,
      });

      final icloud = _desktop(
        id: 'dest-3',
        provider: BackupProvider.icloud,
        account: null,
        schedule: BackupScheduleEveryHours(int.parse('24')),
        keep: 1,
      );
      final onedrive = _desktop(
        id: 'dest-4',
        provider: BackupProvider.oneDrive,
        account: 'Personal',
        schedule: BackupScheduleDaily(BackupWallTime(3, int.parse('0'))),
      );
      for (final d in [cloud, folder, icloud, onedrive]) {
        final back = DesktopDestination.fromJson(d.toJson());
        expect(back, d, reason: d.id);
        expect(back.id, d.id);
        expect(back.kind, d.kind);
        expect(back.provider, d.provider);
        expect(back.account, d.account);
        expect(back.path, d.path);
        expect(back.schedule, d.schedule);
        expect(back.onlyWhenChanged, d.onlyWhenChanged);
        expect(back.keep, d.keep);
      }
      expect(icloud.toJson().containsKey('account'), isFalse);
      expect(icloud.toJson()['provider'], 'icloud');
      expect(onedrive.toJson()['provider'], 'onedrive');
    });

    test(
      'DesktopDestination fromJson reads null provider and account as absent',
      () {
        final d = DesktopDestination.fromJson({
          'id': 'dest-2',
          'kind': 'folder',
          'provider': null,
          'account': null,
          'path': '/Volumes/usb-disk/backups',
          'schedule': {'kind': 'off'},
          'only_when_changed': true,
          'keep': 30,
        });
        expect(d.kind, DesktopDestinationKind.folder);
        expect(d.provider, isNull);
        expect(d.account, isNull);
        expect(d.path, '/Volumes/usb-disk/backups');
      },
    );

    test('DesktopDestination fromJson rejects an unknown kind', () {
      for (final kind in ['server', 'Cloud', '', 3, null]) {
        expect(
          () => DesktopDestination.fromJson(_desktopJson(kind: kind)),
          throwsFormatException,
          reason: '$kind',
        );
      }
      expect(
        DesktopDestination.fromJson(_desktopJson()).kind,
        DesktopDestinationKind.cloud,
      );
    });

    test('DesktopDestination fromJson rejects keep 0 and 366 and accepts 1 and 365', () {
      for (final keep in [0, 366, -1, '30', null]) {
        expect(
          () => DesktopDestination.fromJson(_desktopJson(keep: keep)),
          throwsFormatException,
          reason: '$keep',
        );
      }
      expect(DesktopDestination.fromJson(_desktopJson(keep: 1)).keep, 1);
      expect(DesktopDestination.fromJson(_desktopJson(keep: 365)).keep, 365);
    });

    test('DesktopDestination fromJson rejects a bad schedule', () {
      for (final schedule in <Object?>[
        {'kind': 'hourly'},
        {'kind': 'every_hours', 'hours': 5},
        {'kind': 'daily', 'at': '3:00'},
        {'kind': 'weekly', 'day': 'sunday', 'at': '21:00'},
        'daily',
        null,
      ]) {
        expect(
          () => DesktopDestination.fromJson(_desktopJson(schedule: schedule)),
          throwsFormatException,
          reason: '$schedule',
        );
      }
      expect(
        DesktopDestination.fromJson(_desktopJson()).schedule,
        BackupScheduleDaily(BackupWallTime(3, int.parse('0'))),
      );
    });

    test(
      'DesktopDestination fromJson rejects missing or wrong-typed fields',
      () {
        for (final (why, json) in <(String, Map<String, Object?>)>[
          ('no id', {..._desktopJson()}..remove('id')),
          ('id not a string', {..._desktopJson(), 'id': 7}),
          ('no path', {..._desktopJson()}..remove('path')),
          ('path not a string', {..._desktopJson(), 'path': 7}),
          (
            'only_when_changed missing',
            {..._desktopJson()}..remove('only_when_changed'),
          ),
          (
            'only_when_changed not a bool',
            {..._desktopJson(), 'only_when_changed': 'yes'},
          ),
          ('unknown provider', _desktopJson(provider: 'dropbox')),
          ('cloud without a provider', _desktopJson(provider: null)),
          ('account not a string', {..._desktopJson(), 'account': 7}),
        ]) {
          expect(
            () => DesktopDestination.fromJson(json),
            throwsFormatException,
            reason: why,
          );
        }
        expect(
          DesktopDestination.fromJson(_desktopJson()).provider,
          BackupProvider.googleDrive,
        );
      },
    );

    test('DesktopDestination equals and hashCode distinguish every field', () {
      final a = _desktop();
      final b = _desktop();
      expect(identical(a, b), isFalse);
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      for (final other in [
        _desktop(id: 'dest-9'),
        _desktop(kind: DesktopDestinationKind.folder),
        _desktop(provider: BackupProvider.oneDrive),
        _desktop(account: 'other@example.com'),
        _desktop(path: '/Volumes/elsewhere'),
        _desktop(schedule: const BackupScheduleOff()),
        _desktop(onlyWhenChanged: true),
        _desktop(keep: 15),
      ]) {
        expect(other, isNot(a), reason: '$other');
      }
    });

    test('DesktopDestination place is a cloud place or a folder place', () {
      expect(
        _desktop().place,
        CloudPlace(
          provider: _google,
          account: _rt('connor@example.com'),
          path: _rt('/Volumes/cloud/My Drive/Open Memex Backups'),
        ),
      );
      expect(
        _desktop(
          kind: DesktopDestinationKind.folder,
          provider: null,
          account: null,
          path: '/Volumes/usb-disk/backups',
        ).place,
        FolderPlace(_rt('/Volumes/usb-disk/backups')),
      );
      expect(
        destinationTitle(_desktop().place),
        'Google Drive · connor@example.com',
      );
    });
  });

  // ------------------------------------------------------------------
  // Value types the fillers compare
  // ------------------------------------------------------------------
  group('value types', () {
    test('BackupPlace values compare by every field', () {
      expect(
        _server('/backups', id: 'loc_1'),
        _server('/backups', id: 'loc_1'),
      );
      expect(
        _server('/backups', id: 'loc_1').hashCode,
        _server('/backups', id: 'loc_1').hashCode,
      );
      expect(
        _server('/backups', id: 'loc_1'),
        isNot(_server('/backups', id: 'loc_2')),
      );
      expect(
        _server('/backups', id: 'loc_1'),
        isNot(_server('/b', id: 'loc_1')),
      );
      expect(
        _server('/backups', id: 'loc_1'),
        isNot(_server('/backups', id: 'loc_1', server: 'other')),
      );
      expect(_cloud(_google, account: 'a'), _cloud(_google, account: 'a'));
      expect(
        _cloud(_google, account: 'a').hashCode,
        _cloud(_google, account: 'a').hashCode,
      );
      expect(
        _cloud(_google, account: 'a'),
        isNot(_cloud(_google, account: 'b')),
      );
      expect(
        _cloud(_google),
        isNot(_cloud(BackupProvider.oneDrive, path: _cloud(_google).path)),
      );
      expect(_cloud(_google), isNot(_cloud(_google, path: '/elsewhere')));
      expect(_folder('/a'), _folder('/a'));
      expect(_folder('/a').hashCode, _folder('/a').hashCode);
      expect(_folder('/a'), isNot(_folder('/b')));
      expect(_folder('/a'), isNot(_cloud(BackupProvider.icloud, path: '/a')));
    });

    test('DestinationFailure compares by every field', () {
      DestinationFailure f({
        String code = 'backup_failed',
        String? message = 'm',
        DateTime? at,
        bool recorded = true,
      }) => DestinationFailure(
        code: _rt(code),
        message: message == null ? null : _rt(message),
        at: at ?? _t1,
        recorded: recorded,
      );
      expect(f(), f());
      expect(f().hashCode, f().hashCode);
      expect(f(code: 'internal'), isNot(f()));
      expect(f(message: null), isNot(f()));
      expect(f(at: _t1.add(const Duration(minutes: 1))), isNot(f()));
      expect(f(recorded: false), isNot(f()));
      expect(const DestinationFailure(code: 'x').recorded, isTrue);
      expect(const DestinationFailure(code: 'x').at, isNull);
    });

    test('BackupSheetRoute values compare by kind and id', () {
      expect(const BackupSheetList(), const BackupSheetList());
      expect(
        BackupSheetAdd(DestinationKind.values[0]),
        BackupSheetAdd(DestinationKind.server),
      );
      expect(
        BackupSheetAdd(DestinationKind.values[0]).hashCode,
        BackupSheetAdd(DestinationKind.server).hashCode,
      );
      expect(
        BackupSheetAdd(DestinationKind.server),
        isNot(BackupSheetAdd(DestinationKind.desktop)),
      );
      expect(BackupSheetEdit(_rt('dest-1')), BackupSheetEdit(_rt('dest-1')));
      expect(
        BackupSheetEdit(_rt('dest-1')).hashCode,
        BackupSheetEdit(_rt('dest-1')).hashCode,
      );
      expect(BackupSheetEdit(_rt('dest-1')), isNot(BackupSheetEdit('dest-2')));
      expect(const BackupSheetList(), isNot(BackupSheetEdit('dest-1')));
    });

    test('destination view types hold the values they are built with', () {
      const vault = HostedVaultRef('srv-1', 'work');
      final zone = HostedTimeZone(
        name: _rt('UTC'),
        utcOffsetMinutes: int.parse('0'),
      );
      final failed = _row(_server('/mnt/archive'), failed: true);
      final row = DestinationView(
        id: _rt('default'),
        place: _server('/backups'),
        schedule: BackupScheduleDaily(BackupWallTime(3, int.parse('0'))),
        onlyWhenChanged: true,
        keep: 30,
        serverTimeZone: zone,
        status: BackupStatus(lastSuccessAt: _t1, lastResult: 'created'),
        nextRunAt: _t1.add(const Duration(days: 1)),
        retryAt: _t1.add(const Duration(hours: 1)),
        overdue: true,
        inProgress: true,
        startedAt: _t1,
        asOf: _t1,
      );
      expect(row.serverTimeZone, zone);
      expect(row.overdue, isTrue);
      expect(row.inProgress, isTrue);
      expect(row.nextRunAt, _t1.add(const Duration(days: 1)));
      expect(row.retryAt, _t1.add(const Duration(hours: 1)));
      expect(row.asOf, _t1);
      expect(row.waiting, isNull);
      expect(row.failure, isNull);

      final card = BackupCardView(
        state: BackupCardState.failed,
        newestSuccessAt: _t1,
        newestSuccessPlace: row.place,
        newestBytes: int.parse('18500000'),
        backedUp: 2,
        total: 3,
        failed: [failed],
        startedAt: _t1,
      );
      final group = ServerGroupView(
        serverName: _rt('nas'),
        state: ServerGroupState.offline,
        destinations: [row, failed],
        locations: [
          HostedBackupLocation(id: _rt('loc_1'), path: _rt('/backups')),
        ],
        defaultKeep: 30,
        revision: int.parse('3'),
        timeZone: zone,
        asOf: _t1,
        legacyStatus: BackupStatus(enabled: true, keep: 30),
        conflict: true,
      );
      final view = VaultBackupsView(
        vault: vault,
        card: card,
        server: group,
        desktop: [_row(_cloud(_google, account: 'connor@example.com'))],
        backUpNowDisabledReason: _rt("nas isn't answering"),
        warningLine: _rt('nas · /mnt/archive backup failed'),
      );
      expect(view.card.failed.single, same(failed));
      expect(view.card.backedUp, 2);
      expect(view.card.total, 3);
      expect(view.server!.state, ServerGroupState.offline);
      expect(view.server!.revision, 3);
      expect(view.server!.conflict, isTrue);
      expect(view.server!.locations.single.path, '/backups');
      expect(view.desktop, hasLength(1));
      expect(view.backUpNowDisabledReason, "nas isn't answering");

      final empty = VaultBackupsView(vault: vault);
      expect(empty.card.state, BackupCardState.empty);
      expect(empty.server, isNull);
      expect(empty.desktop, isEmpty);
      expect(empty.warningLine, isNull);
      expect(ServerGroupState.values, hasLength(5));
    });

    test('hosted destination types hold the values they are built with', () {
      final dest = HostedServerDestination(
        id: _rt('default'),
        locationId: _rt('loc_5d0c8e3f1a7b2946'),
        path: _rt('/vaults/.backups/seed'),
        schedule: BackupScheduleDaily(BackupWallTime(3, int.parse('0'))),
        onlyWhenChanged: true,
        keep: 30,
        inProgress: true,
        status: BackupStatus(lastResult: _rt('created')),
        nextRunAt: _t1,
        retryAt: _t1,
      );
      final body = HostedDestinations(
        locations: [
          HostedBackupLocation(
            id: _rt('loc_5d0c8e3f1a7b2946'),
            path: _rt('/vaults/.backups'),
          ),
        ],
        defaultKeep: int.parse('30'),
        timeZone: HostedTimeZone(
          name: _rt('America/Denver'),
          utcOffsetMinutes: int.parse('-420'),
        ),
        saved: true,
        revision: int.parse('3'),
        destinations: [dest],
      );
      final entry = HostedDestinationEntry(
        locationId: _rt('loc_b7e41f09c2d8a613'),
        schedule: const BackupScheduleOff(),
        onlyWhenChanged: true,
        keep: int.parse('12'),
      );
      expect(body.destinations.single.status.lastResult, 'created');
      expect(body.timeZone.utcOffsetMinutes, -420);
      expect(body.saved, isTrue);
      expect(entry.id, isNull);
      expect(const HostedDestinations().revision, 0);
      expect(const HostedDestinations().saved, isFalse);

      // The transport results answer every one of the three calls.
      const tooOld = DestinationsServerTooOld();
      expect(tooOld, isA<DestinationsResult>());
      expect(tooOld, isA<SaveDestinationsResult>());
      expect(tooOld, isA<RunDestinationResult>());
      for (final r in <Object>[
        const DestinationsVaultGone(),
        const DestinationsUnreachable(),
        const DestinationsUnauthorized(),
        const DestinationsError('internal', 'x'),
      ]) {
        expect(r, isA<DestinationsResult>());
        expect(r, isA<SaveDestinationsResult>());
        expect(r, isA<RunDestinationResult>());
      }
    });
  });

  // ------------------------------------------------------------------
  // Each new seam provider read once with no override (lesson: interface
  // defaults are only visible through the concrete class).
  // ------------------------------------------------------------------
  group('seam providers with no override', () {
    test('the destinations seam providers read with no override', () async {
      // The settings-backed providers read `settingsProvider`, which only
      // `main()` supplies (WI #209, Q1 TEST-CHANGE): a loaded controller with
      // no stored destinations stands in; nothing else is overridden.
      SharedPreferences.setMockInitialValues({});
      final settings = await loadSettingsKeepingPickedBinary(
        tokenStore: FakeTokenStore(),
      );
      final container = ProviderContainer(
        overrides: [settingsProvider.overrideWith((_) => settings)],
      );
      addTearDown(container.dispose);
      const local = LocalVaultRef('/Volumes/vaults/work');

      final controller = container.read(backupsControllerProvider.notifier);
      final view = controller.viewOf(local);
      expect(view.vault, local);
      expect(view.desktop, isEmpty);
      expect(view.server, isNull);
      expect(view.warningLine, isNull);

      final queue = container.read(desktopBackupQueueProvider);
      expect(queue.isQueuedOrRunning('dest-1'), isFalse);
      expect(queue.failureOf('dest-1'), isNull);

      expect(container.read(desktopDestinationsProvider(local)), isEmpty);
      expect(container.read(allDesktopDestinationsProvider), isEmpty);
      expect(
        container.read(saveDesktopDestinationsProvider),
        isA<Future<bool> Function(VaultRef, List<DesktopDestination>)>(),
      );
      expect(container.read(backupSheetRouteProvider), isA<BackupSheetList>());
    });

    test('backupSheetRouteProvider holds a route while watched', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final sub = container.listen(backupSheetRouteProvider, (_, _) {});
      addTearDown(sub.close);

      container.read(backupSheetRouteProvider.notifier).state = BackupSheetAdd(
        DestinationKind.desktop,
      );

      expect(
        container.read(backupSheetRouteProvider),
        isA<BackupSheetAdd>().having(
          (r) => r.kind,
          'kind',
          DestinationKind.desktop,
        ),
      );
    });
  });
}
