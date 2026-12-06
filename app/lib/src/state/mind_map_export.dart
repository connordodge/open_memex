// The export action (Spec #349 R56-R59, TD11; WI #377): compose a map's PNG
// or PDF from its saved view state and hand it to the platform's
// `MapExportSink`. Desktop calls it from the Export menu (D3-20); the phone
// from #374's map ⋯ rows (P8), with the ⋯ button's rect.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../mind_map/mind_map_export.dart';
import '../mind_map/mind_map_layout.dart';
import 'app_platform.dart';
import 'mind_map_controller.dart';
import 'mind_map_export_sink.dart';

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
String mapExportFailureText(MapExportFailed failure) {
  final head = 'Couldn’t export “${failure.fileName}”';
  final reason = failure.message.trim();
  return reason.isEmpty ? head : '$head: $reason';
}

/// The longest reason a failure shows; a longer one is dropped.
const _maxReasonLength = 80;

/// The short reason [error] gives, or empty.
String _reasonOf(Object error) {
  final reason = switch (error) {
    FileSystemException(:final osError?) when osError.message.isNotEmpty =>
      osError.message,
    FileSystemException(:final message) => message,
    PlatformException(:final message) => message ?? '',
    _ => '',
  }.trim();
  return reason.length > _maxReasonLength || reason.contains('\n')
      ? ''
      : reason;
}

/// The map notes whose export is running, per provider container.
final _exportsRunningProvider = Provider<Set<String>>((ref) => <String>{});

/// Exports map note [noteId] as [format]: composes it from the map
/// controller's document and saved view state (never the selection, the
/// edit field, Find or the viewport), with [metrics] (by default the
/// platform's: desktop or phone) and [measurer] (by default the real one)
/// at 100 % text size whatever the system text scale (pack 377: card,
/// connector and text values at 100 %), and hands the bytes to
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
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final running = container.read(_exportsRunningProvider);
  // Synchronous up to here: a second request in the same frame sees it.
  if (!running.add(noteId)) return const MapExportCancelled();
  var fileName = mindMapExportFileName('', format);
  try {
    final ms = container.read(mindMapControllerProvider(noteId));
    final doc = ms.doc;
    final viewState = ms.viewState;
    fileName = mindMapExportFileName(doc.title, format);
    final title = mindMapExportTitle(doc.title);
    final mapMetrics =
        metrics ??
        switch (container.read(appPlatformProvider)) {
          AppPlatform.ios => MindMapMetrics.phone,
          AppPlatform.desktop => MindMapMetrics.desktop,
        };
    final bytes = switch (format) {
      MapExportFormat.png => (await composeMindMapPng(
        doc: doc,
        viewState: viewState,
        metrics: mapMetrics,
        measurer: measurer,
      )).bytes,
      MapExportFormat.pdf => (await composeMindMapPdf(
        doc: doc,
        viewState: viewState,
        metrics: mapMetrics,
        measurer: measurer,
      )).bytes,
    };
    return await container
        .read(mapExportSinkProvider)
        .save(
          MapExportRequest(
            format: format,
            fileName: fileName,
            dialogTitle: 'Export “$title” as ${format.label}',
            bytes: bytes,
            origin: origin,
          ),
        );
  } catch (error) {
    return MapExportFailed(fileName, _reasonOf(error));
  } finally {
    running.remove(noteId);
  }
}
