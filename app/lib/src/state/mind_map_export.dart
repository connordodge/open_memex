// The export action (Spec #349 R56-R59, TD11; WI #377): compose a map's PNG
// or PDF from its saved view state and hand it to the platform's
// `MapExportSink`. Desktop calls it from the Export menu (D3-20); the phone
// from #374's map ⋯ rows (P8), with the ⋯ button's rect.
//
// WI #377 red-mode skeleton: signatures and neutral stubs only.

import 'package:flutter/widgets.dart';

import '../mind_map/mind_map_export.dart';
import '../mind_map/mind_map_layout.dart';

export '../mind_map/mind_map_export.dart' show MapExportFormat;

/// How an export ended. Each caller reports it its own way.
sealed class MapExportOutcome {
  const MapExportOutcome();

  /// Saved or shared; [path] is the written file on desktop, null on the
  /// phone (the shared temporary file is deleted).
  const factory MapExportOutcome.exported([String? path]) = MapExportExported;

  /// The person closed the save dialog or the share sheet: show nothing.
  const factory MapExportOutcome.cancelled() = MapExportCancelled;

  /// Composing, writing or sharing [fileName] failed with [message].
  const factory MapExportOutcome.failed(String fileName, String message) =
      MapExportFailed;
}

final class MapExportExported extends MapExportOutcome {
  const MapExportExported([this.path]);

  final String? path;
}

final class MapExportCancelled extends MapExportOutcome {
  const MapExportCancelled();
}

final class MapExportFailed extends MapExportOutcome {
  const MapExportFailed(this.fileName, this.message);

  /// The export file name (`Trip to Lisbon.png`).
  final String fileName;

  /// The short reason, or empty.
  final String message;
}

/// The failure text both platforms show (pack 377):
/// `Couldn’t export “<file name>”`, then `: <reason>` when there is one.
String mapExportFailureText(MapExportFailed failure) => '';

/// Exports map note [noteId] as [format]: composes it from the map
/// controller's document and saved view state (never the selection, the
/// edit field, Find or the viewport), with [metrics] (by default the
/// platform's: desktop or phone), the text scaler of [context] and
/// [measurer] (by default the real one), and hands the bytes to
/// `mapExportSinkProvider`'s sink with [origin] (the iPad share popover's
/// anchor, in global coordinates).
///
/// While an export of [noteId] runs, another request for it is ignored
/// (returns cancelled). Never throws: a compose, write or share failure is
/// [MapExportFailed].
Future<MapExportOutcome> exportMindMap(
  BuildContext context, {
  required String noteId,
  required MapExportFormat format,
  Rect? origin,
  MindMapMetrics? metrics,
  MindMapMeasurer? measurer,
}) async => const MapExportCancelled();
