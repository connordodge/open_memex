// WI #249 (A0, D1, Spec #248 Req 3-5, TD "Shell selection"): the app root
// picks the shell by `appPlatformProvider`. Desktop builds today's
// OpenMemexApp and starts its hosts (app exit, updater menu, window title,
// backups, the spelling, Agents and Find menu syncs). ios builds the Mobile
// app root, which builds none of them, raises no MissingPluginException,
// and routes launch: first launch with no saved server, else the saved
// hosted last vault opened through `vaultOpenControllerProvider`. A local
// last vault is never opened on iOS.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/main.dart';
import 'package:open_memex_app/src/mobile/mobile_app.dart';
import 'package:open_memex_app/src/screens/vault_picker.dart';
import 'package:open_memex_app/src/state/agents_sheet/agents_menu_enablement.dart';
import 'package:open_memex_app/src/state/app_exit.dart';
import 'package:open_memex_app/src/state/app_focus.dart';
import 'package:open_memex_app/src/state/app_platform.dart';
import 'package:open_memex_app/src/state/app_support_dir.dart';
import 'package:open_memex_app/src/state/backup_controller.dart';
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/find_menu_enablement.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/settings.dart';
import 'package:open_memex_app/src/state/spelling_menu_sync.dart';
import 'package:open_memex_app/src/state/tabs_state.dart';
import 'package:open_memex_app/src/state/token_store.dart';
import 'package:open_memex_app/src/state/vault_open_controller.dart';
import 'package:open_memex_app/src/state/vault_open_hosted.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/updater/update_controller.dart';
import 'package:open_memex_app/src/updater/update_seams.dart';
import 'package:open_memex_app/src/updater/updater_menu_host.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_vault_access.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/app_exit_fakes.dart';
import '../support/app_harness.dart';
import '../support/backup_fakes.dart';
import '../support/fake_clock.dart';
import '../support/fake_memex_cli.dart';
import '../support/fake_vault_db.dart';
import '../support/font_fetch_hold.dart';
import '../support/hosted_harness.dart';
import '../support/mobile_pump.dart';
import '../support/poll_fakes.dart';
import '../support/token_store_fakes.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);

const _firstLaunch = Key('mobile-first-launch');
const _shell = Key('mobile-shell');

/// Every provider a container built, in order.
class _Wi249Recorder extends ProviderObserver {
  final List<ProviderBase<Object?>> added = [];

  @override
  void didAddProvider(
    ProviderBase<Object?> provider,
    Object? value,
    ProviderContainer container,
  ) => added.add(provider);
}

/// The providers the desktop shell alone starts (TD "Shell selection").
final _wi249DesktopOnly = <String, ProviderBase<Object?>>{
  'tabsProvider': tabsProvider,
  'backupsControllerProvider': backupsControllerProvider,
  'updateControllerProvider': updateControllerProvider,
  'appExitHostProvider': appExitHostProvider,
  'windowTitleProvider': windowTitleProvider,
  'spellingMenuSyncProvider': spellingMenuSyncProvider,
  'agentsMenuEnablementProvider': agentsMenuEnablementProvider,
  'findMenuEnablementProvider': findMenuEnablementProvider,
};

/// The desktop-only providers [recorder] saw built.
List<String> _wi249DesktopBuilt(_Wi249Recorder recorder) => [
  for (final MapEntry(:key, :value) in _wi249DesktopOnly.entries)
    if (recorder.added.contains(value)) key,
];

/// The open controller with every vault it was asked to open recorded:
/// `openVault` (and so `openVaultGuarded`), `switchToVault`, and
/// `launchReopen` (as the last vault it reopens).
class _Wi249OpenRecorder extends VaultOpenController {
  _Wi249OpenRecorder(super.ref) : _ref249 = ref;

  final Ref _ref249;
  final List<VaultRef> asked = [];

  @override
  Future<VaultOpenOutcome> openVault(VaultRef vault) {
    asked.add(vault);
    return super.openVault(vault);
  }

  @override
  Future<VaultOpenOutcome> switchToVault(BuildContext context, VaultRef vault) {
    asked.add(vault);
    return super.switchToVault(context, vault);
  }

  @override
  Future<VaultOpenOutcome> launchReopen() {
    final last = _ref249.read(settingsProvider).lastVaultRef;
    if (last != null) asked.add(last);
    return super.launchReopen();
  }
}

