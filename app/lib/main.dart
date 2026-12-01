import 'dart:io' show Platform;
import 'dart:ui' show AppExitResponse;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'src/mobile/mobile_app.dart';
import 'src/mobile/mobile_overrides.dart';
import 'src/screens/vault_picker.dart';
import 'src/screens/workspace.dart';
import 'src/state/agents_sheet/agents_menu_enablement.dart';
import 'src/state/app_exit.dart';
import 'src/state/app_platform.dart';
import 'src/state/app_support_dir.dart';
import 'src/state/app_version.dart';
import 'src/state/backup_controller.dart';
import 'src/state/find_menu_enablement.dart';
import 'src/state/hosted_identity.dart';
import 'src/state/mobile/unsent_store.dart';
import 'src/state/palette_passages.dart';
import 'src/state/picker_actions.dart';
import 'src/state/settings.dart';
import 'src/state/spelling_menu_sync.dart';
import 'src/state/vault_open_controller.dart';
import 'src/state/vault_open_hosted.dart';
import 'src/state/vault_state.dart';
import 'src/theme/app_theme.dart';
import 'src/theme/font_setup.dart';
import 'src/updater/update_controller.dart';
import 'src/updater/update_modal.dart';
import 'src/updater/update_seams.dart';
import 'src/updater/updater_menu_host.dart';
import 'src/widgets/command_palette/command_palette.dart';
import 'src/widgets/hosted/hosted_bindings.dart';
import 'src/widgets/hosted/leave_confirm_dialog.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // The shell, read once from the host (D1): the iOS and iPadOS Mobile app
  // or the macOS desktop app.
  final platform = appPlatformOf(isIOS: Platform.isIOS);
  configureFonts();
  // The saved servers' tokens live in this platform's Keychain (D2 (1)).
  final settings = await SettingsController.load(platform: platform);
  // Hosted vaults keep their UI state here (Req 35, D19).
  final appSupport = await getApplicationSupportDirectory();
  // The unsent queue loads before the first vault opens or any note loads
  // (D10 (2), Req 47).
  if (platform == AppPlatform.ios) {
    await mobileLaunchQueue(appSupport.path).restore();
  }
  // The app's own version for the picker and sidebar labels (never the
  // build number), and the build number for the update decision's
  // tie-break (D16).
  final info = await PackageInfo.fromPlatform();
  runApp(
    ProviderScope(
      overrides: [
        appPlatformProvider.overrideWithValue(platform),
        settingsProvider.overrideWith((_) => settings),
        appSupportDirProvider.overrideWithValue(appSupport.path),
        appVersionProvider.overrideWithValue(info.version),
        appBuildNumberProvider.overrideWithValue(info.buildNumber),
        if (platform == AppPlatform.ios)
          ...mobileRootOverrides
        else
          ...appRootOverrides,
      ],
      // AppRoot shows the Mobile app root on ios and never builds this.
      // ignore: prefer_const_constructors
      child: AppRoot(child: const OpenMemexApp()),
    ),
  );
}

/// The app's navigator key: [OpenMemexApp]'s navigator, and the context
/// the seams that carry no BuildContext show their dialogs over.
final appNavigatorKeyProvider = Provider<GlobalKey<NavigatorState>>(
  (_) => GlobalKey<NavigatorState>(),
);

/// The overrides the app root adds to its [ProviderScope]: the widget-layer
/// wiring of state seams, kept here so state/ imports no widget.
///
/// - `leaveVaultGuardProvider` becomes the switch confirm (#103): with no
///   unsent hosted text (read when the switch is asked for) it allows at
///   once; otherwise it shows the leave confirm and allows only on "switch
///   anyway".
/// - `pickerActionsProvider` becomes [AppPickerActions] (#105): the connect
///   and edit-server dialogs, the open and create on a server dialogs and
///   the set-up sheet.
/// - `updateTokenSeamProvider` (a failed open's "update token") and
///   `hostedUpdateTokenProvider` (the banner's) open the edit-server dialog
///   for that server over the app's navigator.
final List<Override> appRootOverrides = [
  leaveVaultGuardProvider.overrideWith(
    (ref) =>
        (context) => confirmLeave(context, LeaveAction.switchVault, ref.read),
  ),
  pickerActionsProvider.overrideWithValue(const AppPickerActions()),
  updateTokenSeamProvider.overrideWith(_editServerSeam),
  hostedUpdateTokenProvider.overrideWith(_editServerSeam),
  ...palettePassagesOverrides,
  ...paletteShellOverrides,
];

