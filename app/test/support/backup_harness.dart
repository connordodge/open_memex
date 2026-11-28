// WI #321 (A0, D19): the one pump helper every backup WI uses (A1-A6). A0
// only: nobody else edits it. It wires a ProviderScope (or a bare container)
// with a FakeClock (no real timer is ever created: time moves only with
// `clock.advance`), a FakeMemexCli, mock SharedPreferences, a FakeTokenStore
// and every backup fake. No real `memex`, network, Keychain or `~/Library`.
//
// WI #206 (A0, Spec #197, D13): the destinations seam joins it. Every build
// also wires a `FakeDesktopBackupQueue`, a fixed `utcOffsetAtProvider`
// ([backupHarnessUtcOffset], so no test depends on the machine's zone) and,
// unless told otherwise, a `FakeBackupsController`. `pumpBackupsSheet` is the
// one shared pump of the #196 sheet: every #196 widget test uses it.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/cli/backup_cli.dart';
import 'package:open_memex_app/src/state/backup_controller.dart';
import 'package:open_memex_app/src/state/backup_destinations.dart';
import 'package:open_memex_app/src/state/backup_models.dart';
import 'package:open_memex_app/src/state/backup_schedule.dart';
import 'package:open_memex_app/src/state/backup_state_reader.dart';
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/desktop_backup_queue.dart';
import 'package:open_memex_app/src/state/settings.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/vault_access/hosted/backup.dart';
import 'package:open_memex_app/src/widgets/backups/backups_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'backup_fakes.dart';
import 'fake_clock.dart';
import 'fake_memex_cli.dart';
import 'font_fetch_hold.dart';
import 'token_store_fakes.dart';

/// The UTC offset every harness build answers from `utcOffsetAtProvider`
/// unless a test passes its own: this computer at UTC+1, as the #196 boards
/// show ("nas runs UTC, this computer UTC+1").
const backupHarnessUtcOffset = Duration(hours: 1);

/// Everything a backup test drives and inspects.
class BackupHarness {
  BackupHarness({
    required this.container,
    required this.clock,
    required this.cli,
    required this.runner,
    required this.reader,
    required this.hostedApi,
    required this.probe,
    required this.controller,
    required this.backups,
    required this.queue,
  });

  final ProviderContainer container;

  /// Manual time. Nothing fires until `clock.advance`.
  final FakeClock clock;

  /// Behind `memexCliProvider`. Registers no handlers: the runner fake sits
  /// above it, so a test of the real `CliBackupRunner` registers its own.
  final FakeMemexCli cli;

  final FakeBackupRunner runner;
  final FakeBackupStateReader reader;
  final FakeHostedBackupApi hostedApi;
  final FakeCloudFolderProbe probe;

  /// The fake behind `backupControllerProvider` (#315); null when the harness
  /// was built with `realController: true` (the live controller runs over the
  /// other fakes).
  final FakeBackupController? controller;

  /// WI #206: the fake behind `backupsControllerProvider`; null when the
  /// harness was built with `realBackupsController: true` (A4b's tests run
  /// the real one over the other fakes).
  final FakeBackupsController? backups;

  /// WI #206: behind `desktopBackupQueueProvider`.
  final FakeDesktopBackupQueue queue;

  /// WI #206: what `showBackupsSheet` returned; set by [pumpBackupsSheet],
  /// completes when the sheet closes.
  Future<void>? sheetClosed;

  T read<T>(ProviderListenable<T> provider) => container.read(provider);
}