Override _wi249RecordOpens() =>
    vaultOpenControllerProvider.overrideWith(_Wi249OpenRecorder.new);

_Wi249OpenRecorder _wi249Opens(MobileRig rig) =>
    rig.read(vaultOpenControllerProvider) as _Wi249OpenRecorder;

/// Runs [body] with FlutterError reports recorded instead of failing at
/// once, and returns them.
Future<List<FlutterErrorDetails>> _wi249CollectFlutterErrors(
  Future<void> Function() body,
) async {
  final previous = FlutterError.onError;
  final errors = <FlutterErrorDetails>[];
  FlutterError.onError = errors.add;
  try {
    await body();
  } finally {
    FlutterError.onError = previous;
  }
  return errors;
}

void main() {
  holdFontFetches();

  group('AC3 desktop shell', () {
    testWidgets(
      'with appPlatformProvider desktop the root builds OpenMemexApp and starts the exit updater title backups and menu hosts',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final tokens = FakeTokenStore();
        final settings = (await tester.runAsync(
          () => loadSettingsKeepingPickedBinary(tokenStore: tokens),
        ))!;
        final exit = FakeAppExitHost();
        final title = RecordingWindowTitle();
        final recorder = _Wi249Recorder();
        final db = FakeVaultDb.v5();
        final support = Directory.systemTemp.createTempSync('om249_desktop_');
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        final container = ProviderContainer(
          overrides: [
            ...appRootOverrides,
            appPlatformProvider.overrideWithValue(AppPlatform.desktop),
            settingsProvider.overrideWith((_) => settings),
            tokenStoreProvider.overrideWithValue(tokens),
            vaultDbProvider.overrideWithValue(db),
            memexCliProvider.overrideWithValue(FakeMemexCli()),
            clockProvider.overrideWithValue(FakeClock()),
            utcOffsetProvider.overrideWithValue(() => Duration.zero),
            appFocusProvider.overrideWith(() => FakeAppFocus()),
            appExitHostProvider.overrideWithValue(exit),
            windowTitleProvider.overrideWithValue(title),
            backupsControllerProvider.overrideWith(
              (_) => FakeBackupsController(),
            ),
            updatesEnabledProvider.overrideWithValue(false),
            hostedHttpClientProvider.overrideWithValue(
              FakeVaultServerRouter(const []),
            ),
            appSupportDirProvider.overrideWithValue(support.path),
          ],
          observers: [recorder],
        );
        addTearDown(() => support.deleteSync(recursive: true));
        addTearDown(db.close);
        addTearDown(container.dispose);
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const AppRoot(child: OpenMemexApp()),
          ),
        );
        await pumpFrames(tester);

        expect(find.byType(OpenMemexApp), findsOneWidget);
        expect(find.byType(MobileApp), findsNothing);
        expect(find.byType(VaultPickerScreen), findsOneWidget);
        expect(exit.attachCount, 1, reason: 'the app-exit host is attached');
        expect(exit.isAttached, isTrue);
        expect(title.titles, isNotEmpty, reason: 'the window title follows');
        expect(
          _wi249DesktopBuilt(recorder),
          containsAll([
            'backupsControllerProvider',
            'spellingMenuSyncProvider',
            'agentsMenuEnablementProvider',
            'findMenuEnablementProvider',
            'updateControllerProvider',
            'appExitHostProvider',
            'windowTitleProvider',
          ]),
        );
        expect(recorder.added, contains(windowTitleTextProvider));

        // The updater menu host answers Check for Updates… from the menu.
        const codec = StandardMethodCodec();
        tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          updaterChannel.name,
          codec.encodeMethodCall(const MethodCall('checkForUpdatesFromMenu')),
          (_) {},
        );
        await pumpFrames(tester);
        expect(
          find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == '_UpdateModal',
          ),
          findsOneWidget,
          reason: 'the UpdaterMenuHost opened the update modal',
        );
      },
    );
  });

  group('AC4 mobile shell builds no desktop host', () {
    for (final (name, servers, last) in [
      (
        'with appPlatformProvider ios the root builds the Mobile app root and no desktop host at first launch',
        const <HostedServerFixture>[],
        null,
      ),
      (
        'with appPlatformProvider ios the root builds the Mobile app root and no desktop host with a hosted vault open',
        [mobileServer()],
        mobileHomeRef,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final recorder = _Wi249Recorder();
        final rig = await pumpMobileApp(
          tester,
          servers: servers,
          lastVault: last,
          recents: [?last],
          child: const AppRoot(child: OpenMemexApp()),
          observers: [recorder],
        );

        expect(find.byType(MobileApp), findsOneWidget);
        expect(find.byType(OpenMemexApp), findsNothing);
        expect(recorder.added, contains(appPlatformProvider));
        expect(_wi249DesktopBuilt(recorder), isEmpty);
        expect(rig.read(currentVaultProvider), last);
        expect(
          find.byKey(last == null ? _firstLaunch : _shell),
          findsOneWidget,
        );
      }, variant: _ios);
    }
  });

  group('AC5 no missing plugin', () {
    for (final (name, size, servers, last, key) in [
      (
        'pumping the Mobile app root at first launch with no method channel mocked raises no MissingPluginException and no FlutterError',
        MobileSize.iPhone,
        const <HostedServerFixture>[],
        null,
        _firstLaunch,
      ),
      (
        'pumping the Mobile app root with a hosted vault open and no method channel mocked raises no MissingPluginException and no FlutterError',
        MobileSize.iPad,
        [mobileServer()],
        mobileHomeRef,
        _shell,
      ),
    ]) {
      testWidgets(name, (tester) async {
        final errors = await _wi249CollectFlutterErrors(() async {
          await pumpMobileApp(
            tester,
            size: size,
            servers: servers,
            lastVault: last,
            recents: [?last],
          );
        });

        expect(
          errors.map((e) => e.exceptionAsString()),
          isEmpty,
          reason: 'no FlutterError, MissingPluginException included',
        );
        expect(tester.takeException(), isNull);
        final root = find.byKey(key);
        expect(root, findsOneWidget);
        expect(find.byType(MaterialApp), findsOneWidget);
        expect(Theme.of(tester.element(root)).brightness, Brightness.dark);
      }, variant: _ios);
    }
  });

  group('AC14 launch routing', () {
    testWidgets(
      'with no saved server the Mobile app root shows the first launch placeholder and opens nothing',
      (tester) async {
        final rig = await pumpMobileApp(
          tester,
          // A last vault whose server is no longer saved changes nothing.
          lastVault: mobileHomeRef,
          recents: const [mobileHomeRef],
          overrides: [_wi249RecordOpens()],
        );

        expect(find.byKey(_firstLaunch), findsOneWidget);
        expect(find.byKey(_shell), findsNothing);
        expect(_wi249Opens(rig).asked, isEmpty);
        expect(rig.read(currentVaultProvider), isNull);
        expect(rig.router.sent, isEmpty, reason: 'no server is asked');
      },
      variant: _ios,
    );

    testWidgets(
      'with a saved server and a hosted last vault the Mobile app root opens it through vaultOpenControllerProvider and shows the shell placeholder',
      (tester) async {
        final rig = await pumpMobileApp(
          tester,
          servers: [mobileServer()],
          recents: const [mobileHomeRef],
          lastVault: mobileHomeRef,
          overrides: [_wi249RecordOpens()],
        );

        expect(_wi249Opens(rig).asked, [mobileHomeRef]);
        expect(rig.read(currentVaultProvider), mobileHomeRef);
        expect(find.byKey(_shell), findsOneWidget);
        expect(find.byKey(_firstLaunch), findsNothing);
        expect(
          rig.servers.single.server.requests.map((r) => r.url.path),
          contains('/vaults/$mobileVaultName/api/v1/info'),
        );
      },
      variant: _ios,
    );

    testWidgets('a LocalVaultRef last vault is never opened on iOS', (
      tester,
    ) async {
      const local = LocalVaultRef('/srv/vaults/journal');
      final rig = await pumpMobileApp(
        tester,
        servers: [mobileServer()],
        recents: const [local, mobileHomeRef],
        lastVault: local,
        overrides: [_wi249RecordOpens()],
      );

      expect(_wi249Opens(rig).asked.whereType<LocalVaultRef>(), isEmpty);
      expect(rig.read(currentVaultProvider), isNot(isA<LocalVaultRef>()));
      // #291: a vault list root (no hosted vault to restore) counts too.
      expect(
        find.byKey(_firstLaunch).evaluate().length +
            find.byKey(_shell).evaluate().length +
            find.byKey(const Key('mobile-vault-list')).evaluate().length,
        1,
        reason: 'the Mobile app root still shows one of its placeholders',
      );
    }, variant: _ios);
  });
}
