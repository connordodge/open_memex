// WI #211 (A4a, Spec #197 R19, R21, R23, R26; ruling D15): the live desktop
// backup queue behind `desktopBackupQueueProvider`. One first-in-first-out
// queue across every vault runs one `memex backup` at a time, in flight per
// destination id. Each run asks `MemexCli.run` for the 45-minute stop; the
// failures the CLI records nowhere are kept in memory per destination; the
// queue alone writes `backupInFlightProvider` (local vault paths), which
// `vault_delete.dart` reads.
//
// The queue is read from its provider with no override, over the real
// `CliBackupRunner` and a `FakeMemexCli` (so the fake CLI sees every call,
// its timeout and its environment), A0's `FakeTokenStore`, a `FakeClock` and
// a temp app-support dir. One test swaps in A0's `FakeBackupRunner` to throw
// an error no runner result covers.
import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/cli/backup_cli.dart';
import 'package:open_memex_app/src/memex_cli.dart';
import 'package:open_memex_app/src/state/app_support_dir.dart';
import 'package:open_memex_app/src/state/backup_controller.dart';
import 'package:open_memex_app/src/state/backup_models.dart';
import 'package:open_memex_app/src/state/backup_schedule.dart';
import 'package:open_memex_app/src/state/backup_state_reader.dart';
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/desktop_backup_queue.dart';
import 'package:open_memex_app/src/state/settings.dart';
import 'package:open_memex_app/src/state/token_store.dart';
import 'package:open_memex_app/src/state/vault_delete.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../support/backup_cli_fakes.dart';
import '../support/backup_fakes.dart';
import '../support/fake_clock.dart';
import '../support/fake_memex_cli.dart';
import '../support/hosted_harness.dart';
import '../support/token_store_fakes.dart';

final _wi211Start = DateTime.utc(2026, 11, 28, 9);

const _wi211ServerId = 'srv-211';
const _wi211ServerUrl = 'https://nas.example:7878';
const _wi211Token = 'tok-211-secret-access-token';

/// A desktop folder destination built from run-time values (never `const`,
/// so the constructor runs).
DesktopDestination _wi211Dest(
  String id, {
  String? path,
  bool onlyWhenChanged = true,
  int keep = 30,
}) => DesktopDestination(
  id: id,
  kind: DesktopDestinationKind.folder,
  path: path ?? p.join('/backups', 'target-$id'),
  schedule: BackupScheduleEveryHours(int.parse('24')),
  onlyWhenChanged: onlyWhenChanged,
  keep: keep,
);

DesktopBackupJob _wi211Job(
  VaultRef vault,
  DesktopDestination destination, {
  bool manual = false,
}) => DesktopBackupJob(vault: vault, destination: destination, manual: manual);

/// Everything one queue test reads.
class _Wi211Rig {
  _Wi211Rig({
    required this.container,
    required this.cli,
    required this.clock,
    required this.tokens,
    required this.appSupport,
    required this.ends,
  });

  final ProviderContainer container;
  final FakeMemexCli? cli;
  final FakeClock clock;
  final FakeTokenStore tokens;
  final Directory appSupport;

  /// Every [DesktopRunEnd] the queue emitted, in order.
  final List<DesktopRunEnd> ends;

  DesktopBackupQueue get queue => container.read(desktopBackupQueueProvider);

  Set<String> get inFlight => container.read(backupInFlightProvider);

  /// The `memex backup` calls the fake CLI saw, in order.
  List<FakeCliCall> get backups => cli!.callsFor('backup');
}

/// A container wired like the app: the live queue (no override), the real
/// `CliBackupRunner` over [cli] (`memexCliProvider`; null: no `memex`), a
/// saved vault server `nas` whose token is in a [FakeTokenStore], a temp
/// app-support dir and a [FakeClock].
Future<_Wi211Rig> _wi211Build({
  FakeMemexCli? cli,
  bool noCli = false,
  List<Override> overrides = const [],
}) async {
  SharedPreferences.setMockInitialValues(
    hostedPrefs(
      servers: [
        SavedServer(id: _wi211ServerId, name: 'nas', url: '$_wi211ServerUrl/'),
      ],
    ),
  );
  final tokens = FakeTokenStore({_wi211ServerId: _wi211Token});
  final settings = await loadSettingsKeepingPickedBinary(tokenStore: tokens);
  tokens.calls.clear();
  final clock = FakeClock(_wi211Start);
  final appSupport = Directory.systemTemp.createTempSync('om211_support_');
  final fakeCli = noCli ? null : (cli ?? backupFakeCli());
  final container = ProviderContainer(
    overrides: [
      settingsProvider.overrideWith((_) => settings),
      tokenStoreProvider.overrideWithValue(tokens),
      appSupportDirProvider.overrideWithValue(appSupport.path),
      memexCliProvider.overrideWithValue(fakeCli),
      clockProvider.overrideWithValue(clock),
      ...overrides,
    ],
  );
  addTearDown(() {
    try {
      appSupport.deleteSync(recursive: true);
    } on FileSystemException {
      // Already gone.
    }
  });
  addTearDown(container.dispose);
  final ends = <DesktopRunEnd>[];
  final sub = container
      .read(desktopBackupQueueProvider)
      .runEnds
      .listen(ends.add);
  addTearDown(sub.cancel);
  return _Wi211Rig(
    container: container,
    cli: fakeCli,
    clock: clock,
    tokens: tokens,
    appSupport: appSupport,
    ends: ends,
  );
}

/// Lets every pending microtask and short real I/O (the state-file folder,
/// the token read) finish.
Future<void> _wi211Settle() async {
  await pumpEventQueue(times: 50);
  await Future<void>.delayed(const Duration(milliseconds: 20));
  await pumpEventQueue(times: 50);
}

