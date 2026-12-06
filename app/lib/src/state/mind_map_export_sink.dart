// Where an exported map goes (Spec #349 R58, TD11; WI #377): the Test Seam
// `MapExportSink`, chosen by `appPlatformProvider` (never `Platform.isIOS`).
//
// - Desktop: the system save panel (`FilePicker.saveFile`), then a
//   `dart:io` write (file_picker 8 on macOS ignores `bytes`).
// - Phone: a fresh temporary directory, the system share sheet
//   (`share_plus`, anchored on the caller's rect on iPad), then the file and
//   its directory are deleted.
//
// WI #377 red-mode skeleton: signatures and neutral stubs only.

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
  DesktopMapExportSink({FilePicker? picker});

  @override
  Future<MapExportOutcome> save(MapExportRequest request) async =>
      const MapExportCancelled();
}

/// How a share ended.
enum MapShareResult { shared, dismissed }

/// Shares the file at [path] with the system share sheet, anchored on
/// [origin] (iPad).
typedef MapShareFunction = Future<MapShareResult> Function(
  String path, {
  Rect? origin,
});

/// The phone sink: a temporary file, the share sheet, then cleanup.
class PhoneMapExportSink implements MapExportSink {
  /// [share]: `share_plus` when null. [temporaryDirectory]: path_provider's
  /// `getTemporaryDirectory` when null.
  PhoneMapExportSink({
    MapShareFunction? share,
    Future<Directory> Function()? temporaryDirectory,
  });

  @override
  Future<MapExportOutcome> save(MapExportRequest request) async =>
      const MapExportCancelled();
}

/// The app's sink: [PhoneMapExportSink] on ios, [DesktopMapExportSink] on
/// desktop. Tests override it with a fake.
final mapExportSinkProvider = Provider<MapExportSink>(
  (ref) => DesktopMapExportSink(),
);
