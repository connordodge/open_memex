import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../memex_cli.dart';
import 'mind_map_support.dart';
import 'vault_state.dart';

/// The snackbar shown when a canvas edit (Remove from canvas, Rename…,
/// Delete…) runs against a hosted server that predates the canvas routes
/// (R86, D23). B8 reuses it.
const kUpdateMemexForCanvasEdits = 'Update memex to rename or delete canvases';

/// Whether the open vault supports canvas edits (R86, D6, D23): true for a
/// local vault; for a hosted vault, true exactly when `serverFeaturesProvider`
/// (state/mind_map_support.dart) contains `canvas_edits`, so it follows a
/// later probe; false with no vault open.
final canvasEditsSupportedProvider = Provider<bool>((ref) {
  return switch (ref.watch(currentVaultProvider)) {
    null => false,
    LocalVaultRef() => true,
    HostedVaultRef() =>
      ref.watch(serverFeaturesProvider).contains('canvas_edits'),
  };
});

/// The message end of an older server's 405 on a canvas path (a
/// `HostedStatusException`, which has a null code).
const _http405 = 'HTTP 405';

/// True when [error] is an older server's refusal of a canvas edit route: a
/// `MemexException` with the C1 code `method_not_allowed`, or with a null code
/// and a message ending `HTTP 405`.
bool isCanvasEditUnsupported(Object error) =>
    error is MemexException &&
    (error.code == 'method_not_allowed' ||
        (error.code == null && error.message.endsWith(_http405)));
