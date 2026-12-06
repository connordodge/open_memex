// Where an exported map goes (Spec #349 R58, TD11; WI #377): the Test Seam
// `MapExportSink`, chosen by `appPlatformProvider` (never `Platform.isIOS`).
//
// - Desktop: the system save panel (`FilePicker.saveFile`), then a
//   `dart:io` write (file_picker 8 on macOS ignores `bytes`).
// - Phone: a fresh temporary directory, the system share sheet
//   (`share_plus`, anchored on the caller's rect on iPad), then the file and
//   its directory are deleted.

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'app_platform.dart';
import 'mind_map_export.dart';

/// One file to save or share.
class MapExportRequest {
  const MapExportRequest({
    required this.format,
    required this.fileName,
    required this.dialogTitle,
    required this.bytes,
    this.origin,
  });

  final MapExportFormat format;

  /// `Trip to Lisbon.png` (`mindMapExportFileName`).
  final String fileName;

  /// The save dialog's title: `Export “Trip to Lisbon” as PNG`.
  final String dialogTitle;
  final Uint8List bytes;

  /// The share popover's anchor (iPad), in global coordinates.
  final Rect? origin;
}

/// Saves or shares an exported map.
abstract interface class MapExportSink {
  /// Saves (desktop) or shares (phone) [request]: [MapExportExported] or
  /// [MapExportCancelled]. Throws when writing or sharing fails.
  Future<MapExportOutcome> save(MapExportRequest request);
}

/// The desktop sink: the save panel, then a `dart:io` write.
class DesktopMapExportSink implements MapExportSink {
  /// [picker]: `FilePicker.platform` when null.
  DesktopMapExportSink({this.picker});

  final FilePicker? picker;

  @override
  Future<MapExportOutcome> save(MapExportRequest request) async {
    final path = await (picker ?? FilePicker.platform).saveFile(
      dialogTitle: request.dialogTitle,
      fileName: request.fileName,
      type: FileType.custom,
      allowedExtensions: [request.format.extension],
    );
    if (path == null) return const MapExportCancelled();
    // file_picker 8 on macOS ignores `bytes`: write the file here.
    await File(path).writeAsBytes(request.bytes, flush: true);
    return MapExportExported(path);
  }
}

/// How a share ended.
enum MapShareResult { shared, dismissed }

/// Shares the file at [path] with the system share sheet, anchored on
/// [origin] (iPad).
typedef MapShareFunction = Future<MapShareResult> Function(
  String path, {
  Rect? origin,
});

/// The default [MapShareFunction]: `share_plus`'s share sheet with the file.
Future<MapShareResult> shareMapFile(String path, {Rect? origin}) async {
  final result = await SharePlus.instance.share(
    ShareParams(
      files: [
        XFile(
          path,
          mimeType: p.extension(path) == '.pdf'
              ? 'application/pdf'
              : 'image/png',
        ),
      ],
      sharePositionOrigin: origin,
    ),
  );
  return result.status == ShareResultStatus.dismissed
      ? MapShareResult.dismissed
      : MapShareResult.shared;
}

/// The phone sink: a temporary file, the share sheet, then cleanup.
class PhoneMapExportSink implements MapExportSink {
  /// [share]: `share_plus` when null. [temporaryDirectory]: path_provider's
  /// `getTemporaryDirectory` when null.
  PhoneMapExportSink({
    MapShareFunction? share,
    Future<Directory> Function()? temporaryDirectory,
  }) : _share = share ?? shareMapFile,
       _temporaryDirectory = temporaryDirectory ?? getTemporaryDirectory;

  final MapShareFunction _share;
  final Future<Directory> Function() _temporaryDirectory;

  @override
  Future<MapExportOutcome> save(MapExportRequest request) async {
    final root = await _temporaryDirectory();
    // A fresh directory per export: the shared file keeps its exact name
    // and never meets another export's file.
    final dir = await root.createTemp('map_export_');
    try {
      final file = File(p.join(dir.path, request.fileName));
      await file.writeAsBytes(request.bytes, flush: true);
      final result = await _share(file.path, origin: request.origin);
      return switch (result) {
        MapShareResult.shared => const MapExportExported(),
        MapShareResult.dismissed => const MapExportCancelled(),
      };
    } finally {
      try {
        await dir.delete(recursive: true);
      } on FileSystemException {
        // Best effort: the OS clears its temporary directory anyway.
      }
    }
  }
}

/// The app's sink: [PhoneMapExportSink] on ios, [DesktopMapExportSink] on
/// desktop. Tests override it with a fake.
final mapExportSinkProvider = Provider<MapExportSink>(
  (ref) => switch (ref.watch(appPlatformProvider)) {
    AppPlatform.ios => PhoneMapExportSink(),
    AppPlatform.desktop => DesktopMapExportSink(),
  },
);
