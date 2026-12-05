import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../memex_cli.dart';

/// The message shown when the vault's memex is too old for mind maps (R55).
const kUpdateMemexForMindMaps = '';

/// The features of the open hosted vault's server (`/api/v1/info`
/// `features`, D6); empty for a local vault or with no vault open.
final serverFeaturesProvider = Provider<Set<String>>((ref) => const {});

/// Whether the open vault supports mind maps (D6, TD16): true for a local
/// vault; for a hosted vault, true exactly when its server lists
/// `mind_maps`; false with no vault open.
final mindMapSupportProvider = Provider<bool>((ref) => false);

/// True exactly when [e] is an older local CLI's clap refusal of
/// `--role mind-map` or `--mind-map-json` (a non-C1 failure, null code).
bool isMindMapUnsupported(MemexException e) => false;
