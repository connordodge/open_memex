import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../db.dart';

/// The sidebar's `Rename…` (Spec #349 R84, R86; D21, D23): renames [canvas]
/// to [title] trimmed, sending `access.canvas.renameCanvas` once with
/// [canvas]'s `version` as the expected version.
///
/// Resolves the inline error to show under the rename field (the dialog
/// stays open with its text), or null when the dialog should close:
/// - success: `vaultRevisionProvider` +1, null;
/// - `title_conflict`: `A canvas called “<title>” already exists`, nothing
///   refreshed;
/// - any other failure with a message: that message without its
///   `canvas rename failed: ` label, nothing refreshed;
/// - `version_conflict` or `not_found`: `vaultRevisionProvider` +1, the
///   snackbar `Canvas “<old title>” changed elsewhere. Try again.`, null;
/// - an older hosted server (`canvasEditsSupportedProvider` false: nothing
///   is sent; or a failure `isCanvasEditUnsupported` accepts): the snackbar
///   `kUpdateMemexForCanvasEdits`, null.
///
/// [context] is the host's context (the rail's), whose ScaffoldMessenger
/// shows the snackbars; it is not the dialog's. Takes a [ProviderContainer]
/// because the dialog is gone by the time a snackbar shows.
Future<String?> renameSidebarCanvas(
  ProviderContainer container,
  BuildContext context, {
  required CanvasRow canvas,
  required String title,
}) async => null;

/// The sidebar's `Delete…` (Spec #349 R84, R86; D21, D23): sends
/// `access.canvas.deleteCanvas` once with [canvas]'s `version` as the
/// expected version. On success it closes every tab showing the canvas
/// (`tabsProvider.notifier.close(CanvasTab(id))`, zoomed or not) and bumps
/// `vaultRevisionProvider` once.
///
/// `version_conflict` or `not_found`: `vaultRevisionProvider` +1 and the
/// snackbar `Canvas “<title>” changed elsewhere. Try again.`; no tab closes.
/// An older hosted server: the snackbar `kUpdateMemexForCanvasEdits`
/// (nothing is sent when `canvasEditsSupportedProvider` is false).
Future<void> deleteSidebarCanvas(
  ProviderContainer container,
  BuildContext context, {
  required CanvasRow canvas,
}) async {}
