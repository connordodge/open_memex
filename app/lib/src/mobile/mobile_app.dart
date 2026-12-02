import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/mobile/unsent_journal.dart';
import '../state/mobile/unsent_retry.dart';
import '../state/settings.dart';
import '../state/vault_open_controller.dart';
import '../state/vault_open_hosted.dart';
import '../state/vault_state.dart';
import '../theme/app_theme.dart';
import 'connect/connect_flow.dart';
import 'connect/connect_link_confirm.dart';
import 'connect/first_launch.dart';
import 'connect/vault_list.dart';
import 'shell/mobile_shell.dart';

/// The Mobile app root (D1): a dark `MaterialApp` with launch routing.
///
/// - No saved server: first launch (A3.1, Key `mobile-first-launch`,
///   #252).
/// - A saved server and a hosted last vault: opens that vault through
///   `vaultOpenControllerProvider` and shows the shell ([MobileShell], Key
///   `mobile-shell`).
/// - A local last vault is never opened (Req 5).
/// - A saved server and no vault open, none being restored: that server's
///   vault list (#291).
class MobileApp extends ConsumerStatefulWidget {
  const MobileApp({super.key});

  @override
  ConsumerState<MobileApp> createState() => _MobileAppState();
}

class _MobileAppState extends ConsumerState<MobileApp> {
  @override
  void initState() {
    super.initState();
    // The open changes providers, so it starts after the first frame, never
    // during build or initState.
    WidgetsBinding.instance.addPostFrameCallback((_) => _launchOpen());
    // A5 (#254, D10): the write-ahead journal runs while the app does.
    ref.listenManual(unsentJournalProvider, (_, _) {});
    // A6 (#255, D11): the retry driver's triggers run while the app does.
    ref.listenManual(unsentRetryProvider, (_, _) {});
  }

  /// Opens the saved hosted last vault once, at launch. A last vault whose
  /// server is no longer saved, or a local one, is left closed. One whose
  /// server can't be reached opens offline (Req 46a).
  ///
  /// While it runs, `mobileVaultRestoringProvider` keeps the shell up; once
  /// it ends with no vault open, the app root shows a vault list (#291).
  Future<void> _launchOpen() async {
    if (!mounted) return;
    try {
      await _restoreLastVault();
    } finally {
      if (mounted) {
        ref.read(mobileVaultRestoringProvider.notifier).state = false;
      }
    }
  }

  Future<void> _restoreLastVault() async {
    final settings = ref.read(settingsProvider);
    final last = settings.lastVaultRef;
    if (last is! HostedVaultRef) return;
    if (!settings.savedServers.any((s) => s.id == last.serverId)) return;
    if (ref.read(currentVaultProvider) != null) return;
    final outcome = await ref.read(vaultOpenControllerProvider).openVault(last);
    if (outcome is! HostedServerUnreachable || !mounted) return;
    if (ref.read(currentVaultProvider) != null) return;
    await ref.read(hostedOfflineOpenProvider)(last);
  }

  @override
  Widget build(BuildContext context) {
    final theme = buildOmTheme();
    return MaterialApp(
      title: 'Open Memex',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      theme: theme,
      darkTheme: theme,
      navigatorKey: ref.read(mobileNavigatorKeyProvider),
      home: const _MobileRouter(),
      builder: connectLinkHostBuilder, // #253 incoming connect links
    );
  }
}

/// Launch routing: first launch with no saved server; the shell while a
/// vault is open or being restored; else the vault list of
/// [mobileListedServer], the app's first route, so it has no Back: never a
/// shell with no vault, whose chip (and so the server sheet) would be
/// missing (#291).
class _MobileRouter extends ConsumerWidget {
  const _MobileRouter();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final listed = ref.watch(settingsProvider.select(mobileListedServer));
    if (listed == null) {
      return const FirstLaunchScreen(key: Key('mobile-first-launch'));
    }
    final open = ref.watch(currentVaultProvider.select((v) => v != null));
    final restoring = ref.watch(mobileVaultRestoringProvider);
    if (open || restoring) return const MobileShell(key: Key('mobile-shell'));
    return VaultListScreen(key: ValueKey(listed.id), server: listed);
  }
}
