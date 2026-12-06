import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../memex_cli.dart';
import 'vault_open_hosted.dart';
import 'vault_state.dart';

/// The message shown when the vault's memex is too old for mind maps (R55).
const kUpdateMemexForMindMaps = 'Update memex to use mind maps';

/// The features of the open hosted vault's server (`/api/v1/info`
/// `features`, D6): the session's latest connected probe's
/// ([hostedSessionFeaturesProvider]), so an offline open has none until a
/// probe connects. Empty for a local vault or with no vault open, and for a
/// hosted vault whose open made no session (yet).
final serverFeaturesProvider = Provider<Set<String>>((ref) {
  final vault = ref.watch(currentVaultProvider);
  if (vault is! HostedVaultRef) return const {};
  final session = ref.watch(hostedSessionProvider);
  if (session == null || session.vault != vault) return const {};
  return Set.unmodifiable(ref.watch(hostedSessionFeaturesProvider));
});

/// Whether the open vault supports mind maps (D6, TD16): true for a local
/// vault; for a hosted vault, true exactly when its server lists
/// `mind_maps`; false with no vault open.
final mindMapSupportProvider = Provider<bool>((ref) {
  return switch (ref.watch(currentVaultProvider)) {
    null => false,
    LocalVaultRef() => true,
    HostedVaultRef() => ref.watch(serverFeaturesProvider).contains('mind_maps'),
  };
});

/// An older CLI's clap refusal of `memex add --role mind-map`.
const _roleRefusal = "invalid value 'mind-map'";

/// An older CLI's clap refusal of `memex update --mind-map-json`.
const _flagRefusal = "unexpected argument '--mind-map-json'";

/// True exactly when [e] is an older local CLI's clap refusal of
/// `--role mind-map` or `--mind-map-json` (a non-C1 failure, null code).
bool isMindMapUnsupported(MemexException e) =>
    e.code == null &&
    (e.message.contains(_roleRefusal) || e.message.contains(_flagRefusal));
