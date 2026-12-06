import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The snackbar shown when a canvas edit (Remove from canvas, Rename…,
/// Delete…) runs against a hosted server that predates the canvas routes
/// (R86, D23). B8 reuses it.
const kUpdateMemexForCanvasEdits = 'Update memex to rename or delete canvases';

/// Whether the open vault supports canvas edits (R86, D6, D23): true for a
/// local vault; for a hosted vault, true exactly when `serverFeaturesProvider`
/// (state/mind_map_support.dart) contains `canvas_edits`.
// WI #369 skeleton: stub, no behaviour yet.
final canvasEditsSupportedProvider = Provider<bool>((ref) => false);

/// True when [error] is an older server's refusal of a canvas edit route: a
/// `MemexException` with the C1 code `method_not_allowed`, or with a null code
/// and a message ending `HTTP 405`.
// WI #369 skeleton: stub, no behaviour yet.
bool isCanvasEditUnsupported(Object error) => false;
