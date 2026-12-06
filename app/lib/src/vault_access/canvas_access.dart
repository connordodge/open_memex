import '../db.dart';
import '../memex_cli.dart';

/// Canvases of the open vault (D13, D11 V4). Same rules as `NotesAccess`:
/// async mirrors of today's `VaultDb` canvas reads / `MemexCli` canvas
/// wrappers, today's empty values without a database, today's exceptions
/// from writes, [StateError] from a write when `VaultAccess.canWrite` is
/// false.
///
/// Frozen at merge (D13). Test doubles `extends LocalCanvasAccess` (D21).
abstract interface class CanvasAccess {
  // ---------- reads ----------

  /// `VaultDb.listCanvases`.
  Future<List<CanvasRow>> listCanvases();

  /// `VaultDb.getCanvasDetail`, or null.
  Future<CanvasDetailRow?> getCanvasDetail(String canvasId);

  // ---------- writes ----------

  /// `memex canvas new` (`MemexCli.createCanvas`).
  Future<CanvasInfo> createCanvas({required String title});

  /// `memex canvas add` (`MemexCli.addToCanvas`).
  Future<CanvasNodeInfo> addToCanvas({
    required String canvasId,
    required String noteId,
    double x = 0.0,
    double y = 0.0,
  });

  /// `memex canvas move` (`MemexCli.moveNode`).
  Future<CanvasNodeInfo> moveNode({
    required String canvasId,
    required String noteId,
    required double x,
    required double y,
    int? zOrder,
  });

  /// `memex canvas rename` (`MemexCli.renameCanvas`); hosted:
  /// `PATCH /canvases/{canvas_id}` (WI #367).
  Future<CanvasInfo> renameCanvas({
    required String canvasId,
    required String title,
    required int expectedVersion,
  });

  /// `memex canvas rm` (`MemexCli.deleteCanvas`); hosted:
  /// `DELETE /canvases/{canvas_id}?expected_version=N` (WI #367).
  Future<void> deleteCanvas({
    required String canvasId,
    required int expectedVersion,
  });

  /// `memex canvas remove` (`MemexCli.removeFromCanvas`); hosted:
  /// `DELETE /canvases/{canvas_id}/nodes/{note_id}` (WI #367).
  Future<void> removeFromCanvas({
    required String canvasId,
    required String noteId,
  });
}