/// Builds the harness: a container with an override for every backup seam. [prefs] seeds mock
/// SharedPreferences (the `memex.binary_path` of the fake binary is always
/// present). [realController] leaves `backupControllerProvider` to the live
/// controller (A3's tests); otherwise a [FakeBackupController] answers (an
/// injected [controller] always wins). [realBackupsController] does the same
/// for `backupsControllerProvider` and [backups]. [noHostedApi] makes
/// `hostedBackupApiProvider` answer null, as it does when no hosted vault is
/// open: [BackupHarness.hostedApi] is then a fake nothing is wired to, so its
/// `calls` stay empty. [utcOffsetAt] replaces the fixed
/// [backupHarnessUtcOffset]. [overrides] are appended after every harness
/// override (a test's own win): the way to override providers the harness
/// does not know (the sidebar's, a vault's), so no filler needs to bypass it.
Future<BackupHarness> _build({
  FakeClock? clock,
  FakeBackupRunner? runner,
  FakeBackupStateReader? reader,
  FakeHostedBackupApi? hostedApi,
  FakeCloudFolderProbe? probe,
  FakeMemexCli? cli,
  FakeBackupController? controller,
  bool realController = false,
  FakeBackupsController? backups,
  bool realBackupsController = false,
  FakeDesktopBackupQueue? queue,
  UtcOffsetAt? utcOffsetAt,
  bool noHostedApi = false,
  List<Override> overrides = const [],
  VaultRef? vault,
  Map<String, Object> prefs = const {},
}) async {
  SharedPreferences.setMockInitialValues({
    'memex.binary_path': 'fake-memex',
    ...prefs,
  });
  final settings = await loadSettingsKeepingPickedBinary(
    tokenStore: FakeTokenStore(),
  );
  final fakeClock = clock ?? FakeClock();
  final fakeCli = cli ?? FakeMemexCli();
  final fakeRunner = runner ?? FakeBackupRunner();
  final fakeReader = reader ?? FakeBackupStateReader();
  final fakeApi = hostedApi ?? FakeHostedBackupApi();
  final fakeProbe = probe ?? FakeCloudFolderProbe();
  final fakeQueue = queue ?? FakeDesktopBackupQueue();
  // An injected controller always wins over `realController`.
  final fakeController = realController && controller == null
      ? null
      : (controller ?? FakeBackupController());
  final fakeBackups = realBackupsController && backups == null
      ? null
      : (backups ?? FakeBackupsController());
  final offsetAt = utcOffsetAt ?? (_) => backupHarnessUtcOffset;
  final allOverrides = <Override>[
    settingsProvider.overrideWith((_) => settings),
    clockProvider.overrideWithValue(fakeClock),
    memexCliProvider.overrideWithValue(fakeCli),
    backupRunnerProvider.overrideWithValue(fakeRunner),
    backupStateReaderProvider.overrideWithValue(fakeReader),
    hostedBackupApiProvider.overrideWithValue(noHostedApi ? null : fakeApi),
    cloudFolderProbeProvider.overrideWithValue(fakeProbe),
    desktopBackupQueueProvider.overrideWithValue(fakeQueue),
    utcOffsetAtProvider.overrideWithValue(offsetAt),
    if (fakeController != null)
      backupControllerProvider.overrideWith((_) => fakeController),
    if (fakeBackups != null)
      backupsControllerProvider.overrideWith((_) => fakeBackups),
    if (vault != null) currentVaultProvider.overrideWith((_) => vault),
    // Last, so a test's own override wins over the harness's.
    ...overrides,
  ];
  return BackupHarness(
    container: ProviderContainer(overrides: allOverrides),
    clock: fakeClock,
    cli: fakeCli,
    runner: fakeRunner,
    reader: fakeReader,
    hostedApi: fakeApi,
    probe: fakeProbe,
    controller: fakeController,
    backups: fakeBackups,
    queue: fakeQueue,
  );
}

/// A bare [ProviderContainer] with every backup seam in place, for
/// non-widget tests (the live controller's schedule, the settings, the
/// destination discovery). Disposed at test end.
///
/// [vault] is the open vault (`currentVaultProvider`), if the test needs one.
/// Pass a [clock] to start time somewhere else than the FakeClock default.
/// Both controllers default to the real ones here (`realController`,
/// `realBackupsController`).
Future<BackupHarness> createBackupContainer({
  FakeClock? clock,
  FakeBackupRunner? runner,
  FakeBackupStateReader? reader,
  FakeHostedBackupApi? hostedApi,
  FakeCloudFolderProbe? probe,
  FakeMemexCli? cli,
  FakeBackupController? controller,
  bool realController = true,
  FakeBackupsController? backups,
  bool realBackupsController = true,
  FakeDesktopBackupQueue? queue,
  UtcOffsetAt? utcOffsetAt,
  bool noHostedApi = false,
  List<Override> overrides = const [],
  VaultRef? vault,
  Map<String, Object> prefs = const {},
}) async {
  final harness = await _build(
    clock: clock,
    runner: runner,
    reader: reader,
    hostedApi: hostedApi,
    probe: probe,
    cli: cli,
    controller: controller,
    realController: realController,
    backups: backups,
    realBackupsController: realBackupsController,
    queue: queue,
    utcOffsetAt: utcOffsetAt,
    noHostedApi: noHostedApi,
    overrides: overrides,
    vault: vault,
    prefs: prefs,
  );
  addTearDown(harness.container.dispose);
  return harness;
}

