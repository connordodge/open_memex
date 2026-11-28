// WI #212 (A4b, Spec #197 R19-R26, R31, R36-R46, R49, R50; rulings D2, D16,
// D25, D29, P4-P7): the live destinations controller behind
// `backupsControllerProvider`.
//
// - Desktop checks at launch, on a 1-minute `clockProvider.periodic` tick and
//   when a hosted server answers again, over every vault with desktop
//   destinations (open or not); due, next and retry come from A1's
//   `evaluateSchedule`; due destinations go on A4a's queue.
// - While a hosted server doesn't answer: at most one probe per server per
//   tick and no CLI run; the rows wait, nothing warns.
// - Server destinations: the open hosted vault's GET on open, per tick, and
//   every 2 s while its sheet is open and a run is in progress; picker vaults
//   on a connected server when the picker opens.
// - Write-throughs: a PUT's body is the view (0 extra GETs); a run's end
//   re-reads its state file.
// - The view per vault, the warning line (R49, R50), the actions, and the
//   keep-alive from the app root.
//
// Seams: A0's harness (`createBackupContainer`) and fakes
// (FakeDesktopBackupQueue, FakeBackupStateReader, FakeHostedBackupApi) on a
// FakeClock with a fixed `utcOffsetAtProvider` (UTC+1). A2's desktop
// settings are a test-local store behind A0's three provider signatures. The
// controller reaches servers and vaults that aren't open through #212's two
// seams in backup_controller.dart (`backupServerProbeProvider`,
// `backupsHostedApiProvider`), overridden here with recording fakes.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:open_memex_app/src/memex_cli.dart' show MemexException;
import 'package:open_memex_app/src/state/app_support_dir.dart';
import 'package:open_memex_app/src/state/backup_controller.dart';
import 'package:open_memex_app/src/state/backup_models.dart';
import 'package:open_memex_app/src/state/backup_schedule.dart';
import 'package:open_memex_app/src/state/backup_settings_state.dart';
import 'package:open_memex_app/src/state/backup_state_reader.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/settings.dart';
import 'package:open_memex_app/src/state/token_store.dart';
import 'package:open_memex_app/src/state/vault_open_controller.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/vault_access/hosted/backup.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_client.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_vault_access.dart';
import 'package:path/path.dart' as p;

import '../support/backup_fakes.dart';
import '../support/backup_harness.dart';
import '../support/fake_clock.dart';
import '../support/font_fetch_hold.dart';
import '../support/token_store_fakes.dart';
import '../support/vault_picker_harness.dart';

// ---------------------------------------------------------------------------
// Fixtures (run-time values; no home-folder literals)
// ---------------------------------------------------------------------------

const _wi212Minute = Duration(minutes: 1);

/// Friday 2026-11-20 12:00 UTC (13:00 on this computer, UTC+1).
final _wi212T0 = DateTime.utc(2026, 11, 20, 12);

const _wi212NasId = 'srv-nas';
const _wi212MiniId = 'srv-mini';

/// Saved vault servers, as `memex.vault_servers` stores them.
final _wi212Prefs = <String, Object>{
  'memex.vault_servers': [
    jsonEncode({
      'id': _wi212NasId,
      'name': 'nas',
      'url': 'http://nas.test:7878',
    }),
    jsonEncode({
      'id': _wi212MiniId,
      'name': 'mini',
      'url': 'http://mini.test:7878',
    }),
  ],
};

const _wi212Work = HostedVaultRef(_wi212NasId, 'work');
const _wi212Notes = HostedVaultRef(_wi212MiniId, 'notes');

/// A second hosted vault on nas.
const _wi212Projects = HostedVaultRef(_wi212NasId, 'projects');

const _wi212ArchiveId = 'loc_2c9d5e81a0f4b736';
const _wi212Backups = HostedBackupLocation(
  id: fakeLocationId,
  path: '/backups',
);
const _wi212Archive = HostedBackupLocation(
  id: _wi212ArchiveId,
  path: '/mnt/archive',
);

/// The test's local vault folders: real temp dirs (a controller may check a
/// local vault's folder exists, R23), removed at test end.
LocalVaultRef _wi212LocalVault(String name) {
  final root = Directory.systemTemp.createTempSync('wi212-');
  addTearDown(() {
    try {
      root.deleteSync(recursive: true);
    } on FileSystemException {
      // Best effort.
    }
  });
  final dir = Directory(p.join(root.path, name))..createSync();
  return LocalVaultRef(dir.path);
}

/// A cloud-folder desktop destination built from run-time values.
DesktopDestination _wi212Cloud(
  String id, {
  BackupProvider provider = BackupProvider.icloud,
  String? account,
  BackupSchedule schedule = const BackupScheduleEveryHours(24),
  bool onlyWhenChanged = true,
  int keep = 30,
}) => DesktopDestination(
  id: id,
  kind: DesktopDestinationKind.cloud,
  provider: provider,
  account: account,
  path: p.posix.joinAll([
    '/cloud',
    provider.wireId,
    ?account,
    'Open Memex Backups',
  ]),
  schedule: schedule,
  onlyWhenChanged: onlyWhenChanged,
  keep: keep,
);

/// A "choose folder…" desktop destination.
DesktopDestination _wi212Folder(
  String id,
  String path, {
  BackupSchedule schedule = const BackupScheduleEveryHours(24),
}) => DesktopDestination(
  id: id,
  kind: DesktopDestinationKind.folder,
  path: path,
  schedule: schedule,
  onlyWhenChanged: true,
  keep: 30,
);

/// A state entry after a successful run at [at].
BackupStatus _wi212Ok(DateTime at, {String result = 'created'}) => BackupStatus(
  lastAttemptAt: at,
  lastSuccessAt: at,
  lastResult: result,
  lastFile: 'work-20261120T120000Z-01HV0000000000000000000000.memex.zip',
  lastFileCreatedAt: at,
  lastBytes: 136000000,
  lastFingerprint: 'ab12',
);

/// A state entry after a recorded failure at [at] ([lastSuccess] kept).
BackupStatus _wi212Failed(
  DateTime at, {
  DateTime? lastSuccess,
  String code = 'backup_destination_unavailable',
}) => BackupStatus(
  lastAttemptAt: at,
  lastSuccessAt: lastSuccess,
  lastResult: code,
  lastError: 'cannot write to the backup folder',
);

/// A server destination as the GET lists it.
HostedServerDestination _wi212ServerDest(
  String id,
  HostedBackupLocation location, {
  bool inProgress = false,
  BackupStatus status = const BackupStatus(),
  BackupSchedule schedule = const BackupScheduleEveryHours(24),
}) => HostedServerDestination(
  id: id,
  locationId: location.id,
  path: p.posix.join(location.path, 'work'),
  schedule: schedule,
  onlyWhenChanged: true,
  keep: 30,
  inProgress: inProgress,
  status: status,
);

/// A saved server list with [destinations] over both locations.
HostedDestinations _wi212Saved(
  List<HostedServerDestination> destinations, {
  int revision = 1,
  List<HostedBackupLocation> locations = const [_wi212Backups, _wi212Archive],
}) => HostedDestinations(
  locations: locations,
  defaultKeep: 30,
  timeZone: const HostedTimeZone(name: 'UTC', utcOffsetMinutes: 0),
  saved: true,
  revision: revision,
  destinations: destinations,
);

/// A [FakeHostedBackupApi] whose `destinations()` keeps answering [sticky]
/// once it is set (a too-old server, a gone vault answer every GET alike).
class _Wi212StickyApi extends FakeHostedBackupApi {
  DestinationsResult? sticky;

  @override
  Future<DestinationsResult> destinations() async {
    final answer = sticky;
    if (answer == null) return super.destinations();
    calls.add('destinations');
    return answer;
  }
}

/// A [FakeBackupStateReader] whose next read of a destination can be held: it
/// answers what the state file held when the read started and delivers it
/// when the test releases it, as a slow disk does.
class _Wi212HoldingReader extends FakeBackupStateReader {
  final Map<String, Completer<void>> _holds = {};

  /// The next read of [destination] (either path) waits for the completer.
  Completer<void> holdNextRead(String destination) =>
      _holds[destination] = Completer<void>();

  Future<BackupStatus?> _late(String destination, Future<BackupStatus?> read) {
    final hold = _holds.remove(destination);
    if (hold == null) return read;
    return read.then((status) async {
      await hold.future;
      return status;
    });
  }

  @override
  Future<BackupStatus?> read({
    required String vaultPath,
    required String destination,
  }) => _late(
    destination,
    super.read(vaultPath: vaultPath, destination: destination),
  );

  @override
  Future<BackupStatus?> readFile({
    required String stateFile,
    required String destination,
  }) => _late(
    destination,
    super.readFile(stateFile: stateFile, destination: destination),
  );
}

/// A [VaultOpenController] that records the vaults reported gone.
class _Wi212GoneRecorder extends VaultOpenController {
  _Wi212GoneRecorder(super.ref);

  final List<HostedVaultRef> gone = [];

  @override
  Future<void> hostedVaultGoneWhileOpen(HostedVaultRef vault) async {
    gone.add(vault);
  }
}

/// A2's desktop settings behind A0's provider signatures: one in-memory map
/// per vault, and a save that stores the whole list (refusing as A2 does
/// when [refuse] is set). Records every save.
class _Wi212DesktopStore {
  _Wi212DesktopStore(Map<VaultRef, List<DesktopDestination>> initial)
    : store = StateProvider<Map<VaultRef, List<DesktopDestination>>>(
        (_) => {for (final e in initial.entries) e.key: List.of(e.value)},
      );

  final StateProvider<Map<VaultRef, List<DesktopDestination>>> store;

  /// Every save, in order: the vault and the whole list it stored.
  final List<(VaultRef, List<DesktopDestination>)> saves = [];

  bool refuse = false;

  List<Override> overrides() => [
    allDesktopDestinationsProvider.overrideWith(
      (ref) => {
        for (final e in ref.watch(store).entries)
          if (e.value.isNotEmpty) e.key: List.unmodifiable(e.value),
      },
    ),
    desktopDestinationsProvider.overrideWith(
      (ref, vault) => List.unmodifiable(
        ref.watch(store)[vault] ?? const <DesktopDestination>[],
      ),
    ),
    saveDesktopDestinationsProvider.overrideWith(
      (ref) => (vault, list) async {
        saves.add((vault, List.of(list)));
        if (refuse) return false;
        ref.read(store.notifier).update((m) => {...m, vault: List.of(list)});
        return true;
      },
    ),
  ];
}

/// The vault servers as the controller sees them: one probe answer per
/// server (connected unless taken [down]) and one backup api per hosted
/// vault. Records every probe with the clock's time.
class _Wi212Servers {
  _Wi212Servers(this.clock, this.apis);

  final FakeClock clock;
  final Map<HostedVaultRef, FakeHostedBackupApi> apis;
  final Map<String, ServerProbeKind> kinds = {};

  /// Every probe: the server id and when it was sent.
  final List<(String, DateTime)> probes = [];

  int probesOf(String serverId) =>
      probes.where((probe) => probe.$1 == serverId).length;

