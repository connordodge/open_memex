import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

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

/// Makes the [QrScanner] a scan screen uses (one per screen): a
/// [MobileQrScanner] over the device camera.
final qrScannerProvider = Provider<QrScanner Function()>(
  (ref) => MobileQrScanner.new,
);

/// The [QrScanner] over `mobile_scanner` (Apple Vision on iOS, ruling D4):
/// QR codes only, back camera. Its controller lives as long as the preview
/// [buildPreview] returns stays in the tree; once that preview is gone,
/// [start] answers [QrCameraAccess.denied] and [stop] does nothing.
class MobileQrScanner implements QrScanner {
  /// [controller] is for tests; by default a QR-only controller that the
  /// scan screen starts itself.
  MobileQrScanner({@visibleForTesting MobileScannerController? controller})
    : _controller =
          controller ??
          MobileScannerController(
            autoStart: false,
            formats: const [BarcodeFormat.qrCode],
          );

  final MobileScannerController _controller;
  bool _disposed = false;

  /// [QrCameraAccess.granted] only when the camera is running once
  /// `start` returned. `MobileScannerController.start` does not throw when
  /// camera access is declined: it records the permission error in its
  /// value and leaves the camera stopped. Any camera that did not start
  /// (access declined or off in Settings, or a camera that can't scan) is
  /// [QrCameraAccess.denied]: the screen offers Settings and Enter manually.
  @override
  Future<QrCameraAccess> start() async {
    if (_disposed) return QrCameraAccess.denied;
    try {
      await _controller.start();
    } on MobileScannerException {
      // Thrown before the camera was asked to start (the controller was
      // disposed or its preview never attached): the camera is off.
      return QrCameraAccess.denied;
    }
    if (_disposed) return QrCameraAccess.denied;
    return _controller.value.isRunning
        ? QrCameraAccess.granted
        : QrCameraAccess.denied;
  }

  @override
  Stream<String> get detections => _controller.barcodes.expand(
    (capture) => [for (final barcode in capture.barcodes) ?barcode.rawValue],
  );

  @override
  Future<void> stop() async {
    if (_disposed) return;
    try {
      await _controller.stop();
    } on MobileScannerException {
      // Already stopped or never started: nothing to stop.
    }
  }

  @override
  Widget buildPreview(BuildContext context) => _MobileQrPreview(this);

  void _dispose() {
    if (_disposed) return;
    _disposed = true;
    _controller.dispose();
  }
}

/// The live preview of a [MobileQrScanner]; disposes its controller when it
/// leaves the tree.
class _MobileQrPreview extends StatefulWidget {
  const _MobileQrPreview(this.scanner);

  final MobileQrScanner scanner;

  @override
  State<_MobileQrPreview> createState() => _MobileQrPreviewState();
}

class _MobileQrPreviewState extends State<_MobileQrPreview> {
  @override
  void dispose() {
    widget.scanner._dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      MobileScanner(controller: widget.scanner._controller);
}
