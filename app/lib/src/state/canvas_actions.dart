import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../db.dart';
import '../memex_cli.dart';
import '../vault_access/errors.dart';
import 'canvas_edit_support.dart';
import 'tabs_state.dart';
import 'vault_access_state.dart';
import 'vault_state.dart';

/// The label a C1 rename failure's message starts with
/// (`MemexException.fromC1('canvas rename', …)`), dropped before the message
/// shows under the rename field.
const _renameFailedLabel = 'canvas rename failed: ';

/// The label of a failed delete's message, dropped before it shows.
const _deleteFailedLabel = 'canvas rm failed: ';

/// Shown (inline for a rename, as a snackbar for a delete) when the vault
/// cannot be written: no access, or no CLI.
const _noCli = 'The memex CLI is not available.';

/// The snackbar for a canvas that changed or was deleted elsewhere (R84,
/// pack 370): [title] is the title the rail showed.
String canvasChangedElsewhereText(String title) =>
    'Canvas “$title” changed elsewhere. Try again.';

/// The inline rename error for a `title_conflict` on [title].
String canvasTitleConflictText(String title) =>
    'A canvas called “$title” already exists';

/// True for the failures R84 treats as a stale or missing canvas: a
/// `version_conflict` (including an older CLI's plain-text one) or a
/// `not_found`.
bool _isStale(MemexException e) =>
    e.kind == MemexErrorKind.versionConflict || e.code == 'not_found';

String _withoutLabel(String message, String label) =>
    message.startsWith(label) ? message.substring(label.length) : message;

void _snack(ScaffoldMessengerState? messenger, String text) =>
    messenger?.showSnackBar(SnackBar(content: Text(text)));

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
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (!container.read(canvasEditsSupportedProvider)) {
    _snack(messenger, kUpdateMemexForCanvasEdits);
    return null;
  }
  final access = container.read(vaultAccessProvider);
  if (access == null || !access.canWrite) return _noCli;
  final trimmed = title.trim();
  final revision = container.read(vaultRevisionProvider.notifier);
  try {
    final done = await guardVaultWrite<bool>(context, () async {
      await access.canvas.renameCanvas(
        canvasId: canvas.canvasId,
        title: trimmed,
        expectedVersion: canvas.version,
      );
      return true;
    });
    // Unreachable: guardVaultWrite already showed its snackbar.
    if (done == null) return null;
    revision.state++;
    return null;
  } on MemexException catch (e) {
    if (isCanvasEditUnsupported(e)) {
      _snack(messenger, kUpdateMemexForCanvasEdits);
      return null;
    }
    if (e.code == 'title_conflict') return canvasTitleConflictText(trimmed);
    if (_isStale(e)) {
      revision.state++;
      _snack(messenger, canvasChangedElsewhereText(canvas.title));
      return null;
    }
    return _withoutLabel(e.message, _renameFailedLabel);
  } on Exception catch (e) {
    return '$e';
  }
}

/// The sidebar's `Delete…` (Spec #349 R84, R86; D21, D23): sends
/// `access.canvas.deleteCanvas` once with [canvas]'s `version` as the
/// expected version. On success it closes every tab showing the canvas
/// (`tabsProvider.notifier.close(CanvasTab(id))`, zoomed or not) and bumps
/// `vaultRevisionProvider` once.
///
/// `version_conflict` or `not_found`: `vaultRevisionProvider` +1 and the
/// snackbar `Canvas “<title>” changed elsewhere. Try again.`; no tab closes.
/// An older hosted server: the snackbar `kUpdateMemexForCanvasEdits`
/// (nothing is sent when `canvasEditsSupportedProvider` is false). Any other
/// failure: the snackbar `Could not delete canvas: <message>`; no tab closes.
Future<void> deleteSidebarCanvas(
  ProviderContainer container,
  BuildContext context, {
  required CanvasRow canvas,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (!container.read(canvasEditsSupportedProvider)) {
    _snack(messenger, kUpdateMemexForCanvasEdits);
    return;
  }
  final access = container.read(vaultAccessProvider);
  if (access == null || !access.canWrite) {
    _snack(messenger, _noCli);
    return;
  }
  final revision = container.read(vaultRevisionProvider.notifier);
  final tabs = container.read(tabsProvider.notifier);
  try {
    final done = await guardVaultWrite<bool>(context, () async {
      await access.canvas.deleteCanvas(
        canvasId: canvas.canvasId,
        expectedVersion: canvas.version,
      );
      return true;
    });
    // Unreachable: guardVaultWrite already showed its snackbar.
    if (done == null) return;
    tabs.close(CanvasTab(canvas.canvasId));
    revision.state++;
  } on MemexException catch (e) {
    if (isCanvasEditUnsupported(e)) {
      _snack(messenger, kUpdateMemexForCanvasEdits);
      return;
    }
    if (_isStale(e)) {
      revision.state++;
      _snack(messenger, canvasChangedElsewhereText(canvas.title));
      return;
    }
    _snack(
      messenger,
      'Could not delete canvas: ${_withoutLabel(e.message, _deleteFailedLabel)}',
    );
  } on Exception catch (e) {
    _snack(messenger, 'Could not delete canvas: $e');
  }
}
