// WI #249 (A0, D1): the one pump every mobile widget test uses. It pumps the
// Mobile app root (or a given child) under the mobile arm's overrides with
// `appPlatformProvider` set to ios, FakeVaultServers behind one router, a
// FakeTokenStore, a FakeClock, a FakeAppLifecycle and a temp app-support
// dir, at one of the three mobile sizes. No real network, Keychain or
// method channel. Frozen once #249 merges: add, never change. Other WIs add
// their own `mobile_<area>_rig.dart` on top of it.
//
// Every mobile widget test runs under
// `variant: TargetPlatformVariant.only(TargetPlatform.iOS)` and calls
// `holdFontFetches()` at the top of `main()`; the pump checks both.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mobile/mobile_app.dart';
import 'package:open_memex_app/src/mobile/mobile_overrides.dart';
import 'package:open_memex_app/src/state/app_lifecycle.dart';
import 'package:open_memex_app/src/state/app_platform.dart';
import 'package:open_memex_app/src/state/app_support_dir.dart';
import 'package:open_memex_app/src/state/clock.dart';
import 'package:open_memex_app/src/state/hosted_connection_state.dart';
import 'package:open_memex_app/src/state/settings.dart';
import 'package:open_memex_app/src/state/token_store.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/vault_access/hosted/hosted_vault_access.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_harness.dart';
import 'app_lifecycle_fakes.dart';
import 'fake_clock.dart';
import 'fake_vault_server.dart';
import 'font_fetch_hold.dart';
import 'hosted_harness.dart';
import 'token_store_fakes.dart';

/// The three sizes mobile tests pump at: the [window] the app draws in and
/// the [display] (the device screen) behind it, both in logical points at a
/// device pixel ratio of 1. [deviceWord] is what `deviceWordProvider`
/// reads for that display.
enum MobileSize {
  /// An iPhone, portrait: 390×844.
  iPhone(window: Size(390, 844), display: Size(390, 844), deviceWord: 'iPhone'),

  /// An iPad, full screen landscape: 1180×820.
  iPad(window: Size(1180, 820), display: Size(1180, 820), deviceWord: 'iPad'),

  /// An iPad in Split View: a 590×820 window on a 1180×820 display.
  iPadSplit(
    window: Size(590, 820),
    display: Size(1180, 820),
    deviceWord: 'iPad',
  );

  const MobileSize({
    required this.window,
    required this.display,
    required this.deviceWord,
  });

  final Size window;
  final Size display;
  final String deviceWord;
}

/// The saved server URL mobile tests use (an invented Tailscale address).
const mobileServerUrl = 'http://100.101.102.103:7878';

/// The vault mobile tests open on the saved server.
const mobileVaultName = 'notes';

/// The hosted ref of [mobileVaultName] on the default mobile server.
const mobileHomeRef = HostedVaultRef(fakeServerId, mobileVaultName);

/// A saved server "nas" at [mobileServerUrl] whose fake serves every
/// fixture domain for [vaultName] ("notes" by default), with its access
/// token saved unless [storeToken] is false.
HostedServerFixture mobileServer({
  String id = fakeServerId,
  String name = fakeServerName,
  String url = mobileServerUrl,
  bool storeToken = true,
  bool seeded = true,
  String vaultName = mobileVaultName,
}) => HostedServerFixture(
  id: id,
  name: name,
  url: url,
  storeToken: storeToken,
  seeded: seeded,
  vaultName: vaultName,
);

/// Everything a mobile test needs after [mobileContainer] or
/// [pumpMobileApp].
class MobileRig {
  MobileRig({
    required this.container,
    required this.servers,
    required this.router,
    required this.tokens,
    required this.clock,
    required this.appSupport,
  });

  final ProviderContainer container;

  /// The saved servers, each with its FakeVaultServer.
  final List<HostedServerFixture> servers;

  /// Routes every hosted request to the fake of the server it is sent to.
  final FakeVaultServerRouter router;
  final FakeTokenStore tokens;
  final FakeClock clock;

  /// The temp dir behind `appSupportDirProvider`.
  final Directory appSupport;

  /// The fake behind `appLifecycleProvider`.
  FakeAppLifecycle get lifecycle =>
      container.read(appLifecycleProvider.notifier) as FakeAppLifecycle;

  AppSettings get settings => container.read(settingsProvider);

  T read<T>(ProviderListenable<T> provider) => container.read(provider);
}