  Future<ServerProbe> probe(String serverId) async {
    probes.add((serverId, clock.now()));
    return ServerProbe(
      kinds[serverId] ?? ServerProbeKind.connected,
      serverVersion: '0.8.0',
    );
  }
}

/// The live controller over A0's harness, launched the way the app root
/// keeps it: listened to from the first frame.
class _Wi212Rig {
  _Wi212Rig(this.h, this.desktop, this.servers, this.support);

  final BackupHarness h;
  final _Wi212DesktopStore desktop;
  final _Wi212Servers servers;

  /// The app-support folder (`appSupportDirProvider`).
  final String support;

  /// Every state map `backupsControllerProvider` published, in order.
  final List<Map<VaultRef, VaultBackupsView>> published = [];

  FakeClock get clock => h.clock;
  FakeDesktopBackupQueue get queue => h.queue;
  FakeBackupStateReader get reader => h.reader;

  BackupsController get controller =>
      h.container.read(backupsControllerProvider.notifier);

  VaultBackupsView view(VaultRef vault) => controller.viewOf(vault);

  /// What a widget watching the provider sees for [vault].
  VaultBackupsView? shown(VaultRef vault) =>
      h.container.read(backupsControllerProvider)[vault];

  FakeHostedBackupApi api(HostedVaultRef vault) => servers.apis[vault]!;

  /// Every accepted job as (vault, destination id, manual).
  List<(VaultRef, String, bool)> get jobs => [
    for (final j in queue.enqueued) (j.vault, j.destination.id, j.manual),
  ];

  Future<void> settle() => pumpEventQueue();

  /// [n] one-minute ticks, letting async work finish after each.
  Future<void> tick([int n = 1]) async {
    for (var i = 0; i < n; i++) {
      clock.advance(_wi212Minute);
      await settle();
    }
  }

  /// Moves time forward by [by] in [step]s.
  Future<void> advance(
    Duration by, {
    Duration step = const Duration(seconds: 1),
  }) async {
    var left = by;
    while (left > Duration.zero) {
      final next = left < step ? left : step;
      clock.advance(next);
      left -= next;
      await settle();
    }
  }

  Future<void> open(VaultRef? vault) async {
    h.container.read(currentVaultProvider.notifier).state = vault;
    await settle();
  }

  /// [serverId] stops answering: its probes, its vaults' api calls and its
  /// connection status all say so.
  void down(String serverId) {
    servers.kinds[serverId] = ServerProbeKind.unreachable;
    h.container.read(hostedConnectionStatusProvider(serverId).notifier).state =
        HostedConnectionStatus.unreachable;
    for (final e in servers.apis.entries) {
      if (e.key.serverId == serverId) {
        e.value.goUnreachable(
          serverName: serverId == _wi212NasId ? 'nas' : 'mini',
        );
      }
    }
  }

  /// [serverId] answers again.
  void up(String serverId) {
    servers.kinds[serverId] = ServerProbeKind.connected;
    h.container.read(hostedConnectionStatusProvider(serverId).notifier).state =
        HostedConnectionStatus.connected;
    for (final e in servers.apis.entries) {
      if (e.key.serverId == serverId) e.value.comeBack();
    }
  }

  /// A local vault's state file entry for [d] (both reader paths answer it).
  void setLocal(LocalVaultRef vault, DesktopDestination d, BackupStatus s) {
    reader.setEntry(vault.path, d.path, s);
    reader.setFileEntry(p.join(vault.path, 'backup-state.json'), d.path, s);
  }

  /// A hosted vault's `--state-file` entry for [d].
  void setHosted(HostedVaultRef vault, DesktopDestination d, BackupStatus s) {
    reader.setFileEntry(hostedBackupStateFile(support, vault), d.path, s);
  }
}

/// The row [id] of [view], server or desktop.
DestinationView _wi212Row(VaultBackupsView view, String id) {
  final rows = [
    ...?view.server?.destinations,
    ...view.desktop,
  ].where((d) => d.id == id).toList();
  expect(rows, hasLength(1), reason: 'the view has one row $id');
  return rows.single;
}

/// The "on `<server>`" group of [view], which a hosted vault always has.
ServerGroupView _wi212Server(VaultBackupsView view) {
  expect(view.server, isNotNull, reason: 'a hosted vault has a server group');
  return view.server!;
}

/// Builds the rig with [open] the open vault, [desktop] stored per vault,
/// [apis] per hosted vault and the servers in [down] not answering. [before]
/// seeds state files before the controller launches.
Future<_Wi212Rig> _wi212rig({
  VaultRef? open,
  Map<VaultRef, List<DesktopDestination>> desktop = const {},
  Map<HostedVaultRef, FakeHostedBackupApi> apis = const {},
  Set<String> down = const {},
  DateTime? start,
  FakeBackupStateReader? reader,
  void Function(_Wi212Rig r)? before,
}) async {
  final clock = FakeClock(start ?? _wi212T0);
  final allApis = <HostedVaultRef, FakeHostedBackupApi>{
    _wi212Work: FakeHostedBackupApi(),
    _wi212Notes: FakeHostedBackupApi()..vaultFolder = 'notes',
    ...apis,
  };
  final store = _Wi212DesktopStore(desktop);
  final servers = _Wi212Servers(clock, allApis);
  final supportDir = Directory.systemTemp.createTempSync('wi212-support-');
  addTearDown(() {
    try {
      supportDir.deleteSync(recursive: true);
    } on FileSystemException {
      // Best effort.
    }
  });
  final h = await createBackupContainer(
    clock: clock,
    vault: open,
    reader: reader,
    hostedApi: open is HostedVaultRef ? allApis[open] : null,
    noHostedApi: open is! HostedVaultRef,
    prefs: _wi212Prefs,
    overrides: [
      ...store.overrides(),
      appSupportDirProvider.overrideWithValue(supportDir.path),
      backupServerProbeProvider.overrideWithValue(servers.probe),
      backupsHostedApiProvider.overrideWith((ref, vault) => allApis[vault]),
      // As the real provider: the open hosted vault's api only.
      hostedBackupApiProvider.overrideWith((ref) {
        final vault = ref.watch(currentVaultProvider);
        return vault is HostedVaultRef ? allApis[vault] : null;
      }),
    ],
  );
  final rig = _Wi212Rig(h, store, servers, supportDir.path);
  for (final id in [_wi212NasId, _wi212MiniId]) {
    if (down.contains(id)) {
      rig.down(id);
    } else {
      rig.up(id);
    }
  }
  before?.call(rig);
  h.container.listen<Map<VaultRef, VaultBackupsView>>(
    backupsControllerProvider,
    (_, next) => rig.published.add(next),
    fireImmediately: true,
  );
  await rig.settle();
  return rig;
}