/// The root `runApp` shows (D1): the Mobile app root (`MobileApp`) when
/// `appPlatformProvider` is ios, else [child], the desktop app
/// ([OpenMemexApp], with its window, exit, updater, menu and backups hosts),
/// which is then never built on ios.
///
/// `main()` passes `child: AppRoot(child: const OpenMemexApp())`:
/// test/state/app_version_test.dart pins the text
/// `child: const OpenMemexApp()` in main() (hence an
/// `// ignore: prefer_const_constructors` on that line).
class AppRoot extends ConsumerWidget {
  const AppRoot({super.key, required this.child});

  /// The desktop app.
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      switch (ref.watch(appPlatformProvider)) {
        AppPlatform.ios => const MobileApp(),
        AppPlatform.desktop => child,
      };
}

/// An update-token seam: the picker actions' edit-server dialog for the
/// server, over the app's navigator.
void Function(String serverId) _editServerSeam(Ref ref) =>
    (serverId) => editServerFromAnywhere(
      ref.read(appNavigatorKeyProvider),
      ref.read(pickerActionsProvider),
      serverId,
    );

class OpenMemexApp extends ConsumerStatefulWidget {
  const OpenMemexApp({super.key});

  @override
  ConsumerState<OpenMemexApp> createState() => _OpenMemexAppState();
}

// Launch reopen lives in the vault picker (#92): no vault is open at launch,
// so the picker shows and reopens the last vault through `memex vault check`.
class _OpenMemexAppState extends ConsumerState<OpenMemexApp> {
  late final _navigatorKey = ref.read(appNavigatorKeyProvider);

  /// The app-exit seam, attached once for the app's life (vault switches
  /// keep it) and detached on unmount.
  late final AppExitHost _exitHost;

  /// A window close was allowed. The app then terminates, and the quit that
  /// follows once the window is gone must not ask again.
  bool _closeAllowed = false;

  /// Open Memex ▸ Check for Updates…, attached once for the app's life so it
  /// works from the vault picker and from an open vault (req 13).
  late final UpdaterMenuHost _updaterMenu;

  @override
  void initState() {
    super.initState();
    _exitHost = ref.read(appExitHostProvider)
      ..attach(onWindowClose: _onWindowClose, onQuit: _onQuit);
    _updaterMenu = UpdaterMenuHost(navigatorKey: _navigatorKey, read: ref.read)
      ..attach();
    // The launch sequence runs after the first frame, once the navigator
    // the modal opens over exists (D8).
    WidgetsBinding.instance.addPostFrameCallback((_) => _launchUpdater());
    // The native window title follows the open vault (L21).
    ref.listenManual<String>(
      windowTitleTextProvider,
      (_, title) => ref.read(windowTitleProvider).setTitle(title),
      fireImmediately: true,
    );
    ref.read(spellingMenuSyncProvider); // Spelling menu and tags (#392, D24).
    ref.read(agentsMenuEnablementProvider); // Window ▸ Agents… (#408, D24).
    ref.read(findMenuEnablementProvider); // Edit ▸ Find (#81, D13).
    // Desktop backups of every vault, from launch on, the picker included
    // (#212, D16).
    ref.read(backupsControllerProvider);
  }

  @override
  void dispose() {
    _updaterMenu.detach();
    _exitHost.detach();
    super.dispose();
  }

  /// Runs the update controller's launch sequence once and opens the update
  /// modal only when it asks to (D8). With updates disabled it touches no
  /// updater port (D7).
  Future<void> _launchUpdater() async {
    if (!mounted) return;
    final open = await ref.read(updateControllerProvider.notifier).launch();
    if (!open || !mounted) return;
    final navigator = _navigatorKey.currentContext;
    if (navigator == null || !navigator.mounted) return;
    await openUpdateModal(navigator, ref.read);
  }

  Future<bool> _onWindowClose() async {
    final allowed = await confirmLeave(
      _navigatorKey.currentContext!,
      LeaveAction.close,
      ref.read,
    );
    if (allowed) _closeAllowed = true;
    return allowed;
  }

  /// A quit asks the leave confirm, unless a window close was allowed or a
  /// relaunch already confirmed the exit (D3, req 23).
  Future<AppExitResponse> _onQuit() async {
    if (_closeAllowed || ref.read(appExitConfirmationProvider).confirmed) {
      return AppExitResponse.exit;
    }
    final allowed = await confirmLeave(
      _navigatorKey.currentContext!,
      LeaveAction.quit,
      ref.read,
    );
    return allowed ? AppExitResponse.exit : AppExitResponse.cancel;
  }

  @override
  Widget build(BuildContext context) {
    final theme = buildOmTheme();
    return MaterialApp(
      navigatorKey: _navigatorKey,
      navigatorObservers: [ref.read(findMenuModalObserverProvider)],
      title: 'Open Memex',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      theme: theme,
      darkTheme: theme,
      home: const _Router(),
    );
  }
}

class _Router extends ConsumerWidget {
  const _Router();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(currentVaultProvider);
    if (current == null) {
      return const VaultPickerScreen();
    }
    return const Workspace();
  }
}