/// Pumps [child] (inside a MaterialApp, so dialogs and sheets work) under a
/// ProviderScope with every backup seam in place. Returns the harness. Use
/// `tester.pump(duration)` to step frames: never `pumpAndSettle` on a screen
/// with a repeating animation.
///
/// By default `backupControllerProvider` is a [FakeBackupController]
/// (`harness.controller`); pass `realController: true` to run the live one.
/// `backupsControllerProvider` is a [FakeBackupsController]
/// (`harness.backups`) unless `realBackupsController: true`.
Future<BackupHarness> pumpBackupWidget(
  WidgetTester tester,
  Widget child, {
  FakeClock? clock,
  FakeBackupRunner? runner,
  FakeBackupStateReader? reader,
  FakeHostedBackupApi? hostedApi,
  FakeCloudFolderProbe? probe,
  FakeMemexCli? cli,
  FakeBackupController? controller,
  bool realController = false,
  FakeBackupsController? backups,
  bool realBackupsController = false,
  FakeDesktopBackupQueue? queue,
  UtcOffsetAt? utcOffsetAt,
  bool noHostedApi = false,
  List<Override> overrides = const [],
  VaultRef? vault,
  Map<String, Object> prefs = const {},
  Size surfaceSize = const Size(1200, 900),
}) async {
  final harness = await _build(
    clock: clock,
    runner: runner,
    reader: reader,
    hostedApi: hostedApi,
    probe: probe,
    cli: cli,
    controller: controller,
    realController: realController,
    backups: backups,
    realBackupsController: realBackupsController,
    queue: queue,
    utcOffsetAt: utcOffsetAt,
    noHostedApi: noHostedApi,
    overrides: overrides,
    vault: vault,
    prefs: prefs,
  );
  tester.view.physicalSize = surfaceSize;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(harness.container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: harness.container,
      child: MaterialApp(home: Scaffold(body: child)),
    ),
  );
  await tester.pump();
  return harness;
}

/// WI #206: the one shared pump of the #196 Backups sheet. It opens the
/// sheet for [vault] the way the app does (`showBackupsSheet`) under a
/// ProviderScope with every backup seam faked, `utcOffsetAtProvider` fixed
/// ([backupHarnessUtcOffset] unless [utcOffsetAt]), and
/// `backupsControllerProvider` a [FakeBackupsController] (`harness.backups`)
/// showing [views] (each keyed by its own vault) unless
/// `realBackupsController`. [surfaceSize] and [textScale] set the window
/// (board A4: 720 x 800 at 1.3). It returns once the sheet is up.
///
/// The file must call `holdFontFetches()` at the top of `main()`: the pump
/// throws a [StateError] otherwise, so no #196 widget test lays text out in a
/// font fetched mid-test.
Future<BackupHarness> pumpBackupsSheet(
  WidgetTester tester, {
  required VaultRef vault,
  List<VaultBackupsView> views = const [],
  FakeClock? clock,
  FakeBackupRunner? runner,
  FakeBackupStateReader? reader,
  FakeHostedBackupApi? hostedApi,
  FakeCloudFolderProbe? probe,
  FakeMemexCli? cli,
  FakeBackupController? controller,
  FakeBackupsController? backups,
  bool realBackupsController = false,
  FakeDesktopBackupQueue? queue,
  UtcOffsetAt? utcOffsetAt,
  bool noHostedApi = false,
  List<Override> overrides = const [],
  Map<String, Object> prefs = const {},
  Size surfaceSize = const Size(1200, 900),
  double textScale = 1,
}) async {
  if (!fontFetchesHeld) {
    throw StateError(
      'pumpBackupsSheet: call holdFontFetches() at the top of main()',
    );
  }
  final harness = await _build(
    clock: clock,
    runner: runner,
    reader: reader,
    hostedApi: hostedApi,
    probe: probe,
    cli: cli,
    controller: controller,
    backups: backups,
    realBackupsController: realBackupsController,
    queue: queue,
    utcOffsetAt: utcOffsetAt,
    noHostedApi: noHostedApi,
    overrides: overrides,
    vault: vault,
    prefs: prefs,
  );
  final fake = harness.backups;
  if (fake != null) {
    for (final view in views) {
      fake.setView(view);
    }
  }
  tester.view.physicalSize = surfaceSize;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  addTearDown(harness.container.dispose);
  late BuildContext host;
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: harness.container,
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              host = context;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    ),
  );
  harness.sheetClosed = showBackupsSheet(host, vault);
  await tester.pump();
  // Past the sheet's 150 ms fade-in.
  await tester.pump(const Duration(milliseconds: 200));
  return harness;
}