/// A bare [ProviderContainer] wired as the mobile arm of `main()`:
/// [mobileRootOverrides], then `appPlatformProvider` ios, settings loaded
/// from mock prefs ([servers] saved, [recents], [lastVault]; no `memex`
/// binary), a [FakeTokenStore] holding each server's token behind both the
/// settings and `tokenStoreProvider`, `hostedHttpClientProvider` routing to
/// the servers' fakes, `appSupportDirProvider` at a temp dir, a [FakeClock]
/// ([clock], or 2026-10-19 09:00), a fixed +02:00 UTC offset and a
/// [FakeAppLifecycle] at [lifecycle]. [overrides] come last and must not
/// repeat a provider overridden above; [observers] see every provider.
///
/// With no [servers] it is a first launch. Run it inside
/// `tester.runAsync` in a widget test ([pumpMobileApp] does).
Future<MobileRig> mobileContainer({
  List<HostedServerFixture> servers = const [],
  List<VaultRef> recents = const [],
  VaultRef? lastVault,
  FakeClock? clock,
  AppLifecycleState lifecycle = AppLifecycleState.resumed,
  List<Override> overrides = const [],
  List<ProviderObserver> observers = const [],
}) async {
  final prefs = hostedPrefs(
    servers: [for (final s in servers) s.saved],
    recents: recents,
    lastVault: lastVault,
  )..remove('memex.binary_path');
  SharedPreferences.setMockInitialValues(prefs);
  final tokens = FakeTokenStore({
    for (final s in servers) s.id: ?s.storedToken,
  });
  final settings = await loadSettingsKeepingPickedBinary(tokenStore: tokens);
  final router = FakeVaultServerRouter([for (final s in servers) s.server]);
  final fakeClock = clock ?? FakeClock(DateTime(2026, 10, 19, 9));
  final appSupport = Directory.systemTemp.createTempSync('om249_support_');
  final container = ProviderContainer(
    overrides: [
      ...mobileRootOverrides,
      appPlatformProvider.overrideWithValue(AppPlatform.ios),
      settingsProvider.overrideWith((_) => settings),
      tokenStoreProvider.overrideWithValue(tokens),
      hostedHttpClientProvider.overrideWithValue(router),
      appSupportDirProvider.overrideWithValue(appSupport.path),
      clockProvider.overrideWithValue(fakeClock),
      utcOffsetProvider.overrideWithValue(() => const Duration(hours: 2)),
      appLifecycleProvider.overrideWith(() => FakeAppLifecycle(lifecycle)),
      ...overrides,
    ],
    observers: observers,
  );
  addTearDown(() => _deleteQuietly(appSupport));
  addTearDown(container.dispose);
  return MobileRig(
    container: container,
    servers: servers,
    router: router,
    tokens: tokens,
    clock: fakeClock,
    appSupport: appSupport,
  );
}

/// Pumps [child] (the Mobile app root by default) over a [mobileContainer]
/// at [size]: the window is [MobileSize.window] and the display behind it
/// [MobileSize.display], both at a device pixel ratio of 1, so
/// `deviceWordProvider` reads [MobileSize.deviceWord]. [textScale] sets the
/// text scale when given. Then it lets the launch work (prefs, the vault
/// open, the fake servers' answers) land.
///
/// [dismissKeyboard] ends the launch with the Today editor's text field
/// unfocused (see [unfocusTextField]): the state the app was in before WI
/// #308, where nothing but the iOS keyboard (a bottom inset above 0) showed
/// the keyboard row. Today's field takes the focus on launch, and since
/// #308 a focused field at inset 0 shows the keyboard row and hides the tab
/// bar and the nav bar Done (ruling D9), so a test of the shell around the
/// editor asks for the keyboard dismissed.
///
/// Fails at once unless the test runs under
/// `TargetPlatformVariant.only(TargetPlatform.iOS)` with `holdFontFetches()`
/// in place.
Future<MobileRig> pumpMobileApp(
  WidgetTester tester, {
  MobileSize size = MobileSize.iPhone,
  List<HostedServerFixture> servers = const [],
  List<VaultRef> recents = const [],
  VaultRef? lastVault,
  FakeClock? clock,
  AppLifecycleState lifecycle = AppLifecycleState.resumed,
  double? textScale,
  Widget? child,
  bool dismissKeyboard = false,
  List<Override> overrides = const [],
  List<ProviderObserver> observers = const [],
}) async {
  expect(
    defaultTargetPlatform,
    TargetPlatform.iOS,
    reason:
        'mobile widget tests run under '
        'variant: TargetPlatformVariant.only(TargetPlatform.iOS)',
  );
  expect(
    fontFetchesHeld,
    isTrue,
    reason: 'call holdFontFetches() at the top of main()',
  );
  final rig = (await tester.runAsync(
    () => mobileContainer(
      servers: servers,
      recents: recents,
      lastVault: lastVault,
      clock: clock,
      lifecycle: lifecycle,
      overrides: overrides,
      observers: observers,
    ),
  ))!;
  tester.view.display.devicePixelRatio = 1.0;
  tester.view.display.size = size.display;
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size.window;
  addTearDown(tester.view.reset);
  addTearDown(tester.view.display.reset);
  if (textScale != null) {
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: rig.container,
      child: child ?? const MobileApp(),
    ),
  );
  await settleMobile(tester);
  if (dismissKeyboard) await unfocusTextField(tester);
  return rig;
}

/// The text field that holds the focus loses it, as iOS closing the text
/// input connection does; a focus held by anything other than a text field
/// stays. Then the app settles.
Future<void> unfocusTextField(WidgetTester tester) async {
  final primary = FocusManager.instance.primaryFocus;
  final textFields = [
    for (final e in find.byType(EditableText).evaluate())
      (e.widget as EditableText).focusNode,
  ];
  if (primary != null && textFields.contains(primary)) primary.unfocus();
  await settleMobile(tester);
}

/// Lets real-async work (prefs, token reads, fake server answers, file
/// writes) land, then pumps frames. Never pumpAndSettle: a spinner may
/// repeat forever.
Future<void> settleMobile(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  await pumpFrames(tester);
}

void _deleteQuietly(Directory dir) {
  for (var attempt = 0; attempt < 3; attempt++) {
    try {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      return;
    } on FileSystemException {
      // A queued UiStateStore write raced the delete; try again.
    }
  }
}
