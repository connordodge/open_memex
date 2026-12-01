import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether the scanner may use the camera.
enum QrCameraAccess {
  /// The camera runs and QR codes are detected.
  granted,

  /// Camera access is off for the app (the person declined it, or it was
  /// turned off in Settings).
  denied,
}

/// The camera QR scanner seam (ruling D4) the scan screen (A3.2) uses, over
/// `mobile_scanner`. One scanner per scan screen; tests use a fake.
abstract class QrScanner {
  /// Starts the camera. [QrCameraAccess.denied] when camera access is off;
  /// nothing is detected then.
  Future<QrCameraAccess> start();

  /// The raw text of each QR code the camera detects while started.
  Stream<String> get detections;

  /// Stops the camera. The scanner may be started again.
  Future<void> stop();

  /// The live camera preview, drawn under the viewfinder.
  Widget buildPreview(BuildContext context);
}

/// Makes the [QrScanner] a scan screen uses (one per screen).
final qrScannerProvider = Provider<QrScanner Function()>(
  (ref) =>
      () => throw UnimplementedError(),
);