/// Waits (real time, at most 3 s) until [done] holds; fails naming [what].
Future<void> _wi211Until(String what, bool Function() done) async {
  for (var i = 0; i < 300; i++) {
    if (done()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('timed out waiting for $what');
}

/// A `backup` handler that holds every call until the test releases it, and
/// tracks how many calls run at once.
class _Wi211Gate {
  final List<Completer<MemexResult>> pending = [];
  int active = 0;
  int maxActive = 0;

  FutureOr<MemexResult> handle(FakeCliCall call) async {
    active++;
    if (active > maxActive) maxActive = active;
    final c = Completer<MemexResult>();
    pending.add(c);
    try {
      return await c.future;
    } finally {
      active--;
    }
  }

  /// Ends the [i]th call (in call order) with [result] (default: created).
  void release(int i, [MemexResult? result]) =>
      pending[i].complete(result ?? fixtureBackupCreated());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const vaultA = LocalVaultRef('/vaults/My Vault');
  const vaultB = LocalVaultRef('/vaults/Work');
  const hosted = HostedVaultRef(_wi211ServerId, 'My Notes');

  // ------------------------------------------------------------------
  // AC 1: FIFO, one run at a time across every vault.
  // ------------------------------------------------------------------
  group('AC 1 FIFO one at a time', () {
    test(
      'three destinations across two vaults run one at a time in FIFO order',
      () async {
        final gate = _Wi211Gate();
        final cli = backupFakeCli(onBackup: gate.handle);
        final r = await _wi211Build(cli: cli);
        final d1 = _wi211Dest('a-1');
        final d2 = _wi211Dest('b-1');
        final d3 = _wi211Dest('a-2');

        expect(r.queue.enqueue(_wi211Job(vaultA, d1)), isTrue);
        expect(r.queue.enqueue(_wi211Job(vaultB, d2)), isTrue);
        expect(r.queue.enqueue(_wi211Job(vaultA, d3)), isTrue);
        await _wi211Until('the first run', () => r.backups.length == 1);
        await _wi211Settle();
        expect(r.backups, hasLength(1), reason: 'one run at a time');

        gate.release(0);
        await _wi211Until('the second run', () => r.backups.length == 2);
        await _wi211Settle();
        expect(r.backups, hasLength(2), reason: 'still one at a time');

        gate.release(1);
        await _wi211Until('the third run', () => r.backups.length == 3);
        gate.release(2);
        await _wi211Until('three run ends', () => r.ends.length == 3);
        await _wi211Settle();

        expect(r.backups, hasLength(3));
        expect(gate.maxActive, 1, reason: 'the runs never overlap');
        expect(
          [for (final c in r.backups) (c.flag('vault'), c.flag('dest'))],
          [
            (vaultA.path, d1.path),
            (vaultB.path, d2.path),
            (vaultA.path, d3.path),
          ],
        );
        expect(
          [for (final e in r.ends) e.job.destination.id],
          ['a-1', 'b-1', 'a-2'],
        );
      },
    );

    test(
      'a local run passes the vault, destination and keep to memex backup',
      () async {
        final r = await _wi211Build();
        final dest = _wi211Dest('a-keep', keep: int.parse('7'));

        expect(r.queue.enqueue(_wi211Job(vaultA, dest)), isTrue);
        await _wi211Until('the run end', () => r.ends.length == 1);

        expect(r.backups, hasLength(1));
        final call = r.backups.single;
        expect(call.flag('vault'), vaultA.path);
        expect(call.flag('dest'), dest.path);
        expect(call.flag('keep'), '7');
        expect(call.hasFlag('remote'), isFalse);
      },
    );

    test('a manual run never passes --if-changed and an automatic one follows only when changed', () async {
      final r = await _wi211Build();
      final manual = _wi211Dest('m-1', onlyWhenChanged: true);
      final autoChanged = _wi211Dest('auto-1', onlyWhenChanged: true);
      final autoAlways = _wi211Dest('auto-2', onlyWhenChanged: false);

      expect(r.queue.enqueue(_wi211Job(vaultA, manual, manual: true)), isTrue);
      expect(r.queue.enqueue(_wi211Job(vaultA, autoChanged)), isTrue);
      expect(r.queue.enqueue(_wi211Job(vaultB, autoAlways)), isTrue);
      await _wi211Until('three run ends', () => r.ends.length == 3);

      expect(
        {for (final c in r.backups) c.flag('dest'): c.hasFlag('if-changed')},
        {manual.path: false, autoChanged.path: true, autoAlways.path: false},
      );
    });

    test(
      'each run end is emitted once with its job and the clock time',
      () async {
        final gate = _Wi211Gate();
        final r = await _wi211Build(cli: backupFakeCli(onBackup: gate.handle));
        final dest = _wi211Dest('end-1');
        final job = _wi211Job(vaultA, dest, manual: true);

        expect(r.queue.enqueue(job), isTrue);
        await _wi211Until('the run', () => r.backups.length == 1);
        r.clock.advance(const Duration(minutes: 3));
        gate.release(0);
        await _wi211Until('the run end', () => r.ends.isNotEmpty);
        await _wi211Settle();

        expect(r.ends, hasLength(1));
        expect(r.ends.single.job.destination, dest);
        expect(r.ends.single.job.vault, vaultA);
        expect(r.ends.single.job.manual, isTrue);
        expect(r.ends.single.at, _wi211Start.add(const Duration(minutes: 3)));
      },
    );
  });

  // ------------------------------------------------------------------
  // AC 2: a destination queued or running is not queued again; the
  // in-flight set clears when its run ends, failure included.
  // ------------------------------------------------------------------
  group('AC 2 in flight per destination', () {
    test('enqueueing a destination already queued adds no call', () async {
      final gate = _Wi211Gate();
      final r = await _wi211Build(cli: backupFakeCli(onBackup: gate.handle));
      final running = _wi211Dest('q-run');
      final queued = _wi211Dest('q-wait');

      expect(r.queue.enqueue(_wi211Job(vaultA, running)), isTrue);
      expect(r.queue.enqueue(_wi211Job(vaultB, queued)), isTrue);
      await _wi211Until('the first run', () => r.backups.length == 1);

      expect(r.queue.isQueuedOrRunning('q-wait'), isTrue);
      expect(r.queue.enqueue(_wi211Job(vaultB, queued)), isFalse);
      expect(
        r.queue.enqueue(_wi211Job(vaultB, queued, manual: true)),
        isFalse,
        reason: 'back up now while queued',
      );

      gate.release(0);
      await _wi211Until('the second run', () => r.backups.length == 2);
      gate.release(1);
      await _wi211Until('two run ends', () => r.ends.length == 2);
      await _wi211Settle();

      expect(r.backups, hasLength(2), reason: '0 extra calls');
      expect(r.ends, hasLength(2));
    });

    test('enqueueing a destination already running adds no call', () async {
      final gate = _Wi211Gate();
      final r = await _wi211Build(cli: backupFakeCli(onBackup: gate.handle));
      final dest = _wi211Dest('r-1');

      expect(r.queue.enqueue(_wi211Job(vaultA, dest)), isTrue);
      await _wi211Until('the run', () => r.backups.length == 1);

      expect(r.queue.isQueuedOrRunning('r-1'), isTrue);
      expect(r.queue.enqueue(_wi211Job(vaultA, dest)), isFalse);
      expect(r.queue.enqueue(_wi211Job(vaultA, dest, manual: true)), isFalse);

      gate.release(0);
      await _wi211Until('the run end', () => r.ends.length == 1);
      await _wi211Settle();

      expect(r.backups, hasLength(1), reason: '0 extra calls');
    });

    test('isQueuedOrRunning is true while queued and running and false after the run ends', () async {
      final gate = _Wi211Gate();
      final r = await _wi211Build(cli: backupFakeCli(onBackup: gate.handle));
      final first = _wi211Dest('s-1');
      final second = _wi211Dest('s-2');

      expect(r.queue.isQueuedOrRunning('s-1'), isFalse);
      expect(r.queue.enqueue(_wi211Job(vaultA, first)), isTrue);
      expect(r.queue.enqueue(_wi211Job(vaultA, second)), isTrue);
      expect(r.queue.isQueuedOrRunning('s-1'), isTrue);
      expect(r.queue.isQueuedOrRunning('s-2'), isTrue);
      expect(r.queue.isQueuedOrRunning('other'), isFalse);

      await _wi211Until('the first run', () => r.backups.length == 1);
      gate.release(0);
      await _wi211Until('the first end', () => r.ends.length == 1);
      expect(r.queue.isQueuedOrRunning('s-1'), isFalse);
      expect(r.queue.isQueuedOrRunning('s-2'), isTrue);

      await _wi211Until('the second run', () => r.backups.length == 2);
      gate.release(1);
      await _wi211Until('the second end', () => r.ends.length == 2);
      expect(r.queue.isQueuedOrRunning('s-2'), isFalse);
    });

    test('a destination can be queued again once its run failed', () async {
      final r = await _wi211Build(
        cli: backupFakeCli(
          backup: FakeMemexCli.error('network_filesystem', 'on a network'),
        ),
      );
      final dest = _wi211Dest('f-1');

      expect(r.queue.enqueue(_wi211Job(vaultA, dest)), isTrue);
      await _wi211Until('the run end', () => r.ends.length == 1);

      expect(r.queue.isQueuedOrRunning('f-1'), isFalse);
      expect(r.inFlight, isEmpty, reason: 'cleared on failure');
      expect(r.queue.enqueue(_wi211Job(vaultA, dest)), isTrue);
      await _wi211Until('the second end', () => r.ends.length == 2);
      await _wi211Settle();

      expect(r.backups, hasLength(2), reason: 'exactly one more call');
    });

    test('a run that throws an unexpected error still ends and the next run starts', () async {
      final runner = FakeBackupRunner()
        ..scriptBackupError(StateError('disk went away'));
      final r = await _wi211Build(
        overrides: [backupRunnerProvider.overrideWithValue(runner)],
      );
      final broken = _wi211Dest('x-1');
      final next = _wi211Dest('x-2');

      expect(r.queue.enqueue(_wi211Job(vaultA, broken)), isTrue);
      expect(r.queue.enqueue(_wi211Job(vaultB, next)), isTrue);
      await _wi211Until('two run ends', () => r.ends.length == 2);
      await _wi211Settle();

      expect(
        [for (final c in runner.backupCalls) c.destination],
        [broken.path, next.path],
      );
      expect(r.queue.isQueuedOrRunning('x-1'), isFalse);
      expect(r.queue.isQueuedOrRunning('x-2'), isFalse);
      expect(r.inFlight, isEmpty);
      expect(r.queue.enqueue(_wi211Job(vaultA, broken)), isTrue);
    });
  });

  // ------------------------------------------------------------------
  // AC 3: a hosted run, its token and its state file.
  // ------------------------------------------------------------------
  group('AC 3 hosted run', () {
    test('a hosted run passes the stored token in the environment and never in the arguments', () async {
      final r = await _wi211Build();
      final dest = _wi211Dest('h-1', keep: int.parse('12'));

      expect(r.queue.enqueue(_wi211Job(hosted, dest)), isTrue);
      await _wi211Until('the run end', () => r.ends.length == 1);
      await _wi211Settle();

      expect(r.backups, hasLength(1));
      final call = r.backups.single;
      expect(call.flag('remote'), '$_wi211ServerUrl/vaults/My%20Notes');
      expect(call.hasFlag('vault'), isFalse);
      expect(call.flag('dest'), dest.path);
      expect(call.flag('keep'), '12');
      expect(call.environment, {'MEMEX_ACCESS_TOKEN': _wi211Token});
      expect(
        call.args.where((a) => a.contains(_wi211Token)),
        isEmpty,
        reason: 'the token never travels in argv',
      );
      expect(r.tokens.calls, [
        'read $_wi211ServerId',
      ], reason: 'one token store read per run');
    });

    test('a hosted run writes its state file at hostedBackupStateFile and creates its folder first', () async {
      bool? folderAtRun;
      late _Wi211Rig r;
      final cli = backupFakeCli(
        onBackup: (call) {
          final stateFile = call.flag('state-file');
          folderAtRun =
              stateFile != null && Directory(p.dirname(stateFile)).existsSync();
          return fixtureBackupCreated();
        },
      );
      r = await _wi211Build(cli: cli);
      final expected = hostedBackupStateFile(r.appSupport.path, hosted);
      expect(Directory(p.dirname(expected)).existsSync(), isFalse);

      expect(r.queue.enqueue(_wi211Job(hosted, _wi211Dest('h-2'))), isTrue);
      await _wi211Until('the run end', () => r.ends.length == 1);

      expect(r.backups, hasLength(1));
      expect(r.backups.single.flag('state-file'), expected);
      expect(
        folderAtRun,
        isTrue,
        reason: '<appSupport>/backups/<serverId>/ exists before memex runs',
      );
    });
  });

  // ------------------------------------------------------------------
  // AC 4: the 45-minute stop.
  // ------------------------------------------------------------------
  group('AC 4 45-minute stop', () {
    test('every run asks memex for the 45-minute stop', () async {
      final r = await _wi211Build();

      expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('t-local'))), isTrue);
      expect(
        r.queue.enqueue(_wi211Job(hosted, _wi211Dest('t-hosted'))),
        isTrue,
      );
      await _wi211Until('two run ends', () => r.ends.length == 2);

      expect(r.backups, hasLength(2));
      expect(
        [for (final c in r.backups) c.timeout],
        [const Duration(minutes: 45), const Duration(minutes: 45)],
      );
    });

    test('a run past 45 minutes is kept in memory as a failure with its time and the next run starts', () async {
      late FakeClock clock;
      var n = 0;
      final cli = backupFakeCli(
        onBackup: (call) {
          n++;
          if (n == 1) {
            // memex ran past its timeout: MemexCli kills it and throws.
            clock.advance(const Duration(minutes: 45));
            FakeMemexCli.timedOut(call);
          }
          return fixtureBackupCreated();
        },
      );
      final r = await _wi211Build(cli: cli);
      clock = r.clock;
      final slow = _wi211Dest('t-1');
      final next = _wi211Dest('t-2');

      expect(r.queue.enqueue(_wi211Job(vaultA, slow)), isTrue);
      expect(r.queue.enqueue(_wi211Job(vaultB, next)), isTrue);
      await _wi211Until('two run ends', () => r.ends.length == 2);
      await _wi211Settle();

      final stoppedAt = _wi211Start.add(const Duration(minutes: 45));
      expect(r.backups, hasLength(2), reason: 'the next queued run started');
      expect(r.backups[1].flag('dest'), next.path);
      final failure = r.queue.failureOf('t-1');
      expect(failure, isNotNull);
      expect(failure!.code, isNotEmpty);
      expect(failure.at, stoppedAt);
      expect(failure.recorded, isFalse);
      expect(r.queue.failureOf('t-2'), isNull);
      expect(r.queue.isQueuedOrRunning('t-1'), isFalse);
      expect(r.ends.first.job.destination.id, 't-1');
      expect(r.ends.first.at, stoppedAt);
      expect(r.inFlight, isEmpty);
    });
  });

  // ------------------------------------------------------------------
  // AC 5: failures the CLI records nowhere are kept in memory; waiting
  // records nothing.
  // ------------------------------------------------------------------
  group('AC 5 in-memory failures', () {
    final cases = <(String, FakeCliHandler, String?)>[
      (
        'binary not found is kept in memory as a failure',
        throwBinaryNotFound,
        null,
      ),
      ('exit 2 is kept in memory as a failure', (_) => fixtureTooOld(), null),
      (
        'network_filesystem is kept in memory as a failure',
        (_) => FakeMemexCli.error('network_filesystem', 'on a network drive'),
        'network_filesystem',
      ),
      (
        'internal is kept in memory as a failure',
        (_) => FakeMemexCli.error('internal', 'could not read the vault'),
        'internal',
      ),
    ];
    for (final (name, handler, code) in cases) {
      test(name, () async {
        late FakeClock clock;
        final cli = backupFakeCli(
          onBackup: (call) {
            clock.advance(const Duration(minutes: 2));
            return handler(call);
          },
        );
        final r = await _wi211Build(cli: cli);
        clock = r.clock;

        expect(r.queue.failureOf('e-1'), isNull);
        expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('e-1'))), isTrue);
        await _wi211Until('the run end', () => r.ends.length == 1);
        await _wi211Settle();

        final failure = r.queue.failureOf('e-1');
        expect(failure, isNotNull);
        expect(failure!.recorded, isFalse);
        expect(failure.at, _wi211Start.add(const Duration(minutes: 2)));
        expect(failure.code, isNotEmpty);
        if (code != null) expect(failure.code, code);
        expect(r.queue.isQueuedOrRunning('e-1'), isFalse);
        expect(r.inFlight, isEmpty);
      });
    }

    test('no memex configured is kept in memory as a failure', () async {
      final r = await _wi211Build(noCli: true);

      expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('n-1'))), isTrue);
      await _wi211Until('the run end', () => r.ends.length == 1);

      final failure = r.queue.failureOf('n-1');
      expect(failure, isNotNull);
      expect(failure!.recorded, isFalse);
      expect(failure.at, _wi211Start);
    });

    test(
      'binary not found, exit 2 and the 45-minute stop keep distinct codes',
      () async {
        var n = 0;
        final cli = backupFakeCli(
          onBackup: (call) {
            n++;
            return switch (n) {
              1 => throwBinaryNotFound(call),
              2 => fixtureTooOld(),
              _ => FakeMemexCli.timedOut(call),
            };
          },
        );
        final r = await _wi211Build(cli: cli);

        expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('c-bin'))), isTrue);
        expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('c-old'))), isTrue);
        expect(
          r.queue.enqueue(_wi211Job(vaultB, _wi211Dest('c-time'))),
          isTrue,
        );
        await _wi211Until('three run ends', () => r.ends.length == 3);

        final codes = [
          for (final id in ['c-bin', 'c-old', 'c-time'])
            r.queue.failureOf(id)?.code,
        ];
        expect(codes, everyElement(isNotNull));
        expect(
          codes.toSet(),
          hasLength(3),
          reason:
              'A4b shows memex too old, binary not found and the stop '
              'apart: $codes',
        );
      },
    );

    test('backup_in_progress records nothing and leaves no failure', () async {
      final r = await _wi211Build(
        cli: backupFakeCli(
          backup: FakeMemexCli.error(
            'backup_in_progress',
            'another backup of this vault is running',
          ),
        ),
      );

      expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('w-1'))), isTrue);
      await _wi211Until('the run end', () => r.ends.length == 1);
      await _wi211Settle();

      expect(r.backups, hasLength(1));
      expect(r.queue.failureOf('w-1'), isNull);
      expect(r.queue.isQueuedOrRunning('w-1'), isFalse);
      expect(r.inFlight, isEmpty);
    });

    test('server_unreachable records nothing and leaves no failure', () async {
      final r = await _wi211Build(
        cli: backupFakeCli(
          backup: FakeMemexCli.error(
            'server_unreachable',
            'could not reach the vault server',
          ),
        ),
      );

      expect(r.queue.enqueue(_wi211Job(hosted, _wi211Dest('w-2'))), isTrue);
      await _wi211Until('the run end', () => r.ends.length == 1);
      await _wi211Settle();

      expect(r.backups, hasLength(1));
      expect(r.queue.failureOf('w-2'), isNull);
      expect(r.queue.isQueuedOrRunning('w-2'), isFalse);
    });

    test('a failure is kept for its own destination only', () async {
      var n = 0;
      final cli = backupFakeCli(
        onBackup: (call) {
          n++;
          return n == 1
              ? FakeMemexCli.error('network_filesystem', 'on a network')
              : fixtureBackupCreated();
        },
      );
      final r = await _wi211Build(cli: cli);

      expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('o-1'))), isTrue);
      expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('o-2'))), isTrue);
      await _wi211Until('two run ends', () => r.ends.length == 2);

      expect(r.queue.failureOf('o-1'), isNotNull);
      expect(r.queue.failureOf('o-2'), isNull);
    });

    test('a later successful run clears the failure kept in memory', () async {
      var n = 0;
      final cli = backupFakeCli(
        onBackup: (call) {
          n++;
          return n == 1 ? fixtureTooOld() : fixtureBackupCreated();
        },
      );
      final r = await _wi211Build(cli: cli);
      final dest = _wi211Dest('ok-1');

      expect(r.queue.enqueue(_wi211Job(vaultA, dest)), isTrue);
      await _wi211Until('the first end', () => r.ends.length == 1);
      expect(r.queue.failureOf('ok-1'), isNotNull);

      expect(r.queue.enqueue(_wi211Job(vaultA, dest)), isTrue);
      await _wi211Until('the second end', () => r.ends.length == 2);
      expect(r.queue.failureOf('ok-1'), isNull);
    });
  });

  // ------------------------------------------------------------------
  // AC 6: backupInFlightProvider holds a local vault path while that vault
  // has a run queued or running, and only then.
  // ------------------------------------------------------------------
  group('AC 6 backupInFlightProvider', () {
    test('backupInFlightProvider holds a local vault path while its run is queued or running and only then', () async {
      final gate = _Wi211Gate();
      final r = await _wi211Build(cli: backupFakeCli(onBackup: gate.handle));

      expect(r.inFlight, isEmpty);
      expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('p-a1'))), isTrue);
      expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('p-a2'))), isTrue);
      expect(r.queue.enqueue(_wi211Job(vaultB, _wi211Dest('p-b1'))), isTrue);
      expect(r.inFlight, {
        vaultA.path,
        vaultB.path,
      }, reason: 'queued counts, not only running');

      await _wi211Until('the first run', () => r.backups.length == 1);
      gate.release(0);
      await _wi211Until('the first end', () => r.ends.length == 1);
      expect(r.inFlight, {
        vaultA.path,
        vaultB.path,
      }, reason: 'vault A still has p-a2 queued or running');

      await _wi211Until('the second run', () => r.backups.length == 2);
      gate.release(1);
      await _wi211Until('the second end', () => r.ends.length == 2);
      expect(r.inFlight, {vaultB.path});

      await _wi211Until('the third run', () => r.backups.length == 3);
      gate.release(2);
      await _wi211Until('the third end', () => r.ends.length == 3);
      expect(r.inFlight, isEmpty);
    });

    test('a hosted run leaves backupInFlightProvider empty', () async {
      final gate = _Wi211Gate();
      final r = await _wi211Build(cli: backupFakeCli(onBackup: gate.handle));

      expect(r.queue.enqueue(_wi211Job(hosted, _wi211Dest('p-h1'))), isTrue);
      expect(r.queue.isQueuedOrRunning('p-h1'), isTrue);
      await _wi211Until('the run', () => r.backups.length == 1);
      expect(r.inFlight, isEmpty, reason: 'only local vault paths');

      gate.release(0);
      await _wi211Until('the run end', () => r.ends.length == 1);
      expect(r.inFlight, isEmpty);
    });

    test('vault delete refuses while the queue backs up the vault', () async {
      final gate = _Wi211Gate();
      final r = await _wi211Build(cli: backupFakeCli(onBackup: gate.handle));
      final deleter = r.container.read(vaultDeleterProvider);
      final refused = vaultBackupRunningMessage(vaultA.path);

      expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('del-1'))), isTrue);
      await _wi211Until('the run', () => r.backups.length == 1);

      final during = await deleter.delete(vaultA.path);
      expect(during, isA<VaultDeleteFailed>());
      expect((during as VaultDeleteFailed).message, refused);

      gate.release(0);
      await _wi211Until('the run end', () => r.ends.length == 1);
      final after = await deleter.delete(vaultA.path);
      expect(
        after is VaultDeleteFailed && after.message == refused,
        isFalse,
        reason: 'the backup refusal ends with the run',
      );
    });
  });

  // ------------------------------------------------------------------
  // Verify-mode additions: the lead's rulings Q1-Q3 (D33), the unexpected
  // runner error, dispose, and coexistence with other writers of
  // backupInFlightProvider.
  // ------------------------------------------------------------------
  group('verify: failure codes and rulings', () {
    test('failure codes and messages follow D33', () async {
      expect(desktopBackupBinaryNotFoundCode, 'binary_not_found');
      expect(desktopBackupMemexTooOldCode, 'memex_too_old');
      expect(desktopBackupTimedOutCode, 'backup_timed_out');
      expect(
        desktopBackupTimedOutMessage,
        'the backup was stopped after 45 minutes',
      );

      var n = 0;
      final cli = backupFakeCli(
        onBackup: (call) {
          n++;
          return switch (n) {
            1 => throwBinaryNotFound(call),
            2 => fixtureTooOld(),
            _ => FakeMemexCli.timedOut(call),
          };
        },
      );
      final r = await _wi211Build(cli: cli);
      expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('d-bin'))), isTrue);
      expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('d-old'))), isTrue);
      expect(r.queue.enqueue(_wi211Job(vaultB, _wi211Dest('d-time'))), isTrue);
      await _wi211Until('three run ends', () => r.ends.length == 3);

      final bin = r.queue.failureOf('d-bin')!;
      expect(bin.code, desktopBackupBinaryNotFoundCode);
      expect(bin.message, isNull);
      final old = r.queue.failureOf('d-old')!;
      expect(old.code, desktopBackupMemexTooOldCode);
      expect(old.message, isNull);
      final time = r.queue.failureOf('d-time')!;
      expect(time.code, desktopBackupTimedOutCode);
      expect(time.message, desktopBackupTimedOutMessage);
    });

    test('no memex configured keeps the binary not found code', () async {
      final r = await _wi211Build(noCli: true);

      expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('nb-1'))), isTrue);
      await _wi211Until('the run end', () => r.ends.length == 1);

      final failure = r.queue.failureOf('nb-1')!;
      expect(failure.code, desktopBackupBinaryNotFoundCode);
      expect(failure.message, isNull);
    });

    test(
      'network_filesystem and internal keep their code and message',
      () async {
        var n = 0;
        final cli = backupFakeCli(
          onBackup: (call) {
            n++;
            return n == 1
                ? FakeMemexCli.error('network_filesystem', 'on a network drive')
                : FakeMemexCli.error('internal', 'could not read the vault');
          },
        );
        final r = await _wi211Build(cli: cli);

        expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('m-net'))), isTrue);
        expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('m-int'))), isTrue);
        await _wi211Until('two run ends', () => r.ends.length == 2);

        expect(r.queue.failureOf('m-net')!.code, 'network_filesystem');
        expect(r.queue.failureOf('m-net')!.message, 'on a network drive');
        expect(r.queue.failureOf('m-int')!.code, 'internal');
        expect(r.queue.failureOf('m-int')!.message, 'could not read the vault');
      },
    );

    test(
      'a runner error no result covers is kept as an internal failure',
      () async {
        final runner = FakeBackupRunner()
          ..scriptBackupError(StateError('disk went away'));
        final r = await _wi211Build(
          overrides: [backupRunnerProvider.overrideWithValue(runner)],
        );
        r.clock.advance(const Duration(minutes: 5));

        expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('u-1'))), isTrue);
        await _wi211Until('the run end', () => r.ends.length == 1);

        final failure = r.queue.failureOf('u-1')!;
        expect(failure.code, 'internal');
        expect(failure.message, contains('disk went away'));
        expect(failure.recorded, isFalse);
        expect(failure.at, _wi211Start.add(const Duration(minutes: 5)));
      },
    );

    test('a hosted run with no stored token makes no call and is kept as unauthorized', () async {
      final r = await _wi211Build();
      r.tokens.tokens.remove(_wi211ServerId);
      r.clock.advance(const Duration(minutes: 4));
      final next = _wi211Dest('q2-next');

      expect(r.queue.enqueue(_wi211Job(hosted, _wi211Dest('q2-1'))), isTrue);
      expect(r.queue.enqueue(_wi211Job(vaultA, next)), isTrue);
      await _wi211Until('two run ends', () => r.ends.length == 2);
      await _wi211Settle();

      expect(r.backups, hasLength(1), reason: 'only the local run called');
      expect(r.backups.single.flag('dest'), next.path);
      final failure = r.queue.failureOf('q2-1')!;
      expect(failure.code, 'unauthorized');
      expect(failure.message, isNull);
      expect(failure.recorded, isFalse);
      expect(failure.at, _wi211Start.add(const Duration(minutes: 4)));
      expect(r.queue.isQueuedOrRunning('q2-1'), isFalse);
    });

    test(
      'a hosted run whose saved server is gone makes no call and keeps nothing',
      () async {
        final r = await _wi211Build();
        const gone = HostedVaultRef('srv-gone', 'My Notes');
        final next = _wi211Dest('q3a-next');

        expect(r.queue.enqueue(_wi211Job(gone, _wi211Dest('q3a-1'))), isTrue);
        expect(r.queue.enqueue(_wi211Job(vaultA, next)), isTrue);
        await _wi211Until('two run ends', () => r.ends.length == 2);
        await _wi211Settle();

        expect(r.backups, hasLength(1));
        expect(r.backups.single.flag('dest'), next.path);
        expect(
          r.tokens.calls,
          isEmpty,
          reason: 'no token read for a gone server',
        );
        expect(r.queue.failureOf('q3a-1'), isNull);
        expect(r.queue.isQueuedOrRunning('q3a-1'), isFalse);
        expect(r.ends.first.job.destination.id, 'q3a-1');
      },
    );

    test('a run the CLI recorded under another code clears a failure kept in memory', () async {
      final reader = FakeBackupStateReader();
      final dest = _wi211Dest('q3b-1');
      var n = 0;
      late _Wi211Rig r;
      final cli = backupFakeCli(
        onBackup: (call) {
          n++;
          if (n == 1) return fixtureTooOld();
          // memex took the lock, failed, and wrote the attempt (Q3b).
          reader.setEntry(
            vaultA.path,
            dest.path,
            BackupStatus(
              lastAttemptAt: r.clock.now(),
              lastResult: 'backup_destination_unavailable',
            ),
          );
          return FakeMemexCli.error(
            'backup_destination_unavailable',
            'the folder is not there',
          );
        },
      );
      r = await _wi211Build(
        cli: cli,
        overrides: [backupStateReaderProvider.overrideWithValue(reader)],
      );

      expect(r.queue.enqueue(_wi211Job(vaultA, dest)), isTrue);
      await _wi211Until('the first end', () => r.ends.length == 1);
      expect(r.queue.failureOf('q3b-1'), isNotNull);

      r.clock.advance(const Duration(minutes: 1));
      expect(r.queue.enqueue(_wi211Job(vaultA, dest)), isTrue);
      await _wi211Until('the second end', () => r.ends.length == 2);
      expect(
        r.queue.failureOf('q3b-1'),
        isNull,
        reason: 'the state file now holds the last attempt',
      );
    });

    test('an unchanged run clears a failure kept in memory', () async {
      var n = 0;
      final cli = backupFakeCli(
        onBackup: (call) {
          n++;
          return n == 1 ? fixtureTooOld() : fixtureBackupUnchanged();
        },
      );
      final r = await _wi211Build(cli: cli);
      final dest = _wi211Dest('un-1');

      expect(r.queue.enqueue(_wi211Job(vaultA, dest)), isTrue);
      await _wi211Until('the first end', () => r.ends.length == 1);
      expect(r.queue.failureOf('un-1'), isNotNull);

      expect(r.queue.enqueue(_wi211Job(vaultA, dest)), isTrue);
      await _wi211Until('the second end', () => r.ends.length == 2);
      expect(r.queue.failureOf('un-1'), isNull);
    });

    for (final (testName, name, vault) in <(String, String, VaultRef)>[
      (
        'backup_in_progress keeps the failure an earlier run left in memory',
        'backup_in_progress',
        vaultA,
      ),
      (
        'server_unreachable keeps the failure an earlier run left in memory',
        'server_unreachable',
        hosted,
      ),
    ]) {
      test(testName, () async {
        var n = 0;
        final cli = backupFakeCli(
          onBackup: (call) {
            n++;
            return n == 1
                ? fixtureTooOld()
                : FakeMemexCli.error(name, 'waiting: $name');
          },
        );
        final r = await _wi211Build(cli: cli);
        final dest = _wi211Dest('q3c-$name');

        expect(r.queue.enqueue(_wi211Job(vault, dest)), isTrue);
        await _wi211Until('the first end', () => r.ends.length == 1);
        final before = r.queue.failureOf(dest.id);
        expect(before, isNotNull);

        r.clock.advance(const Duration(minutes: 30));
        expect(r.queue.enqueue(_wi211Job(vault, dest)), isTrue);
        await _wi211Until('the second end', () => r.ends.length == 2);

        expect(r.backups, hasLength(2));
        expect(r.queue.failureOf(dest.id), before);
        expect(r.queue.failureOf(dest.id)!.at, _wi211Start);
      });
    }
  });

  // ------------------------------------------------------------------
  // Fix round 1, finding 1: a failure counts as recorded only when the
  // destination's state-file entry has a new last attempt after the run.
  // ------------------------------------------------------------------
  group('verify: recorded by state-file evidence', () {
    final t0 = DateTime.utc(2026, 11, 27, 8);

    for (final (testName, code, message, vault)
        in <(String, String, String, VaultRef)>[
          (
            'backup_failed before the lock is kept in memory when the state file did not change',
            'backup_failed',
            'the vault manifest is not valid JSON',
            vaultA,
          ),
          (
            'invalid_argument before the lock is kept in memory when the state file did not change',
            'invalid_argument',
            'the path must be exactly /vaults/<name>',
            hosted,
          ),
          (
            'access_token_missing before the lock is kept in memory when the state file did not change',
            'access_token_missing',
            'MEMEX_ACCESS_TOKEN is not set',
            hosted,
          ),
          (
            'backup_destination_unavailable that memex wrote nowhere is kept in memory',
            'backup_destination_unavailable',
            'the folder is not there',
            vaultA,
          ),
        ]) {
      test(testName, () async {
        final r = await _wi211Build(
          cli: backupFakeCli(backup: FakeMemexCli.error(code, message)),
        );
        r.clock.advance(const Duration(minutes: 6));
        final dest = _wi211Dest('pl-$code');

        expect(r.queue.enqueue(_wi211Job(vault, dest)), isTrue);
        await _wi211Until('the run end', () => r.ends.length == 1);
        await _wi211Settle();

        final failure = r.queue.failureOf(dest.id);
        expect(failure, isNotNull, reason: '$code is not lost');
        expect(failure!.code, code);
        expect(failure.message, message);
        expect(failure.recorded, isFalse);
        expect(failure.at, _wi211Start.add(const Duration(minutes: 6)));
        expect(r.queue.isQueuedOrRunning(dest.id), isFalse);
      });
    }

    test(
      'a pre-lock failure replaces the failure an earlier run kept',
      () async {
        var n = 0;
        final cli = backupFakeCli(
          onBackup: (call) {
            n++;
            return n == 1
                ? fixtureTooOld()
                : FakeMemexCli.error(
                    'backup_failed',
                    'cannot open backup.lock',
                  );
          },
        );
        final r = await _wi211Build(cli: cli);
        final dest = _wi211Dest('pl-twice');

        expect(r.queue.enqueue(_wi211Job(vaultA, dest)), isTrue);
        await _wi211Until('the first end', () => r.ends.length == 1);
        expect(r.queue.failureOf(dest.id)!.code, desktopBackupMemexTooOldCode);

        r.clock.advance(const Duration(minutes: 1));
        expect(r.queue.enqueue(_wi211Job(vaultA, dest)), isTrue);
        await _wi211Until('the second end', () => r.ends.length == 2);

        final failure = r.queue.failureOf(dest.id)!;
        expect(failure.code, 'backup_failed');
        expect(failure.message, 'cannot open backup.lock');
        expect(failure.at, _wi211Start.add(const Duration(minutes: 1)));
      },
    );

    test('a failure whose last attempt did not move since the run began is kept in memory', () async {
      final reader = FakeBackupStateReader();
      final dest = _wi211Dest('ev-same');
      reader.setEntry(
        vaultA.path,
        dest.path,
        BackupStatus(lastAttemptAt: t0, lastResult: 'ok'),
      );
      final r = await _wi211Build(
        cli: backupFakeCli(
          backup: FakeMemexCli.error('internal', 'could not read the vault'),
        ),
        overrides: [backupStateReaderProvider.overrideWithValue(reader)],
      );

      expect(r.queue.enqueue(_wi211Job(vaultA, dest)), isTrue);
      await _wi211Until('the run end', () => r.ends.length == 1);

      final failure = r.queue.failureOf(dest.id);
      expect(failure, isNotNull, reason: 'the old attempt is not this run');
      expect(failure!.code, 'internal');
      expect(failure.recorded, isFalse);
      expect(
        reader.reads.where((e) => e.destination == dest.path).length,
        2,
        reason: 'the entry is read before the run and after it',
      );
    });

    test('a failure whose state file entry is gone after the run is kept in memory', () async {
      final reader = FakeBackupStateReader();
      final dest = _wi211Dest('ev-gone');
      reader.setEntry(
        vaultA.path,
        dest.path,
        BackupStatus(lastAttemptAt: t0, lastResult: 'ok'),
      );
      final cli = backupFakeCli(
        onBackup: (call) {
          reader.clearEntry(vaultA.path, dest.path);
          return FakeMemexCli.error('internal', 'could not read the vault');
        },
      );
      final r = await _wi211Build(
        cli: cli,
        overrides: [backupStateReaderProvider.overrideWithValue(reader)],
      );

      expect(r.queue.enqueue(_wi211Job(vaultA, dest)), isTrue);
      await _wi211Until('the run end', () => r.ends.length == 1);

      expect(r.queue.failureOf(dest.id), isNotNull);
      expect(r.queue.failureOf(dest.id)!.code, 'internal');
    });

    test('internal with a new last attempt in the state file clears a failure kept in memory', () async {
      final reader = FakeBackupStateReader();
      final dest = _wi211Dest('ev-int');
      reader.setEntry(
        vaultA.path,
        dest.path,
        BackupStatus(lastAttemptAt: t0, lastResult: 'ok'),
      );
      var n = 0;
      late _Wi211Rig r;
      final cli = backupFakeCli(
        onBackup: (call) {
          n++;
          if (n == 1) return fixtureTooOld();
          reader.setEntry(
            vaultA.path,
            dest.path,
            BackupStatus(
              lastAttemptAt: r.clock.now(),
              lastResult: 'internal',
              lastError: 'could not read the vault',
            ),
          );
          return FakeMemexCli.error('internal', 'could not read the vault');
        },
      );
      r = await _wi211Build(
        cli: cli,
        overrides: [backupStateReaderProvider.overrideWithValue(reader)],
      );

      expect(r.queue.enqueue(_wi211Job(vaultA, dest)), isTrue);
      await _wi211Until('the first end', () => r.ends.length == 1);
      expect(r.queue.failureOf(dest.id), isNotNull);

      r.clock.advance(const Duration(minutes: 2));
      expect(r.queue.enqueue(_wi211Job(vaultA, dest)), isTrue);
      await _wi211Until('the second end', () => r.ends.length == 2);
      expect(
        r.queue.failureOf(dest.id),
        isNull,
        reason: 'memex recorded this attempt after the lock',
      );
    });

    test('a hosted failure recorded in the state file clears a failure kept in memory', () async {
      final reader = FakeBackupStateReader();
      final dest = _wi211Dest('ev-host');
      var n = 0;
      late _Wi211Rig r;
      final cli = backupFakeCli(
        onBackup: (call) {
          n++;
          if (n == 1) return fixtureTooOld();
          reader.setFileEntry(
            call.flag('state-file')!,
            dest.path,
            BackupStatus(
              lastAttemptAt: r.clock.now(),
              lastResult: 'backup_destination_unavailable',
            ),
          );
          return FakeMemexCli.error(
            'backup_destination_unavailable',
            'the folder is not there',
          );
        },
      );
      r = await _wi211Build(
        cli: cli,
        overrides: [backupStateReaderProvider.overrideWithValue(reader)],
      );

      expect(r.queue.enqueue(_wi211Job(hosted, dest)), isTrue);
      await _wi211Until('the first end', () => r.ends.length == 1);
      expect(r.queue.failureOf(dest.id), isNotNull);

      r.clock.advance(const Duration(minutes: 1));
      expect(r.queue.enqueue(_wi211Job(hosted, dest)), isTrue);
      await _wi211Until('the second end', () => r.ends.length == 2);

      expect(r.queue.failureOf(dest.id), isNull);
      expect(reader.fileReads.map((e) => e.stateFile).toSet(), {
        hostedBackupStateFile(r.appSupport.path, hosted),
      }, reason: 'a hosted run reads its own state file, never a vault path');
      expect(reader.reads, isEmpty);
    });

    test('a waiting code does not read the state file after the run', () async {
      final reader = FakeBackupStateReader();
      final dest = _wi211Dest('ev-wait');
      final r = await _wi211Build(
        cli: backupFakeCli(
          backup: FakeMemexCli.error('backup_in_progress', 'running'),
        ),
        overrides: [backupStateReaderProvider.overrideWithValue(reader)],
      );

      expect(r.queue.enqueue(_wi211Job(vaultA, dest)), isTrue);
      await _wi211Until('the run end', () => r.ends.length == 1);

      expect(r.queue.failureOf(dest.id), isNull);
      expect(reader.reads, hasLength(1), reason: 'only the entry before');
    });

    for (final (testName, token) in <(String, String)>[
      ('an empty stored token makes no call and is kept as unauthorized', ''),
      (
        'a blank stored token makes no call and is kept as unauthorized',
        '  \t ',
      ),
    ]) {
      test(testName, () async {
        final r = await _wi211Build();
        r.tokens.tokens[_wi211ServerId] = token;
        r.clock.advance(const Duration(minutes: 4));
        final dest = _wi211Dest('tk-blank');

        expect(r.queue.enqueue(_wi211Job(hosted, dest)), isTrue);
        await _wi211Until('the run end', () => r.ends.length == 1);
        await _wi211Settle();

        expect(r.backups, isEmpty, reason: 'memex is never called');
        final failure = r.queue.failureOf(dest.id)!;
        expect(failure.code, 'unauthorized');
        expect(failure.message, isNull);
        expect(failure.recorded, isFalse);
        expect(failure.at, _wi211Start.add(const Duration(minutes: 4)));
      });
    }
  });

  // ------------------------------------------------------------------
  // Fix round 1, finding 3: the token is read at run start, every run.
  // ------------------------------------------------------------------
  group('verify: token read per run', () {
    test(
      'a token entered again is used by the next hosted run of the same server',
      () async {
        final r = await _wi211Build();
        const second = 'tok-211-second-token';

        expect(r.queue.enqueue(_wi211Job(hosted, _wi211Dest('tr-1'))), isTrue);
        await _wi211Until('the first end', () => r.ends.length == 1);
        r.tokens.tokens[_wi211ServerId] = second;
        expect(r.queue.enqueue(_wi211Job(hosted, _wi211Dest('tr-2'))), isTrue);
        await _wi211Until('the second end', () => r.ends.length == 2);

        expect(r.backups, hasLength(2));
        expect(r.backups[0].environment, {'MEMEX_ACCESS_TOKEN': _wi211Token});
        expect(r.backups[1].environment, {'MEMEX_ACCESS_TOKEN': second});
        expect(r.tokens.calls, [
          'read $_wi211ServerId',
          'read $_wi211ServerId',
        ], reason: 'one read per run');
      },
    );

    test(
      'a token entered while a hosted job waits is the one it runs with',
      () async {
        final gate = _Wi211Gate();
        final r = await _wi211Build(cli: backupFakeCli(onBackup: gate.handle));
        const entered = 'tok-211-entered-while-waiting';

        expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('tw-1'))), isTrue);
        expect(r.queue.enqueue(_wi211Job(hosted, _wi211Dest('tw-2'))), isTrue);
        await _wi211Until('the first run', () => r.backups.length == 1);
        expect(r.tokens.calls, isEmpty, reason: 'no read while the job waits');

        r.tokens.tokens[_wi211ServerId] = entered;
        gate.release(0);
        await _wi211Until('the second run', () => r.backups.length == 2);
        gate.release(1);
        await _wi211Until('two run ends', () => r.ends.length == 2);

        expect(r.backups[1].environment, {'MEMEX_ACCESS_TOKEN': entered});
        expect(r.tokens.calls, ['read $_wi211ServerId']);
      },
    );

    test(
      'a token removed after a good run makes the next run unauthorized',
      () async {
        final r = await _wi211Build();

        expect(r.queue.enqueue(_wi211Job(hosted, _wi211Dest('tn-1'))), isTrue);
        await _wi211Until('the first end', () => r.ends.length == 1);
        r.tokens.tokens.remove(_wi211ServerId);
        expect(r.queue.enqueue(_wi211Job(hosted, _wi211Dest('tn-2'))), isTrue);
        await _wi211Until('the second end', () => r.ends.length == 2);

        expect(r.backups, hasLength(1), reason: 'the second run never calls');
        expect(r.queue.failureOf('tn-2')!.code, 'unauthorized');
      },
    );
  });

  // ------------------------------------------------------------------
  // Fix round 1, finding 2: the queue and the #315 controller write the
  // same set with the same keys; neither takes out a path the other holds.
  // ------------------------------------------------------------------
  group('verify: two writers of backupInFlightProvider', () {
    // The legacy controller adds a vault path while its run goes and takes it
    // out when the run ends; these helpers write the set the same way.
    void legacyAdds(_Wi211Rig r, String path) {
      final n = r.container.read(backupInFlightProvider.notifier);
      n.state = {...n.state, path};
    }

    void legacyRemoves(_Wi211Rig r, String path) {
      final n = r.container.read(backupInFlightProvider.notifier);
      n.state = {...n.state}..remove(path);
    }

    test('a path the legacy controller holds stays when the queue run of that vault ends', () async {
      final gate = _Wi211Gate();
      final r = await _wi211Build(cli: backupFakeCli(onBackup: gate.handle));
      legacyAdds(r, vaultA.path);

      expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('sh-1'))), isTrue);
      await _wi211Until('the run', () => r.backups.length == 1);
      expect(r.inFlight, {vaultA.path});

      gate.release(0);
      await _wi211Until('the run end', () => r.ends.length == 1);
      await _wi211Settle();
      expect(r.inFlight, {
        vaultA.path,
      }, reason: 'the legacy run is still going');

      legacyRemoves(r, vaultA.path);
      await _wi211Settle();
      expect(r.inFlight, isEmpty, reason: 'nothing puts it back');
    });

    test('a path the legacy controller holds stays until both queued jobs of the vault end', () async {
      final gate = _Wi211Gate();
      final r = await _wi211Build(cli: backupFakeCli(onBackup: gate.handle));
      legacyAdds(r, vaultA.path);

      expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('sh-2a'))), isTrue);
      expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('sh-2b'))), isTrue);
      await _wi211Until('the first run', () => r.backups.length == 1);
      gate.release(0);
      await _wi211Until('the second run', () => r.backups.length == 2);
      expect(r.inFlight, {vaultA.path});
      gate.release(1);
      await _wi211Until('two run ends', () => r.ends.length == 2);
      await _wi211Settle();

      expect(r.inFlight, {vaultA.path});
      legacyRemoves(r, vaultA.path);
      await _wi211Settle();
      expect(r.inFlight, isEmpty);
    });

    test('a path the legacy controller takes out while the queue still runs the vault comes back', () async {
      final gate = _Wi211Gate();
      final r = await _wi211Build(cli: backupFakeCli(onBackup: gate.handle));
      legacyAdds(r, vaultA.path);
      final seen = <bool>[];
      final sub = r.container.listen<Set<String>>(
        backupInFlightProvider,
        (_, next) => seen.add(next.contains(vaultA.path)),
      );
      addTearDown(sub.close);

      expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('sh-3'))), isTrue);
      await _wi211Until('the run', () => r.backups.length == 1);
      expect(seen, isEmpty, reason: 'the queue adds nothing to a held path');

      legacyRemoves(r, vaultA.path);
      expect(
        r.inFlight.contains(vaultA.path),
        isFalse,
        reason: 'listeners see the legacy change first, in order',
      );
      await _wi211Settle();
      expect(r.inFlight, {vaultA.path}, reason: 'the queue run still goes');
      expect(seen, [false, true], reason: 'one out, one back, in order');

      gate.release(0);
      await _wi211Until('the run end', () => r.ends.length == 1);
      await _wi211Settle();
      expect(r.inFlight, isEmpty, reason: 'the queue now owns its path');
      expect(seen, [false, true, false]);
    });

    test(
      'every path the legacy controller takes out in one change comes back',
      () async {
        final gate = _Wi211Gate();
        final r = await _wi211Build(cli: backupFakeCli(onBackup: gate.handle));
        legacyAdds(r, vaultA.path);
        legacyAdds(r, vaultB.path);

        expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('sh-4a'))), isTrue);
        expect(r.queue.enqueue(_wi211Job(vaultB, _wi211Dest('sh-4b'))), isTrue);
        await _wi211Until('the run', () => r.backups.length == 1);

        final n = r.container.read(backupInFlightProvider.notifier);
        n.state = {};
        await _wi211Settle();
        expect(r.inFlight, {vaultA.path, vaultB.path});

        gate.release(0);
        await _wi211Until('the second run', () => r.backups.length == 2);
        gate.release(1);
        await _wi211Until('two run ends', () => r.ends.length == 2);
        await _wi211Settle();
        expect(r.inFlight, isEmpty);
      },
    );

    test(
      'a path of another vault the legacy controller takes out is not put back',
      () async {
        final gate = _Wi211Gate();
        final r = await _wi211Build(cli: backupFakeCli(onBackup: gate.handle));
        legacyAdds(r, vaultB.path);

        expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('sh-5'))), isTrue);
        await _wi211Until('the run', () => r.backups.length == 1);
        legacyRemoves(r, vaultB.path);
        await _wi211Settle();

        expect(r.inFlight, {vaultA.path}, reason: 'the queue holds only A');
        gate.release(0);
        await _wi211Until('the run end', () => r.ends.length == 1);
        expect(r.inFlight, isEmpty);
      },
    );

    test('the delete guard still refuses the vault after the legacy controller takes its path out', () async {
      final gate = _Wi211Gate();
      final r = await _wi211Build(cli: backupFakeCli(onBackup: gate.handle));
      final deleter = r.container.read(vaultDeleterProvider);
      final refused = vaultBackupRunningMessage(vaultA.path);
      legacyAdds(r, vaultA.path);

      expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('sh-6'))), isTrue);
      await _wi211Until('the run', () => r.backups.length == 1);
      legacyRemoves(r, vaultA.path);
      await _wi211Settle();

      final during = await deleter.delete(vaultA.path);
      expect(during, isA<VaultDeleteFailed>());
      expect((during as VaultDeleteFailed).message, refused);
      gate.release(0);
      await _wi211Until('the run end', () => r.ends.length == 1);
    });

    test(
      'a path taken out just before the container is disposed is not put back',
      () async {
        final gate = _Wi211Gate();
        final r = await _wi211Build(cli: backupFakeCli(onBackup: gate.handle));
        legacyAdds(r, vaultA.path);

        expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('sh-7'))), isTrue);
        await _wi211Until('the run', () => r.backups.length == 1);
        legacyRemoves(r, vaultA.path);
        r.container.dispose();
        gate.release(0);
        // A restore that read the disposed container would throw here.
        await _wi211Settle();

        expect(r.ends, isEmpty);
      },
    );
  });

  group('verify: dispose and shared in-flight set', () {
    test('disposing the container ends a running run without touching the app and drops queued runs', () async {
      final gate = _Wi211Gate();
      final r = await _wi211Build(cli: backupFakeCli(onBackup: gate.handle));
      final queue = r.queue;

      expect(queue.enqueue(_wi211Job(vaultA, _wi211Dest('z-1'))), isTrue);
      expect(queue.enqueue(_wi211Job(vaultB, _wi211Dest('z-2'))), isTrue);
      await _wi211Until('the first run', () => r.backups.length == 1);

      r.container.dispose();
      gate.release(0);
      await _wi211Settle();

      expect(r.backups, hasLength(1), reason: 'the queued run never starts');
      expect(r.ends, isEmpty, reason: 'no run end after dispose');
      expect(
        queue.enqueue(_wi211Job(vaultA, _wi211Dest('z-3'))),
        isFalse,
        reason: 'a disposed queue takes no jobs',
      );
      expect(r.backups, hasLength(1));
    });

    test(
      'the queue leaves other paths in backupInFlightProvider alone',
      () async {
        final gate = _Wi211Gate();
        final r = await _wi211Build(cli: backupFakeCli(onBackup: gate.handle));
        const other = '/vaults/Other';
        final notifier = r.container.read(backupInFlightProvider.notifier);
        notifier.state = {...notifier.state, other};

        expect(r.queue.enqueue(_wi211Job(vaultA, _wi211Dest('co-1'))), isTrue);
        expect(r.inFlight, {other, vaultA.path}, reason: 'adds only its own');

        await _wi211Until('the run', () => r.backups.length == 1);
        notifier.state = {...notifier.state, '/vaults/Third'};
        gate.release(0);
        await _wi211Until('the run end', () => r.ends.length == 1);

        expect(r.inFlight, {
          other,
          '/vaults/Third',
        }, reason: 'removes only its own');
      },
    );
  });

  // ------------------------------------------------------------------
  // AC 7: hygiene. Green on main: A0's idle queue reads no wall time
  // either; this guards the live queue.
  // ------------------------------------------------------------------
  group('AC 7 hygiene', () {
    test('desktop backup queue never reads wall time or makes a Timer', () {
      final source = File('lib/src/state/desktop_backup_queue.dart')
          .readAsStringSync();
      expect(source.contains('DateTime.now('), isFalse);
      expect(RegExp(r'\bTimer(\.periodic)?\(').hasMatch(source), isFalse);
    });
  });
}
