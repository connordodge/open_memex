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
/// saved (claimed from the start, so the first frame already knows), or the
/// remove-server flow's reopen. The app root keeps the shell up meanwhile
/// instead of a vault list (#291). Each flow holds its own claim and ends
/// only that one, so one flow ending never ends another's.
final mobileVaultRestoringProvider =
    NotifierProvider<MobileVaultRestoring, bool>(MobileVaultRestoring.new);

/// The claims behind [mobileVaultRestoringProvider]: true while any is held.
class MobileVaultRestoring extends Notifier<bool> {
  int _claims = 0;

  /// The launch restore's claim is still held.
  bool _launch = false;

  @override
  bool build() {
    final settings = ref.read(settingsProvider);
    final last = settings.lastVaultRef;
    _launch =
        last is HostedVaultRef &&
        settings.savedServers.any((s) => s.id == last.serverId);
    _claims = _launch ? 1 : 0;
    return _claims > 0;
  }

  /// Ends the launch restore's claim (once; nothing when it held none).
  void endLaunch() {
    if (!_launch) return;
    _launch = false;
    _release();
  }

  /// Takes a claim; the returned callback ends it (once).
  void Function() claim() {
    _claims++;
    state = true;
    var ended = false;
    return () {
      if (ended) return;
      ended = true;
      _release();
    };
  }

  void _release() {
    _claims--;
    state = _claims > 0;
  }
}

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