void main() {
  holdFontFetches();

  // -------------------------------------------------------------------------
  // AC1, AC2: desktop checks at launch and per tick, every vault, catch-up
  // -------------------------------------------------------------------------
  group('desktop checks', () {
    test('at launch two local vaults with due desktop destinations are each enqueued once and a tick a minute later adds none', () async {
      final a = _wi212LocalVault('My Vault');
      final b = _wi212LocalVault('Work Vault');
      final da = _wi212Cloud('a-icloud');
      final db = _wi212Cloud(
        'b-gdrive',
        provider: BackupProvider.googleDrive,
        account: 'someone@example.com',
      );
      // Vault b is not open. Neither destination was ever backed up, so
      // both are due at the first check (R33).
      final r = await _wi212rig(
        open: a,
        desktop: {
          a: [da],
          b: [db],
        },
      );

      expect(
        r.jobs,
        unorderedEquals([(a, 'a-icloud', false), (b, 'b-gdrive', false)]),
        reason: 'one automatic run per due destination, open or not',
      );

      await r.tick();
      expect(r.queue.enqueued, hasLength(2), reason: 'a tick adds none');
    });

    test('a destination whose run ended with a success is not enqueued again on the next ticks', () async {
      final a = _wi212LocalVault('My Vault');
      final b = _wi212LocalVault('Work Vault');
      final da = _wi212Cloud('a-icloud');
      final db = _wi212Folder('b-folder', '/media/usb/Memex Backups');
      final r = await _wi212rig(
        desktop: {
          a: [da],
          b: [db],
        },
      );
      expect(r.queue.enqueued, hasLength(2));

      final now = r.clock.now();
      r.setLocal(a, da, _wi212Ok(now));
      r.setLocal(b, db, _wi212Ok(now));
      r.queue.finish('a-icloud', now);
      r.queue.finish('b-folder', now);
      await r.settle();
      final calls = r.queue.enqueueCalls;

      await r.tick(10);
      expect(r.queue.enqueueCalls, calls, reason: '0 enqueue calls');
      expect(_wi212Row(r.view(a), 'a-icloud').status?.lastSuccessAt, now);
    });

    test('three days of missed daily slots run that destination exactly once at launch', () async {
      final a = _wi212LocalVault('My Vault');
      // daily at 03:00 on this computer (UTC+1) = 02:00Z; last success the
      // 17th, so the 18th, 19th and 20th slots were missed.
      final daily = _wi212Cloud(
        'a-daily',
        schedule: const BackupScheduleDaily(BackupWallTime(3, 0)),
      );
      final r = await _wi212rig(
        open: a,
        desktop: {
          a: [daily],
        },
        before: (r) =>
            r.setLocal(a, daily, _wi212Ok(DateTime.utc(2026, 11, 17, 2))),
      );

      expect(r.jobs, [(a, 'a-daily', false)]);
      await r.tick(30);
      expect(r.queue.enqueued, hasLength(1), reason: 'never piles up');

      final now = r.clock.now();
      r.setLocal(a, daily, _wi212Ok(now));
      r.queue.finish('a-daily', now);
      await r.settle();
      final calls = r.queue.enqueueCalls;
      await r.tick(30);
      expect(r.queue.enqueueCalls, calls);
      expect(
        _wi212Row(r.view(a), 'a-daily').nextRunAt,
        DateTime.utc(2026, 11, 21, 2),
        reason: 'next run: tomorrow 03:00 on this computer (A1)',
      );
    });

    test('a hosted vault that is not open is enqueued at launch when its server answers', () async {
      final d = _wi212Cloud('work-icloud');
      final r = await _wi212rig(
        desktop: {
          _wi212Work: [d],
        },
      );
      expect(r.jobs, [(_wi212Work, 'work-icloud', false)]);
    });
  });

  // -------------------------------------------------------------------------
  // AC3: unreachable servers
  // -------------------------------------------------------------------------
  group('unreachable servers', () {
    test('a hosted server down for 5 ticks gets at most one probe per tick, no CLI call and waiting rows, and when it answers each due destination runs exactly once', () async {
      // work on nas: two due destinations and one that isn't due.
      final d1 = _wi212Cloud('w-icloud'); // due since 06:00Z
      final d2 = _wi212Cloud(
        'w-gdrive',
        provider: BackupProvider.googleDrive,
        account: 'someone@example.com',
        schedule: const BackupScheduleEveryHours(12),
      ); // due since 11:00Z
      final d3 = _wi212Cloud(
        'w-onedrive',
        provider: BackupProvider.oneDrive,
        account: 'Personal',
      ); // backed up an hour ago
      // notes on mini: one due destination.
      final d4 = _wi212Cloud(
        'n-icloud',
        schedule: const BackupScheduleEveryHours(6),
      ); // due since 11:00Z
      final r = await _wi212rig(
        desktop: {
          _wi212Work: [d1, d2, d3],
          _wi212Notes: [d4],
        },
        down: {_wi212NasId, _wi212MiniId},
        before: (r) {
          r.setHosted(
            _wi212Work,
            d1,
            _wi212Ok(_wi212T0.subtract(const Duration(hours: 30))),
          );
          r.setHosted(
            _wi212Work,
            d2,
            _wi212Ok(_wi212T0.subtract(const Duration(hours: 13))),
          );
          r.setHosted(
            _wi212Work,
            d3,
            _wi212Ok(_wi212T0.subtract(const Duration(hours: 1))),
          );
          r.setHosted(
            _wi212Notes,
            d4,
            _wi212Ok(_wi212T0.subtract(const Duration(hours: 7))),
          );
        },
      );

      var nas = r.servers.probesOf(_wi212NasId);
      var mini = r.servers.probesOf(_wi212MiniId);
      expect(nas, lessThanOrEqualTo(1), reason: 'launch: nas');
      expect(mini, lessThanOrEqualTo(1), reason: 'launch: mini');
      for (var i = 1; i <= 5; i++) {
        await r.tick();
        final nasNow = r.servers.probesOf(_wi212NasId);
        final miniNow = r.servers.probesOf(_wi212MiniId);
        expect(nasNow - nas, lessThanOrEqualTo(1), reason: 'tick $i: nas');
        expect(miniNow - mini, lessThanOrEqualTo(1), reason: 'tick $i: mini');
        nas = nasNow;
        mini = miniNow;
      }
      expect(r.queue.enqueueCalls, 0, reason: 'no run while nobody answers');
      expect(r.h.runner.calls, isEmpty);
      expect(r.h.cli.calls, isEmpty);

      final work = r.view(_wi212Work);
      final w1 = _wi212Row(work, 'w-icloud');
      final w2 = _wi212Row(work, 'w-gdrive');
      expect(w1.waiting, DestinationWaiting.serverUnreachable);
      expect(w1.dueSince, DateTime.utc(2026, 11, 20, 6));
      expect(w1.failure, isNull, reason: 'waiting is not a failure');
      expect(w2.waiting, DestinationWaiting.serverUnreachable);
      expect(w2.dueSince, DateTime.utc(2026, 11, 20, 11));
      expect(work.warningLine, isNull, reason: 'waiting never warns');
      expect(
        _wi212Row(r.view(_wi212Notes), 'n-icloud').waiting,
        DestinationWaiting.serverUnreachable,
      );
      expect(r.view(_wi212Notes).warningLine, isNull);

      // nas answers: its two due destinations run once each.
      r.up(_wi212NasId);
      await r.tick();
      expect(
        r.jobs,
        unorderedEquals([
          (_wi212Work, 'w-icloud', false),
          (_wi212Work, 'w-gdrive', false),
        ]),
      );

      // mini answers too.
      r.up(_wi212MiniId);
      await r.tick();
      await r.tick(3);
      expect(
        r.jobs,
        unorderedEquals([
          (_wi212Work, 'w-icloud', false),
          (_wi212Work, 'w-gdrive', false),
          (_wi212Notes, 'n-icloud', false),
        ]),
        reason: 'exactly 1 run per due destination',
      );
      expect(
        _wi212Row(r.view(_wi212Work), 'w-icloud').waiting,
        isNull,
        reason: 'no longer waiting once nas answers',
      );
    });

    test('a server that answers between ticks is checked once when it answers again', () async {
      final d1 = _wi212Cloud('w-icloud');
      final r = await _wi212rig(
        desktop: {
          _wi212Work: [d1],
        },
        down: {_wi212NasId},
        before: (r) => r.setHosted(
          _wi212Work,
          d1,
          _wi212Ok(_wi212T0.subtract(const Duration(hours: 30))),
        ),
      );
      await r.tick(2);
      expect(r.queue.enqueueCalls, 0);
      expect(
        _wi212Row(r.view(_wi212Work), 'w-icloud').waiting,
        DestinationWaiting.serverUnreachable,
      );
      r.up(_wi212NasId);
      // No tick: the check runs when the server answers (R20), not at the
      // next minute.
      await r.settle();
      expect(r.jobs, [(_wi212Work, 'w-icloud', false)]);
      await r.tick(3);
      expect(r.jobs, hasLength(1), reason: 'checked once');
    });

    test('the open vault\'s destinations answering again checks the desktop destinations at once', () async {
      final d1 = _wi212Cloud('w-icloud');
      final r = await _wi212rig(
        open: _wi212Work,
        desktop: {
          _wi212Work: [d1],
        },
        down: {_wi212NasId},
        before: (r) => r.setHosted(
          _wi212Work,
          d1,
          _wi212Ok(_wi212T0.subtract(const Duration(hours: 30))),
        ),
      );
      expect(r.queue.enqueueCalls, 0);
      expect(r.view(_wi212Work).backUpNowDisabledReason, isNotNull);

      // The server answers again, but its connection status is not touched:
      // only a destinations GET of the open vault shows it.
      r.servers.kinds[_wi212NasId] = ServerProbeKind.connected;
      r.api(_wi212Work).comeBack();
      r.controller.openSheet(_wi212Work);
      await r.settle();

      expect(r.view(_wi212Work).backUpNowDisabledReason, isNull);
      expect(r.jobs, [(_wi212Work, 'w-icloud', false)], reason: 'no tick');
      await r.tick(3);
      expect(r.jobs, hasLength(1), reason: 'checked once');
    });

    test('two hosted vaults on one server get one probe per tick while it is down, and another server answering in that tick adds none', () async {
      final d1 = _wi212Cloud('w-icloud');
      final d2 = _wi212Cloud(
        'p-icloud',
        schedule: const BackupScheduleEveryHours(12),
      );
      final d3 = _wi212Cloud('n-icloud');
      final longAgo = _wi212Ok(_wi212T0.subtract(const Duration(hours: 30)));
      final r = await _wi212rig(
        desktop: {
          _wi212Work: [d1],
          _wi212Projects: [d2],
          _wi212Notes: [d3],
        },
        apis: {_wi212Projects: FakeHostedBackupApi()..vaultFolder = 'projects'},
        down: {_wi212NasId, _wi212MiniId},
        before: (r) {
          r.setHosted(_wi212Work, d1, longAgo);
          r.setHosted(_wi212Projects, d2, longAgo);
          r.setHosted(_wi212Notes, d3, longAgo);
        },
      );
      expect(r.servers.probesOf(_wi212NasId), 1, reason: 'launch: per server');

      for (var i = 1; i <= 5; i++) {
        final nas = r.servers.probesOf(_wi212NasId);
        final mini = r.servers.probesOf(_wi212MiniId);
        await r.tick();
        expect(r.servers.probesOf(_wi212NasId) - nas, 1, reason: 'tick $i');
        expect(r.servers.probesOf(_wi212MiniId) - mini, 1, reason: 'tick $i');
      }
      expect(r.queue.enqueueCalls, 0);

      // Still inside the last tick, mini answers: a second check runs, and it
      // reuses this tick's probe of nas.
      final nas = r.servers.probesOf(_wi212NasId);
      r.up(_wi212MiniId);
      await r.settle();
      expect(r.jobs, [(_wi212Notes, 'n-icloud', false)]);
      expect(r.servers.probesOf(_wi212NasId), nas, reason: 'no second probe');

      r.up(_wi212NasId);
      await r.tick();
      expect(
        r.jobs,
        unorderedEquals([
          (_wi212Notes, 'n-icloud', false),
          (_wi212Work, 'w-icloud', false),
          (_wi212Projects, 'p-icloud', false),
        ]),
        reason: 'exactly 1 run per due destination',
      );
    });

    test('a hosted server is not probed while none of its vaults has a due desktop destination', () async {
      final d = _wi212Cloud('w-icloud');
      final r = await _wi212rig(
        open: _wi212Work,
        desktop: {
          _wi212Work: [d],
          _wi212Notes: const [],
        },
        before: (r) => r.setHosted(_wi212Work, d, _wi212Ok(_wi212T0)),
      );
      await r.tick(5);
      expect(r.servers.probes, isEmpty, reason: 'nothing due, nothing probed');
      expect(r.queue.enqueueCalls, 0);
    });

    test('a hosted desktop destination that never ran is due and enqueued once its server answers', () async {
      final d = _wi212Cloud('w-icloud');
      final r = await _wi212rig(
        open: _wi212Work,
        desktop: {
          _wi212Work: [d],
        },
      );
      expect(r.jobs, [(_wi212Work, 'w-icloud', false)]);
      expect(r.servers.probesOf(_wi212NasId), 1);
      await r.tick(2);
      expect(r.jobs, hasLength(1), reason: 'once');
    });

    test('the default probe sends GET /api/v1/info with the saved access token and reads the keychain once for many probes', () async {
      final tokens = FakeTokenStore({_wi212NasId: 'nas-access-token-1'});
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/v1/info') {
          return http.Response(
            jsonEncode({'api_version': kApiVersion, 'server_version': '0.8.0'}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{}', 404);
      });
      final h = await createBackupContainer(
        clock: FakeClock(_wi212T0),
        noHostedApi: true,
        prefs: _wi212Prefs,
        overrides: [
          tokenStoreProvider.overrideWithValue(tokens),
          hostedHttpClientProvider.overrideWithValue(client),
        ],
      );
      final probe = h.read(backupServerProbeProvider);

      final first = await probe(_wi212NasId);
      await probe(_wi212NasId);
      await probe(_wi212NasId);

      expect(first.kind == ServerProbeKind.connected, isTrue);
      expect(requests, hasLength(3));
      for (final request in requests) {
        expect(request.method, 'GET');
        expect(request.url.host, 'nas.test');
        expect(request.url.path, '/api/v1/info');
        expect(
          request.headers['authorization'] ?? request.headers['Authorization'],
          'Bearer nas-access-token-1',
        );
      }
      expect(
        tokens.calls.where((c) => c == 'read $_wi212NasId'),
        hasLength(1),
        reason: 'one keychain read per app run, never per tick',
      );

      final unknown = await probe('srv-unsaved');
      expect(unknown.kind == ServerProbeKind.unauthorized, isTrue);
      expect(requests, hasLength(3), reason: 'nothing sent for no server');
    });
  });

  // -------------------------------------------------------------------------
  // AC4: retry of a pending failure
  // -------------------------------------------------------------------------
  group('retry', () {
    test('a recorded failure is retried at retryAt and not before', () async {
      final a = _wi212LocalVault('My Vault');
      final d = _wi212Cloud('a-icloud');
      // every 24 h, last success 30 h ago, last attempt failed 10 min ago:
      // without the pending failure it would be due now; R31 retries an
      // hour after the attempt, at 12:50Z.
      final attempt = _wi212T0.subtract(const Duration(minutes: 10));
      final r = await _wi212rig(
        open: a,
        desktop: {
          a: [d],
        },
        before: (r) => r.setLocal(
          a,
          d,
          _wi212Failed(
            attempt,
            lastSuccess: _wi212T0.subtract(const Duration(hours: 30)),
          ),
        ),
      );

      final row = _wi212Row(r.view(a), 'a-icloud');
      expect(row.retryAt, DateTime.utc(2026, 11, 20, 12, 50));
      expect(row.failure?.code, 'backup_destination_unavailable');
      expect(r.queue.enqueueCalls, 0, reason: 'not before retryAt');

      await r.tick(49);
      expect(r.queue.enqueueCalls, 0, reason: '12:49Z');
      await r.tick();
      expect(r.jobs, [(a, 'a-icloud', false)], reason: '12:50Z');
    });

    test('a daily destination with a failure pending retries an hour after the attempt, not at once', () async {
      final a = _wi212LocalVault('My Vault');
      final d = _wi212Cloud(
        'a-daily',
        schedule: const BackupScheduleDaily(BackupWallTime(3, 0)),
      );
      // Last success the 18th; the 19th and 20th slots missed; the attempt
      // at 11:30Z failed. retryAt = min(12:30Z, next slot 21st 02:00Z).
      final r = await _wi212rig(
        open: a,
        desktop: {
          a: [d],
        },
        before: (r) => r.setLocal(
          a,
          d,
          _wi212Failed(
            DateTime.utc(2026, 11, 20, 11, 30),
            lastSuccess: DateTime.utc(2026, 11, 18, 2),
          ),
        ),
      );
      expect(
        _wi212Row(r.view(a), 'a-daily').retryAt,
        DateTime.utc(2026, 11, 20, 12, 30),
      );
      await r.tick(29);
      expect(r.queue.enqueueCalls, 0, reason: '12:29Z');
      await r.tick();
      expect(r.jobs, [(a, 'a-daily', false)], reason: '12:30Z');
    });

    test('a failure kept in memory by the queue shows on its row and is retried by the fake clock an hour later', () async {
      final a = _wi212LocalVault('My Vault');
      final d = _wi212Cloud('a-icloud');
      final r = await _wi212rig(
        desktop: {
          a: [d],
        },
        before: (r) => r.setLocal(
          a,
          d,
          _wi212Ok(_wi212T0.subtract(const Duration(hours: 25))),
        ),
      );
      expect(r.queue.enqueued, hasLength(1), reason: 'due at launch');

      await r.tick(); // 12:01Z: the run ends; the CLI recorded nothing.
      final endedAt = r.clock.now();
      final failure = DestinationFailure(
        code: 'network_filesystem',
        message: 'the backup folder is on a network volume',
        at: endedAt,
        recorded: false,
      );
      r.queue.finish('a-icloud', endedAt, failure: failure);
      await r.settle();

      final row = _wi212Row(r.view(a), 'a-icloud');
      expect(row.failure, failure, reason: 'R26: shown on its row');
      expect(row.retryAt, endedAt.add(const Duration(hours: 1)));
      expect(r.view(a).warningLine, 'icloud drive backup failed');

      await r.tick(59);
      expect(r.queue.enqueued, hasLength(1), reason: '13:00Z: not yet');
      await r.tick();
      expect(r.queue.enqueued, hasLength(2), reason: '13:01Z: retried');
      expect(r.queue.enqueued.last.manual, isFalse);
    });
  });

  // -------------------------------------------------------------------------
  // AC5: back up now
  // -------------------------------------------------------------------------
  group('back up now', () {
    /// work on nas: `default` already running, `dest-2` idle, and one
    /// desktop destination backed up an hour ago (not due).
    Future<_Wi212Rig> hostedRig(FakeHostedBackupApi api) async {
      final desk = _wi212Cloud('w-icloud');
      api.server = _wi212Saved([
        _wi212ServerDest('default', _wi212Backups, inProgress: true),
        _wi212ServerDest(
          'dest-2',
          _wi212Archive,
          status: _wi212Ok(_wi212T0.subtract(const Duration(hours: 3))),
        ),
      ]);
      return _wi212rig(
        open: _wi212Work,
        apis: {_wi212Work: api},
        desktop: {
          _wi212Work: [desk],
        },
        before: (r) => r.setHosted(
          _wi212Work,
          desk,
          _wi212Ok(_wi212T0.subtract(const Duration(hours: 1))),
        ),
      );
    }

    test('vault-wide back up now with one server destination running starts the other and enqueues the desktop one, with no error', () async {
      final r = await hostedRig(FakeHostedBackupApi());
      final api = r.api(_wi212Work);
      expect(api.runs, isEmpty, reason: 'the server runs its own schedule');
      expect(r.queue.enqueueCalls, 0);

      await r.controller.backUpNow(_wi212Work);
      await r.settle();

      expect(api.runs.where((id) => id == 'dest-2'), hasLength(1));
      expect(api.runs, ['dest-2'], reason: 'the running one is skipped');
      expect(r.jobs, [(_wi212Work, 'w-icloud', true)]);
      final view = r.view(_wi212Work);
      for (final d in [...?view.server?.destinations, ...view.desktop]) {
        expect(d.failure, isNull, reason: '${d.id}: a 409 is not an error');
      }
      expect(view.warningLine, isNull);
    });

    test('vault-wide back up now whose 409 answers a destination that began running meanwhile skips it and runs the rest with no error', () async {
      final r = await hostedRig(FakeHostedBackupApi());
      final api = r.api(_wi212Work);
      // The list the controller holds shows both idle; the server already
      // runs `default` (another computer started it a moment ago).
      api.server = _wi212Saved([
        _wi212ServerDest('default', _wi212Backups),
        _wi212ServerDest(
          'dest-2',
          _wi212Archive,
          status: _wi212Ok(_wi212T0.subtract(const Duration(hours: 3))),
        ),
      ]);
      r.controller.openSheet(_wi212Work);
      await r.settle();
      expect(
        _wi212Row(r.view(_wi212Work), 'default').inProgress,
        isFalse,
        reason: 'listed idle',
      );
      api.runScript.add(const DestinationRunAlreadyRunning());

      await r.controller.backUpNow(_wi212Work);
      await r.settle();

      expect(api.runs, ['default', 'dest-2'], reason: 'the 409 stops nothing');
      expect(r.jobs, [(_wi212Work, 'w-icloud', true)]);
      final view = r.view(_wi212Work);
      for (final d in [...?view.server?.destinations, ...view.desktop]) {
        expect(d.failure, isNull, reason: '${d.id}: a 409 is not an error');
      }
      expect(view.warningLine, isNull);
    });

    test('vault-wide back up now whose server stops answering mid-way enqueues no desktop destination', () async {
      final r = await hostedRig(FakeHostedBackupApi());
      final api = r.api(_wi212Work);
      expect(r.view(_wi212Work).backUpNowDisabledReason, isNull);

      // Dies after the last read: only the run request finds out.
      api.goUnreachable();
      await r.controller.backUpNow(_wi212Work);
      await r.settle();

      expect(r.queue.enqueueCalls, 0, reason: 'nobody answers: nothing runs');
      expect(r.view(_wi212Work).backUpNowDisabledReason, isNotNull);
    });

    test('vault-wide back up now on a too-old server sends one legacy POST and enqueues the desktop destination', () async {
      final api = _Wi212StickyApi()..sticky = const DestinationsServerTooOld();
      final r = await hostedRig(api);
      expect(api.startCalls, 0);

      await r.controller.backUpNow(_wi212Work);
      await r.settle();

      expect(api.startCalls, 1, reason: 'P7: legacy POST …/backup');
      expect(api.runs, isEmpty);
      expect(r.jobs, [(_wi212Work, 'w-icloud', true)]);
    });

    test('a row back up now runs that destination only', () async {
      final r = await hostedRig(FakeHostedBackupApi());
      final api = r.api(_wi212Work);

      await r.controller.backUpDestinationNow(_wi212Work, 'dest-2');
      await r.settle();
      expect(api.runs, ['dest-2']);
      expect(r.queue.enqueueCalls, 0);

      await r.controller.backUpDestinationNow(_wi212Work, 'w-icloud');
      await r.settle();
      expect(r.jobs, [(_wi212Work, 'w-icloud', true)]);
      expect(api.runs, ['dest-2'], reason: 'no server run for a desktop row');
    });

    test('vault-wide back up now on a local vault enqueues each desktop destination as a manual run', () async {
      final a = _wi212LocalVault('My Vault');
      final d1 = _wi212Cloud('a-icloud');
      final d2 = _wi212Folder('a-folder', '/media/usb/Memex Backups');
      final r = await _wi212rig(
        open: a,
        desktop: {
          a: [d1, d2],
        },
        before: (r) {
          r.setLocal(a, d1, _wi212Ok(_wi212T0));
          r.setLocal(a, d2, _wi212Ok(_wi212T0));
        },
      );
      expect(r.queue.enqueueCalls, 0);
      await r.controller.backUpNow(a);
      await r.settle();
      expect(
        r.jobs,
        unorderedEquals([(a, 'a-icloud', true), (a, 'a-folder', true)]),
      );
    });
  });

  // -------------------------------------------------------------------------
  // AC6: offline
  // -------------------------------------------------------------------------
  group('offline', () {
    final straightOrCurly = anyOf("nas isn't answering", 'nas isn’t answering');

    test('while the server does not answer back up now is disabled and server rows carry the last-known status time', () async {
      final success = _wi212T0.subtract(const Duration(hours: 9));
      final api = FakeHostedBackupApi()
        ..server = _wi212Saved([
          _wi212ServerDest('default', _wi212Backups, status: _wi212Ok(success)),
        ]);
      final r = await _wi212rig(open: _wi212Work, apis: {_wi212Work: api});
      expect(r.view(_wi212Work).server?.state, ServerGroupState.listed);
      expect(r.view(_wi212Work).backUpNowDisabledReason, isNull);
      final readAt = r.clock.now();

      r.down(_wi212NasId);
      await r.tick();

      final view = r.view(_wi212Work);
      expect(view.backUpNowDisabledReason, straightOrCurly);
      expect(view.server?.state, ServerGroupState.offline);
      expect(view.server?.asOf, readAt);
      final row = _wi212Row(view, 'default');
      expect(row.asOf, readAt, reason: 'the row says "as of <time>"');
      expect(row.status?.lastSuccessAt, success, reason: 'last known');
      expect(view.warningLine, isNull);

      r.up(_wi212NasId);
      await r.tick();
      expect(r.view(_wi212Work).backUpNowDisabledReason, isNull);
      expect(r.view(_wi212Work).server?.state, ServerGroupState.listed);
    });

    test('with no last-known status the server group is the can\'t-reach state and back up now is disabled', () async {
      final r = await _wi212rig(open: _wi212Work, down: {_wi212NasId});
      final view = r.view(_wi212Work);
      expect(view.server?.state, ServerGroupState.nothingKnownYet);
      expect(view.server?.destinations, isEmpty);
      expect(view.backUpNowDisabledReason, straightOrCurly);
    });
  });

  // -------------------------------------------------------------------------
  // AC7: vault gone, too old, not configured
  // -------------------------------------------------------------------------
  group('server group states', () {
    test('a destinations GET answering VaultGone records the failure on each desktop row of that vault', () async {
      final d1 = _wi212Cloud('w-icloud');
      final d2 = _wi212Cloud(
        'w-gdrive',
        provider: BackupProvider.googleDrive,
        account: 'someone@example.com',
      );
      final api = _Wi212StickyApi()..sticky = const DestinationsVaultGone();
      final r = await _wi212rig(
        open: _wi212Work,
        apis: {_wi212Work: api},
        desktop: {
          _wi212Work: [d1, d2],
        },
        before: (r) {
          r.setHosted(_wi212Work, d1, _wi212Ok(_wi212T0));
          r.setHosted(_wi212Work, d2, _wi212Ok(_wi212T0));
        },
      );
      final view = r.view(_wi212Work);
      for (final id in ['w-icloud', 'w-gdrive']) {
        final row = _wi212Row(view, id);
        expect(row.failure?.code, 'vault_not_found', reason: id);
        expect(row.waiting, isNull, reason: '$id: a failure, not waiting');
      }
      expect(view.warningLine, '2 of 2 backups failed');
    });

    test(
      'a too-old server shows the too-old group state with the legacy status',
      () async {
        final success = _wi212T0.subtract(const Duration(hours: 9));
        final api = _Wi212StickyApi()
          ..sticky = const DestinationsServerTooOld()
          ..defaultStatus = HostedBackupOk(
            BackupStatus(
              enabled: true,
              keep: 30,
              lastAttemptAt: success,
              lastSuccessAt: success,
              lastResult: 'created',
            ),
          );
        final r = await _wi212rig(open: _wi212Work, apis: {_wi212Work: api});
        final server = r.view(_wi212Work).server;
        expect(server?.state, ServerGroupState.tooOld);
        expect(server?.legacyStatus?.lastSuccessAt, success);
      },
    );

    test('a vault gone from its server retries each desktop destination an hour after it was found gone, and not before', () async {
      final d = _wi212Cloud('w-icloud');
      final api = _Wi212StickyApi()..sticky = const DestinationsVaultGone();
      final r = await _wi212rig(
        open: _wi212Work,
        apis: {_wi212Work: api},
        desktop: {
          _wi212Work: [d],
        },
        // Last backed up 10 h ago on a 24 h schedule: not due by itself.
        before: (r) => r.setHosted(
          _wi212Work,
          d,
          _wi212Ok(_wi212T0.subtract(const Duration(hours: 10))),
        ),
      );
      final goneAt = r.clock.now();
      final row = _wi212Row(r.view(_wi212Work), 'w-icloud');
      expect(row.failure?.code, 'vault_not_found');
      expect(row.failure?.at, goneAt);
      expect(row.retryAt, goneAt.add(const Duration(hours: 1)));
      expect(r.queue.enqueueCalls, 0, reason: 'not due by itself');

      await r.tick(59);
      expect(r.queue.enqueueCalls, 0, reason: 'before goneAt + 1 h');
      await r.tick();
      expect(r.jobs, [(_wi212Work, 'w-icloud', false)], reason: 'at +1 h');
      await r.tick(3);
      expect(r.jobs, hasLength(1), reason: 'once');
    });

    test('a server with no backup directory that still lists saved destinations keeps their rows and warns that the location is missing', () async {
      final d = _wi212Cloud('w-icloud');
      final api = FakeHostedBackupApi()
        ..server = HostedDestinations(
          locations: const [],
          defaultKeep: 30,
          timeZone: const HostedTimeZone(name: 'UTC', utcOffsetMinutes: 0),
          saved: true,
          revision: 3,
          destinations: [
            _wi212ServerDest(
              'default',
              _wi212Archive,
              status: BackupStatus(
                lastAttemptAt: _wi212T0.subtract(const Duration(hours: 2)),
                lastResult: 'backup_location_missing',
                lastError: 'the backup location is missing',
              ),
            ),
          ],
        );
      final r = await _wi212rig(
        open: _wi212Work,
        apis: {_wi212Work: api},
        desktop: {
          _wi212Work: [d],
        },
        before: (r) => r.setHosted(_wi212Work, d, _wi212Ok(_wi212T0)),
      );
      final view = r.view(_wi212Work);
      final server = _wi212Server(view);
      expect(server.state, ServerGroupState.listed);
      expect(server.revision, 3);
      final row = _wi212Row(view, 'default');
      expect(row.failure?.code, 'backup_location_missing');
      expect(row.failure?.at, isNull, reason: 'D25: no "failed at"');
      expect(view.warningLine, 'nas · /mnt/archive backup location missing');
      expect(view.card.state, BackupCardState.failed);
      expect(view.desktop.map((d) => d.id), ['w-icloud']);
    });

    test('a server without backup locations shows the not-configured state and keeps the desktop rows', () async {
      final d = _wi212Cloud('w-icloud');
      final api = FakeHostedBackupApi()
        ..server = fakeServerDestinations(locations: const []);
      final r = await _wi212rig(
        open: _wi212Work,
        apis: {_wi212Work: api},
        desktop: {
          _wi212Work: [d],
        },
        before: (r) => r.setHosted(_wi212Work, d, _wi212Ok(_wi212T0)),
      );
      final view = r.view(_wi212Work);
      expect(view.server?.state, ServerGroupState.notConfigured);
      expect(view.desktop.map((d) => d.id), ['w-icloud']);
    });
  });

  // -------------------------------------------------------------------------
  // AC8: saving server destinations
  // -------------------------------------------------------------------------
  group('save server destinations', () {
    List<HostedDestinationEntry> entries() => [
      const HostedDestinationEntry(
        id: 'default',
        locationId: fakeLocationId,
        schedule: BackupScheduleEveryHours(24),
        onlyWhenChanged: true,
        keep: 30,
      ),
      HostedDestinationEntry(
        locationId: _wi212Archive.id,
        schedule: const BackupScheduleDaily(BackupWallTime(3, 0)),
        onlyWhenChanged: false,
        keep: 14,
      ),
    ];

    FakeHostedBackupApi twoLocations() => FakeHostedBackupApi()
      ..server = fakeServerDestinations(
        locations: [_wi212Backups, _wi212Archive],
      );

    test('a save with a stale revision re-reads once and exposes the conflict state', () async {
      final api = twoLocations();
      final r = await _wi212rig(open: _wi212Work, apis: {_wi212Work: api});
      expect(r.view(_wi212Work).server?.revision, 0);
      // Another computer saves first.
      await api.saveDestinations(0, entries());
      final gets = api.destinationsCalls;

      final result = await r.controller.saveServerDestinations(
        _wi212Work,
        revision: 0,
        entries: entries(),
      );
      await r.settle();

      expect(result, isA<DestinationsConflict>());
      expect(api.destinationsCalls - gets, 1, reason: 're-reads once');
      final server = _wi212Server(r.view(_wi212Work));
      expect(server.conflict, isTrue);
      expect(server.revision, 1, reason: 'the re-read list');
      expect(r.shown(_wi212Work)?.server?.conflict, isTrue);

      // Saving again on the re-read revision clears the conflict.
      final again = await r.controller.saveServerDestinations(
        _wi212Work,
        revision: 1,
        entries: entries(),
      );
      await r.settle();
      expect(again, isA<DestinationsSaved>());
      expect(r.view(_wi212Work).server?.conflict, isFalse);
      expect(r.view(_wi212Work).server?.revision, 2);
    });

    test(
      'a successful save updates the view from the PUT body with no extra GET',
      () async {
        final api = twoLocations();
        final r = await _wi212rig(open: _wi212Work, apis: {_wi212Work: api});
        final gets = api.destinationsCalls;
        expect(gets, greaterThanOrEqualTo(1));

        final result = await r.controller.saveServerDestinations(
          _wi212Work,
          revision: 0,
          entries: entries(),
        );
        await r.settle();

        expect(result, isA<DestinationsSaved>());
        expect(api.destinationsCalls, gets, reason: '0 extra GETs');
        expect(api.saves.single.revision, 0);
        final server = _wi212Server(r.view(_wi212Work));
        expect(server.revision, 1);
        expect(server.conflict, isFalse);
        expect(server.destinations.map((d) => d.id), ['default', 'dest-1']);
        final added = _wi212Row(r.view(_wi212Work), 'dest-1');
        expect(
          added.place,
          const ServerPlace(
            serverName: 'nas',
            locationId: _wi212ArchiveId,
            locationPath: '/mnt/archive',
          ),
        );
        expect(added.keep, 14);
        expect(r.shown(_wi212Work)?.server?.destinations.map((d) => d.id), [
          'default',
          'dest-1',
        ], reason: 'published to widgets');
      },
    );
  });

  // -------------------------------------------------------------------------
  // AC9: polling
  // -------------------------------------------------------------------------
  group('polling', () {
    test('the open hosted vault\'s destinations are fetched on open and on every tick', () async {
      final a = _wi212LocalVault('My Vault');
      final r = await _wi212rig(open: a);
      final api = r.api(_wi212Work);
      expect(api.destinationsCalls, 0, reason: 'not open, nothing listed');

      await r.open(_wi212Work);
      expect(api.destinationsCalls, 1, reason: 'on open');
      expect(r.view(_wi212Work).server?.state, ServerGroupState.listed);

      await r.tick();
      expect(api.destinationsCalls, 2);
      await r.tick();
      expect(api.destinationsCalls, 3);

      await r.open(a);
      await r.tick(3);
      expect(api.destinationsCalls, 3, reason: 'no longer open');
    });

    test('while the sheet is open and a run is in progress the destinations are fetched every 2 s, and polling stops when the run ends', () async {
      final api = FakeHostedBackupApi()
        ..server = _wi212Saved([
          _wi212ServerDest('default', _wi212Backups, inProgress: true),
        ]);
      final r = await _wi212rig(open: _wi212Work, apis: {_wi212Work: api});
      // Ticks fall at 12:01Z; work inside the first minute.
      r.controller.openSheet(_wi212Work);
      await r.settle();
      final opened = api.destinationsCalls;

      await r.advance(const Duration(seconds: 2));
      expect(api.destinationsCalls - opened, 1);
      await r.advance(const Duration(seconds: 2));
      expect(api.destinationsCalls - opened, 2);

      api.finishRun('default', _wi212Ok(r.clock.now()));
      await r.advance(const Duration(seconds: 2));
      expect(api.destinationsCalls - opened, 3, reason: 'sees the end');
      expect(_wi212Row(r.view(_wi212Work), 'default').inProgress, isFalse);
      await r.advance(const Duration(seconds: 20));
      expect(api.destinationsCalls - opened, 3, reason: 'stopped');
    });

    test('with the sheet closed a run in progress is never polled', () async {
      final api = FakeHostedBackupApi()
        ..server = _wi212Saved([
          _wi212ServerDest('default', _wi212Backups, inProgress: true),
        ]);
      final r = await _wi212rig(open: _wi212Work, apis: {_wi212Work: api});
      expect(api.destinationsCalls, 1, reason: 'fetched on open');
      expect(_wi212Row(r.view(_wi212Work), 'default').inProgress, isTrue);

      await r.advance(const Duration(seconds: 50));
      expect(api.destinationsCalls, 1, reason: 'sheet closed: 0 polls');

      r.controller.openSheet(_wi212Work);
      await r.settle();
      await r.advance(const Duration(seconds: 4));
      final beforeClose = api.destinationsCalls;
      expect(beforeClose, greaterThan(1));

      r.controller.closeSheet(_wi212Work);
      await r.settle();
      await r.advance(const Duration(seconds: 5));
      expect(api.destinationsCalls, beforeClose, reason: 'closed: 0 polls');
    });

    test('an open sheet with no run in progress re-reads once and then does not poll', () async {
      final api = FakeHostedBackupApi();
      final r = await _wi212rig(open: _wi212Work, apis: {_wi212Work: api});
      final before = api.destinationsCalls;

      r.controller.openSheet(_wi212Work);
      await r.settle();
      expect(api.destinationsCalls - before, 1, reason: 'the sheet re-reads');
      await r.advance(const Duration(seconds: 50));
      expect(api.destinationsCalls - before, 1, reason: 'nothing running');
    });
  });

  // -------------------------------------------------------------------------
  // AC10: the warning line for the open vault and the picker vaults
  // -------------------------------------------------------------------------
  group('warning line', () {
    test('the open vault\'s warning line names its one failed destination, or counts several', () async {
      final a = _wi212LocalVault('My Vault');
      final d1 = _wi212Cloud('a-icloud');
      final d2 = _wi212Cloud(
        'a-gdrive',
        provider: BackupProvider.googleDrive,
        account: 'someone@example.com',
      );
      final d3 = _wi212Folder('a-folder', '/media/usb/Memex Backups');
      final attempt = _wi212T0.subtract(const Duration(minutes: 10));
      final r = await _wi212rig(
        open: a,
        desktop: {
          a: [d1, d2, d3],
        },
        before: (r) {
          r.setLocal(a, d1, _wi212Failed(attempt));
          r.setLocal(a, d2, _wi212Ok(attempt));
          r.setLocal(a, d3, _wi212Ok(attempt));
        },
      );
      expect(r.view(a).warningLine, 'icloud drive backup failed');
      expect(r.shown(a)?.warningLine, 'icloud drive backup failed');

      // The google drive run ends with a recorded failure: re-read at once.
      await r.controller.backUpDestinationNow(a, 'a-gdrive');
      await r.settle();
      final now = r.clock.now();
      r.setLocal(a, d2, _wi212Failed(now, lastSuccess: attempt));
      r.queue.finish('a-gdrive', now);
      await r.settle();
      expect(r.view(a).warningLine, '2 of 3 backups failed');
    });

    test('a vault that is not open carries its warning line after its run ends, for the picker', () async {
      final a = _wi212LocalVault('My Vault');
      final b = _wi212LocalVault('Work Vault');
      final db = _wi212Cloud(
        'b-gdrive',
        provider: BackupProvider.googleDrive,
        account: 'someone@example.com',
      );
      final r = await _wi212rig(
        open: a,
        desktop: {
          b: [db],
        },
      );
      expect(r.jobs, [(b, 'b-gdrive', false)]);
      expect(r.view(b).warningLine, isNull);

      final now = r.clock.now();
      r.setLocal(b, db, _wi212Failed(now));
      r.queue.finish('b-gdrive', now);
      await r.settle();

      expect(r.view(b).warningLine, 'google drive backup failed');
      expect(r.shown(b)?.warningLine, 'google drive backup failed');
      r.controller.pickerOpened([a, b]);
      await r.settle();
      expect(r.view(b).warningLine, 'google drive backup failed');

      // A success clears it.
      final later = r.clock.now();
      r.setLocal(b, db, _wi212Ok(later));
      await r.controller.backUpDestinationNow(b, 'b-gdrive');
      await r.settle();
      r.queue.finish('b-gdrive', later);
      await r.settle();
      expect(r.view(b).warningLine, isNull);
    });

    test('opening the picker fetches the destinations of each listed hosted vault on a connected server and shows its warning line', () async {
      final failed = _wi212T0.subtract(const Duration(hours: 2));
      final work = FakeHostedBackupApi()
        ..server = _wi212Saved([
          _wi212ServerDest(
            'default',
            _wi212Backups,
            status: BackupStatus(
              lastAttemptAt: failed,
              lastResult: 'backup_failed',
              lastError: 'disk full',
            ),
          ),
        ]);
      final notes = FakeHostedBackupApi()..vaultFolder = 'notes';
      final r = await _wi212rig(
        apis: {_wi212Work: work, _wi212Notes: notes},
        down: {_wi212MiniId},
      );
      final workGets = work.destinationsCalls;

      r.controller.pickerOpened([_wi212Work, _wi212Notes]);
      await r.settle();

      expect(work.destinationsCalls - workGets, 1, reason: 'nas answers');
      expect(notes.destinationsCalls, 0, reason: 'mini is not connected');
      expect(r.view(_wi212Work).warningLine, 'nas · /backups backup failed');
      expect(r.shown(_wi212Work)?.warningLine, 'nas · /backups backup failed');
    });

    test('opening the picker re-reads the state of a local vault that is not open and of a hosted vault', () async {
      final a = _wi212LocalVault('My Vault');
      final b = _wi212LocalVault('Work Vault');
      final db = _wi212Folder('b-folder', '/media/usb/Memex Backups');
      final dw = _wi212Cloud('w-icloud');
      final r = await _wi212rig(
        open: a,
        desktop: {
          b: [db],
          _wi212Work: [dw],
        },
        before: (r) {
          r.setLocal(b, db, _wi212Ok(_wi212T0));
          r.setHosted(_wi212Work, dw, _wi212Ok(_wi212T0));
        },
      );
      expect(r.view(b).warningLine, isNull);
      expect(r.view(_wi212Work).warningLine, isNull);
      expect(r.queue.enqueueCalls, 0, reason: 'nothing due');

      // Something else wrote the state files (a scheduled `memex backup`,
      // another run of the app): no run of ours ended.
      final failedAt = r.clock.now().subtract(const Duration(minutes: 5));
      final lastOk = _wi212T0.subtract(const Duration(hours: 1));
      r.setLocal(b, db, _wi212Failed(failedAt, lastSuccess: lastOk));
      r.setHosted(_wi212Work, dw, _wi212Failed(failedAt, lastSuccess: lastOk));
      await r.settle();
      expect(r.view(b).warningLine, isNull, reason: 'not read yet');

      r.controller.pickerOpened([a, b, _wi212Work]);
      await r.settle();

      expect(r.view(b).warningLine, 'Memex Backups backup failed');
      expect(r.view(_wi212Work).warningLine, 'icloud drive backup failed');
      expect(r.shown(b)?.warningLine, 'Memex Backups backup failed');
      expect(r.shown(_wi212Work)?.warningLine, 'icloud drive backup failed');
    });

    test(
      'a waiting destination never warns, whatever its last recorded attempt',
      () async {
        final d = _wi212Cloud('w-icloud');
        // Its last attempt failed 2 hours ago (retry due), but nas is down:
        // the row waits and nothing warns.
        final r = await _wi212rig(
          desktop: {
            _wi212Work: [d],
          },
          down: {_wi212NasId},
          before: (r) => r.setHosted(
            _wi212Work,
            d,
            _wi212Failed(
              _wi212T0.subtract(const Duration(hours: 2)),
              lastSuccess: _wi212T0.subtract(const Duration(hours: 30)),
            ),
          ),
        );
        final row = _wi212Row(r.view(_wi212Work), 'w-icloud');
        expect(row.waiting, DestinationWaiting.serverUnreachable);
        expect(r.view(_wi212Work).warningLine, isNull);
        expect(r.queue.enqueueCalls, 0);
      },
    );
  });

  // -------------------------------------------------------------------------
  // The view, the actions and the seams (WI "What to build"; not AC-mapped)
  // -------------------------------------------------------------------------
  group('view', () {
    test('server rows come from the GET body, labelled by location, with the server zone when it differs', () async {
      final success = _wi212T0.subtract(const Duration(hours: 9));
      final api = FakeHostedBackupApi()
        ..server = _wi212Saved([
          _wi212ServerDest('default', _wi212Backups, status: _wi212Ok(success)),
          _wi212ServerDest(
            'dest-2',
            _wi212Archive,
            schedule: const BackupScheduleDaily(BackupWallTime(3, 0)),
          ),
        ]);
      final r = await _wi212rig(open: _wi212Work, apis: {_wi212Work: api});
      final server = _wi212Server(r.view(_wi212Work));
      expect(server.serverName, 'nas');
      expect(server.revision, 1);
      expect(server.locations.map((l) => l.id), [
        fakeLocationId,
        _wi212ArchiveId,
      ]);
      final row = _wi212Row(r.view(_wi212Work), 'default');
      expect(
        row.place,
        const ServerPlace(
          serverName: 'nas',
          locationId: fakeLocationId,
          locationPath: '/backups',
        ),
      );
      expect(row.status?.lastSuccessAt, success);
      expect(row.serverTimeZone?.utcOffsetMinutes, 0);
      expect(
        _wi212Row(r.view(_wi212Work), 'dest-2').schedule,
        const BackupScheduleDaily(BackupWallTime(3, 0)),
      );
    });

    test(
      'the card counts backed-up destinations and keeps the newest success',
      () async {
        final a = _wi212LocalVault('My Vault');
        final d1 = _wi212Cloud('a-icloud');
        final d2 = _wi212Folder('a-folder', '/media/usb/Memex Backups');
        final d3 = _wi212Cloud(
          'a-gdrive',
          provider: BackupProvider.googleDrive,
          account: 'someone@example.com',
        );
        final older = _wi212T0.subtract(const Duration(hours: 5));
        final newer = _wi212T0.subtract(const Duration(hours: 2));
        final r = await _wi212rig(
          open: a,
          desktop: {
            a: [d1, d2, d3],
          },
          before: (r) {
            r.setLocal(a, d1, _wi212Ok(older));
            r.setLocal(a, d2, _wi212Ok(newer));
            r.setLocal(
              a,
              d3,
              _wi212Failed(
                _wi212T0.subtract(const Duration(minutes: 5)),
                lastSuccess: older,
              ),
            );
          },
        );
        final card = r.view(a).card;
        expect(card.state, BackupCardState.failed);
        expect(card.total, 3);
        expect(card.backedUp, 2);
        expect(card.newestSuccessAt, newer);
        expect(card.newestSuccessPlace, d2.place);
        expect(card.failed.map((d) => d.id), ['a-gdrive']);
      },
    );

    test('a vault with no destinations reads as the empty card', () async {
      final a = _wi212LocalVault('My Vault');
      final d = _wi212Cloud('a-icloud');
      final r = await _wi212rig(
        open: a,
        desktop: {
          a: [d],
        },
        before: (r) => r.setLocal(a, d, _wi212Ok(_wi212T0)),
      );
      expect(r.view(a).card.state, BackupCardState.success);
      await r.controller.removeDesktopDestination(a, 'a-icloud');
      await r.settle();
      expect(r.view(a).desktop, isEmpty);
      expect(r.view(a).card.state, BackupCardState.empty);
    });
  });

  group('desktop checks, edges', () {
    test('a local vault whose folder is gone waits as vault folder not found and runs once the folder is back', () async {
      final a = _wi212LocalVault('My Vault');
      final d = _wi212Cloud('a-icloud');
      Directory(a.path).deleteSync();
      final r = await _wi212rig(
        open: a,
        desktop: {
          a: [d],
        },
      );
      await r.tick(2);
      expect(r.queue.enqueueCalls, 0, reason: 'no run for a missing folder');
      final row = _wi212Row(r.view(a), 'a-icloud');
      expect(row.waiting, DestinationWaiting.vaultFolderMissing);
      expect(row.overdue, isFalse);
      expect(
        r.view(a).warningLine,
        isNull,
        reason: 'a waiting row never warns',
      );

      Directory(a.path).createSync();
      await r.tick();
      expect(r.jobs, [(a, 'a-icloud', false)]);
      expect(_wi212Row(r.view(a), 'a-icloud').waiting, isNull);
    });

    test('a run that found the vault locked is not a failure and runs at the next check', () async {
      final a = _wi212LocalVault('My Vault');
      final d = _wi212Cloud('a-icloud');
      final r = await _wi212rig(
        open: a,
        desktop: {
          a: [d],
        },
        before: (r) => r.setLocal(
          a,
          d,
          _wi212Ok(_wi212T0.subtract(const Duration(hours: 30))),
        ),
      );
      expect(r.jobs, hasLength(1));
      r.queue.finish(
        'a-icloud',
        _wi212T0,
        failure: DestinationFailure(
          code: 'backup_in_progress',
          message: 'another backup is running',
          at: _wi212T0,
        ),
      );
      await r.settle();
      expect(_wi212Row(r.view(a), 'a-icloud').failure, isNull);
      expect(r.view(a).warningLine, isNull);

      await r.tick();
      expect(r.jobs, hasLength(2), reason: 'the next check runs it again');
    });

    test('a run that ends while a check is reading histories is not enqueued again from the older read', () async {
      final a = _wi212LocalVault('My Vault');
      final x = _wi212Cloud('a-icloud');
      final reader = _Wi212HoldingReader();
      final r = await _wi212rig(
        open: a,
        reader: reader,
        desktop: {
          a: [x],
        },
        before: (r) => r.setLocal(
          a,
          x,
          _wi212Ok(_wi212T0.subtract(const Duration(hours: 30))),
        ),
      );
      expect(r.jobs, [(a, 'a-icloud', false)], reason: 'due at launch');

      // The next check starts reading the destination's state file: the file
      // still says "30 h ago", and the read is slow.
      final slow = reader.holdNextRead(x.path);
      r.clock.advance(_wi212Minute);
      await r.settle();

      // Meanwhile the run ends and its fresh state is read in.
      final now = r.clock.now();
      r.setLocal(a, x, _wi212Ok(now));
      r.queue.finish('a-icloud', now);
      await r.settle();
      expect(_wi212Row(r.view(a), 'a-icloud').status?.lastSuccessAt, now);

      // The older read lands last. It must not make the destination due.
      slow.complete();
      await r.settle();
      expect(r.queue.enqueueCalls, 1, reason: 'no second backup at once');
      expect(
        _wi212Row(r.view(a), 'a-icloud').status?.lastSuccessAt,
        now,
        reason: 'the newer state stands',
      );
      await r.tick(3);
      expect(r.queue.enqueueCalls, 1);
    });

    test('a run that ends while a check reads other vaults is judged from its fresh state, not enqueued again', () async {
      final a = _wi212LocalVault('My Vault');
      final b = _wi212LocalVault('Work Vault');
      final x = _wi212Cloud('a-icloud');
      final y = _wi212Folder('b-folder', '/media/usb/Memex Backups');
      final reader = _Wi212HoldingReader();
      final longAgo = _wi212Ok(_wi212T0.subtract(const Duration(hours: 30)));
      final r = await _wi212rig(
        reader: reader,
        desktop: {
          a: [x],
          b: [y],
        },
        before: (r) {
          r.setLocal(a, x, longAgo);
          r.setLocal(b, y, longAgo);
        },
      );
      expect(r.queue.enqueueCalls, 2, reason: 'both due at launch');

      // The next check reads a's state, then waits on b's.
      final slowB = reader.holdNextRead(y.path);
      r.clock.advance(_wi212Minute);
      await r.settle();

      // a's run ends; the read of its new state is slow too.
      final now = r.clock.now();
      r.setLocal(a, x, _wi212Ok(now));
      final slowA = reader.holdNextRead(x.path);
      r.queue.finish('a-icloud', now);
      await r.settle();

      slowB.complete();
      await r.settle();
      expect(r.queue.enqueueCalls, 2, reason: 'a is not judged from old news');
      expect(_wi212Row(r.view(a), 'a-icloud').status?.lastSuccessAt, now);

      slowA.complete();
      await r.settle();
      await r.tick(2);
      expect(r.queue.enqueueCalls, 2);
    });

    test('a missing backup location reads as a failure with no time', () async {
      final a = _wi212LocalVault('My Vault');
      final d = _wi212Cloud('a-icloud');
      final r = await _wi212rig(
        open: a,
        desktop: {
          a: [d],
        },
        before: (r) => r.setLocal(
          a,
          d,
          _wi212Failed(
            _wi212T0.subtract(const Duration(minutes: 5)),
            lastSuccess: _wi212T0.subtract(const Duration(hours: 3)),
            code: 'backup_location_missing',
          ),
        ),
      );
      final failure = _wi212Row(r.view(a), 'a-icloud').failure;
      expect(failure?.code, 'backup_location_missing');
      expect(failure?.at, isNull, reason: 'D25: never "failed at <time>"');
    });

    test(
      'a row back up now on a hosted vault whose server is down starts nothing',
      () async {
        final d = _wi212Cloud('w-icloud');
        final r = await _wi212rig(
          open: _wi212Work,
          desktop: {
            _wi212Work: [d],
          },
          down: {_wi212NasId},
          before: (r) => r.setHosted(_wi212Work, d, _wi212Ok(_wi212T0)),
        );
        await r.controller.backUpDestinationNow(_wi212Work, 'w-icloud');
        await r.controller.backUpNow(_wi212Work);
        await r.settle();
        expect(r.queue.enqueueCalls, 0);
      },
    );
  });

  group('desktop destination actions', () {
    test('adding a desktop destination stores the whole list through A2 and shows the row', () async {
      final a = _wi212LocalVault('My Vault');
      final d1 = _wi212Cloud('a-icloud');
      final r = await _wi212rig(
        open: a,
        desktop: {
          a: [d1],
        },
        before: (r) => r.setLocal(a, d1, _wi212Ok(_wi212T0)),
      );
      final d2 = _wi212Folder('a-folder', '/media/usb/Memex Backups');

      final added = await r.controller.addDesktopDestination(a, d2);
      await r.settle();

      expect(added, isTrue);
      expect(r.desktop.saves.single.$1, a);
      expect(r.desktop.saves.single.$2, [d1, d2]);
      expect(r.view(a).desktop.map((d) => d.id), ['a-icloud', 'a-folder']);
    });

    test('editing onto another destination\'s folder, an unknown id or removing an unknown id makes no save', () async {
      final a = _wi212LocalVault('My Vault');
      final d1 = _wi212Folder('f1', '/media/usb1/Memex Backups');
      final d2 = _wi212Folder('f2', '/media/usb2/Memex Backups');
      final r = await _wi212rig(
        open: a,
        desktop: {
          a: [d1, d2],
        },
      );

      final onto = _wi212Folder('f2', '/media/usb1/Memex Backups');
      expect(await r.controller.updateDesktopDestination(a, onto), isFalse);
      final unknown = _wi212Folder('nope', '/media/usb9/Memex Backups');
      expect(await r.controller.updateDesktopDestination(a, unknown), isFalse);
      await r.controller.removeDesktopDestination(a, 'nope');
      await r.settle();
      expect(r.desktop.saves, isEmpty);
      expect(r.view(a).desktop.map((d) => d.id), ['f1', 'f2']);

      final same = _wi212Folder(
        'f1',
        '/media/usb1/Memex Backups',
        schedule: const BackupScheduleEveryHours(12),
      );
      expect(await r.controller.updateDesktopDestination(a, same), isTrue);
      expect(r.desktop.saves, hasLength(1), reason: 'its own folder is fine');
    });

    test('a ninth desktop destination and a duplicate folder are refused without a save', () async {
      final a = _wi212LocalVault('My Vault');
      final eight = [
        for (var i = 0; i < maxDestinationsPerKind; i++)
          _wi212Folder('f$i', '/media/usb$i/Memex Backups'),
      ];
      final r = await _wi212rig(
        open: a,
        desktop: {a: eight},
        before: (r) {
          for (final d in eight) {
            r.setLocal(a, d, _wi212Ok(_wi212T0));
          }
        },
      );
      expect(r.view(a).desktop, hasLength(maxDestinationsPerKind));
      final ninth = await r.controller.addDesktopDestination(
        a,
        _wi212Folder('f9', '/media/usb9/Memex Backups'),
      );
      expect(ninth, isFalse);

      final b = _wi212LocalVault('Work Vault');
      final first = _wi212Folder('b-1', '/media/usb/Memex Backups');
      r.h.container
          .read(r.desktop.store.notifier)
          .update(
            (m) => {
              ...m,
              b: [first],
            },
          );
      await r.settle();
      final duplicate = await r.controller.addDesktopDestination(
        b,
        _wi212Folder('b-2', '/media/usb/Memex Backups/'),
      );
      expect(duplicate, isFalse);
      expect(r.desktop.saves, isEmpty);
      expect(r.view(b).desktop.map((d) => d.id), ['b-1']);
    });

    test('editing a desktop destination replaces it in place and removing one drops it', () async {
      final a = _wi212LocalVault('My Vault');
      final d1 = _wi212Cloud('a-icloud');
      final d2 = _wi212Folder('a-folder', '/media/usb/Memex Backups');
      final r = await _wi212rig(
        open: a,
        desktop: {
          a: [d1, d2],
        },
        before: (r) {
          r.setLocal(a, d1, _wi212Ok(_wi212T0));
          r.setLocal(a, d2, _wi212Ok(_wi212T0));
        },
      );
      final edited = _wi212Cloud(
        'a-icloud',
        schedule: const BackupScheduleWeekly(
          BackupWeekday.sun,
          BackupWallTime(4, 30),
        ),
        onlyWhenChanged: false,
        keep: 12,
      );

      expect(await r.controller.updateDesktopDestination(a, edited), isTrue);
      await r.settle();
      expect(r.desktop.saves.last.$2, [edited, d2]);
      final row = _wi212Row(r.view(a), 'a-icloud');
      expect(row.schedule, edited.schedule);
      expect(row.onlyWhenChanged, isFalse);
      expect(row.keep, 12);

      await r.controller.removeDesktopDestination(a, 'a-icloud');
      await r.settle();
      expect(r.desktop.saves.last.$2, [d2]);
      expect(r.view(a).desktop.map((d) => d.id), ['a-folder']);
    });
  });

  group('seams', () {
    test(
      'backupsHostedApiProvider answers the open hosted vault\'s api',
      () async {
        final api = FakeHostedBackupApi();
        final h = await createBackupContainer(
          clock: FakeClock(_wi212T0),
          vault: _wi212Work,
          hostedApi: api,
          prefs: _wi212Prefs,
        );
        expect(
          identical(h.read(backupsHostedApiProvider(_wi212Work)), api),
          isTrue,
        );
        expect(
          h.read(
            backupsHostedApiProvider(const HostedVaultRef('srv-unsaved', 'x')),
          ),
          isNull,
          reason: 'no saved server',
        );
      },
    );

    test(
      'a saved server with no saved token is unauthorized and sends nothing',
      () async {
        final tokens = FakeTokenStore();
        final requests = <http.Request>[];
        final client = MockClient((request) async {
          requests.add(request);
          return http.Response('{}', 200);
        });
        final h = await createBackupContainer(
          clock: FakeClock(_wi212T0),
          noHostedApi: true,
          prefs: _wi212Prefs,
          overrides: [
            tokenStoreProvider.overrideWithValue(tokens),
            hostedHttpClientProvider.overrideWithValue(client),
          ],
        );

        final probe = await h.read(backupServerProbeProvider)(_wi212NasId);
        expect(probe.kind == ServerProbeKind.unauthorized, isTrue);
        expect(requests, isEmpty, reason: 'no token, nothing sent');

        // An empty token reads as none.
        tokens.tokens[_wi212MiniId] = '';
        final empty = await h.read(backupServerProbeProvider)(_wi212MiniId);
        expect(empty.kind == ServerProbeKind.unauthorized, isTrue);
        expect(requests, isEmpty);
      },
    );

    group('the access token follows the saved server', () {
      /// A server that answers 401 unless the bearer token is in [accepted].
      MockClient serverTaking(List<http.Request> seen, Set<String> accepted) =>
          MockClient((request) async {
            seen.add(request);
            final bearer = request.headers['authorization'];
            if (bearer == null || !accepted.contains(bearer)) {
              return http.Response(
                jsonEncode({
                  'error': {'code': 'unauthorized', 'message': 'no'},
                }),
                401,
                headers: {'content-type': 'application/json'},
              );
            }
            if (request.url.path == '/api/v1/info') {
              return http.Response(
                jsonEncode({
                  'api_version': kApiVersion,
                  'server_version': '0.8.0',
                }),
                200,
                headers: {'content-type': 'application/json'},
              );
            }
            return http.Response(
              jsonEncode({
                'error': {'code': 'not_found', 'message': 'no such route'},
              }),
              404,
              headers: {'content-type': 'application/json'},
            );
          });

      Future<BackupHarness> pump(FakeTokenStore tokens, MockClient client) =>
          createBackupContainer(
            clock: FakeClock(_wi212T0),
            noHostedApi: true,
            prefs: _wi212Prefs,
            overrides: [
              tokenStoreProvider.overrideWithValue(tokens),
              hostedHttpClientProvider.overrideWithValue(client),
            ],
          );

      int readsOf(FakeTokenStore tokens) =>
          tokens.calls.where((c) => c == 'read $_wi212NasId').length;

      test('an edited saved server makes the probe read its access token again, once', () async {
        final tokens = FakeTokenStore({_wi212NasId: 'token-1'});
        final seen = <http.Request>[];
        final h = await pump(tokens, serverTaking(seen, {'Bearer token-2'}));
        final probe = h.read(backupServerProbeProvider);

        expect((await probe(_wi212NasId)).kind, ServerProbeKind.unauthorized);
        expect(seen.single.headers['authorization'], 'Bearer token-1');
        await pumpEventQueue();

        // The user pastes a new token in the edit-server dialog.
        tokens.tokens[_wi212NasId] = 'token-2';
        await h
            .read(settingsProvider.notifier)
            .updateServer(_wi212NasId, token: 'token-2');
        final before = readsOf(tokens);

        expect((await probe(_wi212NasId)).kind, ServerProbeKind.connected);
        expect((await probe(_wi212NasId)).kind, ServerProbeKind.connected);
        expect(seen.last.headers['authorization'], 'Bearer token-2');
        expect(readsOf(tokens) - before, 1, reason: 'one read per change');
      });

      test(
        'a token the server refused is read again on the next probe',
        () async {
          final tokens = FakeTokenStore({_wi212NasId: 'token-1'});
          final seen = <http.Request>[];
          final h = await pump(tokens, serverTaking(seen, {'Bearer token-2'}));
          final probe = h.read(backupServerProbeProvider);

          expect((await probe(_wi212NasId)).kind, ServerProbeKind.unauthorized);
          await pumpEventQueue();
          // The token was rotated outside this app's settings.
          tokens.tokens[_wi212NasId] = 'token-2';

          expect((await probe(_wi212NasId)).kind, ServerProbeKind.connected);
          expect(seen.last.headers['authorization'], 'Bearer token-2');
          expect(readsOf(tokens), 2);
        },
      );

      test('a token that is not saved yet is read again, not remembered as missing', () async {
        final tokens = FakeTokenStore();
        final seen = <http.Request>[];
        final h = await pump(tokens, serverTaking(seen, {'Bearer token-1'}));
        final probe = h.read(backupServerProbeProvider);

        expect((await probe(_wi212NasId)).kind, ServerProbeKind.unauthorized);
        expect(seen, isEmpty, reason: 'no token, nothing sent');

        tokens.tokens[_wi212NasId] = 'token-1';
        expect((await probe(_wi212NasId)).kind, ServerProbeKind.connected);
        expect(seen.single.headers['authorization'], 'Bearer token-1');
      });

      test('the api of a vault that is not open follows a refused token and an edited server', () async {
        final tokens = FakeTokenStore({_wi212NasId: 'token-1'});
        final seen = <http.Request>[];
        final accepted = <String>{'Bearer token-2'};
        final h = await pump(tokens, serverTaking(seen, accepted));
        final api = h.read(backupsHostedApiProvider(_wi212Work))!;

        await expectLater(
          api.status(),
          throwsA(
            isA<MemexException>().having((e) => e.code, 'code', 'unauthorized'),
          ),
        );
        expect(seen.single.url.host, 'nas.test');
        expect(seen.single.headers['authorization'], 'Bearer token-1');
        await pumpEventQueue();

        // The refused token is read again, with no edit.
        tokens.tokens[_wi212NasId] = 'token-2';
        expect(await api.status(), isA<HostedBackupServerTooOld>());
        expect(seen.last.headers['authorization'], 'Bearer token-2');
        expect(seen.last.url.host, 'nas.test');

        // An edit of the address and token makes a new client.
        tokens.tokens[_wi212NasId] = 'token-3';
        accepted.add('Bearer token-3');
        await h
            .read(settingsProvider.notifier)
            .updateServer(
              _wi212NasId,
              url: 'http://nas2.test:7878',
              token: 'token-3',
            );
        expect(await api.status(), isA<HostedBackupServerTooOld>());
        expect(seen.last.url.host, 'nas2.test');
        expect(seen.last.headers['authorization'], 'Bearer token-3');
      });
    });

    test(
      'the api of a vault that is not open never turns the vault-gone flow on',
      () async {
        final client = MockClient(
          (request) async => http.Response(
            jsonEncode({
              'error': {'code': 'vault_not_found', 'message': 'no vault'},
            }),
            404,
            headers: {'content-type': 'application/json'},
          ),
        );
        late _Wi212GoneRecorder recorder;
        final h = await createBackupContainer(
          clock: FakeClock(_wi212T0),
          noHostedApi: true,
          prefs: _wi212Prefs,
          overrides: [
            tokenStoreProvider.overrideWithValue(
              FakeTokenStore({_wi212MiniId: 'token-1'}),
            ),
            hostedHttpClientProvider.overrideWithValue(client),
            vaultOpenControllerProvider.overrideWith(
              (ref) => recorder = _Wi212GoneRecorder(ref),
            ),
          ],
        );
        h.read(vaultOpenControllerProvider);
        final api = h.read(backupsHostedApiProvider(_wi212Notes))!;

        await expectLater(
          api.status(),
          throwsA(
            isA<MemexException>().having(
              (e) => e.code,
              'code',
              'vault_not_found',
            ),
          ),
        );
        expect(recorder.gone, isEmpty, reason: 'notes is not the open vault');
      },
    );

    test('the api of a vault that is not open answers unauthorized without a saved token and sends nothing', () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        return http.Response('{}', 200);
      });
      final h = await createBackupContainer(
        clock: FakeClock(_wi212T0),
        noHostedApi: true,
        prefs: _wi212Prefs,
        overrides: [
          tokenStoreProvider.overrideWithValue(FakeTokenStore()),
          hostedHttpClientProvider.overrideWithValue(client),
        ],
      );
      final api = h.read(backupsHostedApiProvider(_wi212Work));
      expect(api, isNotNull, reason: 'the server is saved');

      expect(await api!.destinations(), isA<DestinationsUnauthorized>());
      expect(
        await api.saveDestinations(1, const []),
        isA<DestinationsUnauthorized>(),
      );
      expect(
        await api.runDestination('dest-1'),
        isA<DestinationsUnauthorized>(),
      );
      await expectLater(
        api.status(),
        throwsA(
          isA<MemexException>().having((e) => e.code, 'code', 'unauthorized'),
        ),
      );
      await expectLater(
        api.start(),
        throwsA(
          isA<MemexException>().having((e) => e.code, 'code', 'unauthorized'),
        ),
      );
      expect(requests, isEmpty);
    });
  });

  // -------------------------------------------------------------------------
  // AC11: kept alive from the app root
  // -------------------------------------------------------------------------
  group('keep-alive', () {
    test('the app root keeps backupsControllerProvider alive and the sidebar does not', () {
      final main = File('lib/main.dart').readAsStringSync();
      final start = main.indexOf('class _OpenMemexAppState');
      expect(start, isNot(-1));
      final init = main.indexOf('void initState()', start);
      expect(init, greaterThan(start));
      final end = main.indexOf('void dispose()', init);
      expect(end, greaterThan(init));
      expect(
        RegExp(
          r'ref\s*\.\s*(?:read|listenManual)\s*(?:<[^(]*>)?\s*\(\s*'
          r'backupsControllerProvider\b',
        ).hasMatch(main.substring(init, end)),
        isTrue,
        reason: '_OpenMemexAppState.initState keeps the controller alive',
      );
      final sidebar = File('lib/src/widgets/sidebar.dart').readAsStringSync();
      expect(sidebar.contains('backupsControllerProvider'), isFalse);
    });

    testWidgets(
      'the destinations controller is built at launch on the vault picker with no vault open',
      (tester) async {
        var built = 0;
        await pumpVaultPicker(
          tester,
          extraOverrides: [
            backupsControllerProvider.overrideWith((_) {
              built++;
              return FakeBackupsController();
            }),
          ],
        );
        expect(built, 1, reason: 'built once, from the app root');
      },
    );
  });
}
