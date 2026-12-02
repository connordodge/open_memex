import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/settings.dart';
import '../../state/vault_state.dart';
import 'connect_widgets.dart';
import 'manual_entry.dart';

/// The Mobile app's navigator key: `MobileApp`'s navigator, which the seams
/// that carry no BuildContext push their screens on.
final mobileNavigatorKeyProvider = Provider<GlobalKey<NavigatorState>>(
  (_) => GlobalKey<NavigatorState>(),
);

/// True while the Mobile app reopens a vault on its own, with none open
/// yet: the launch restore of a remembered hosted vault whose server is
/// saved (true from the start, so the first frame already knows), or the
/// remove-server flow's reopen. The app root keeps the shell up meanwhile
/// instead of a vault list (#291).
final mobileVaultRestoringProvider = StateProvider<bool>((ref) {
  final settings = ref.read(settingsProvider);
  final last = settings.lastVaultRef;
  return last is HostedVaultRef &&
      settings.savedServers.any((s) => s.id == last.serverId);
});

/// The saved server whose vault list the app root shows when no vault is
/// open (#291): the last vault's server, else the most recently used one
/// (the first hosted recent on a saved server), else the first saved
/// server. Null with no saved server.
SavedServer? mobileListedServer(AppSettings settings) {
  final servers = settings.savedServers;
  if (servers.isEmpty) return null;
  for (final ref in [?settings.lastVaultRef, ...settings.recentRefs]) {
    if (ref is! HostedVaultRef) continue;
    for (final s in servers) {
      if (s.id == ref.serverId) return s;
    }
  }
  return servers.first;
}

/// The mobile `hostedUpdateTokenProvider` (WI #252 AC18): pushes Enter
/// manually for the saved server, its URL filled in and the token empty.
/// An id with no saved server, or no navigator yet, does nothing.
void Function(String serverId) mobileUpdateTokenSeam(Ref ref) => (serverId) {
  final navigator = ref.read(mobileNavigatorKeyProvider).currentState;
  if (navigator == null) return;
  for (final s in ref.read(settingsProvider).savedServers) {
    if (s.id == serverId) {
      navigator.push(connectRoute<void>(ManualEntryScreen(url: s.url)));
      return;
    }
  }
};
