import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/settings.dart';
import 'connect_widgets.dart';
import 'manual_entry.dart';

/// The Mobile app's navigator key: `MobileApp`'s navigator, which the seams
/// that carry no BuildContext push their screens on.
final mobileNavigatorKeyProvider = Provider<GlobalKey<NavigatorState>>(
  (_) => GlobalKey<NavigatorState>(),
);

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
