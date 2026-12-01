// WI #252 (A3, ruling Q11, D4) verify round: the real MobileQrScanner adapter
// over mobile_scanner. The scan-screen tests use FakeQrScanner, which answers
// `denied` directly; this file drives the adapter itself against a fake
// mobile_scanner platform. `MobileScannerController.start` does not throw
// when camera access is declined: it records the error in its value and
// leaves the camera stopped, so the adapter must answer `denied` from that
// value, not from an exception.
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:open_memex_app/src/state/mobile/qr_scanner.dart';

import '../support/font_fetch_hold.dart';

/// A mobile_scanner platform whose `start` answers [startError] or a running
/// camera, and records what it was asked.
class _Wi252Platform extends MobileScannerPlatform {
  /// Thrown by `start` when set (what the method channel does for a declined
  /// camera: a MobileScannerException).
  MobileScannerException? startError;

  /// When set, `start` waits for it before answering.
  Completer<void>? gate;

  /// Thrown by `stop` when set.
  MobileScannerException? stopError;

  int starts = 0;
  int stops = 0;

  final _barcodes = StreamController<BarcodeCapture?>.broadcast();

  @override
  Stream<BarcodeCapture?> get barcodesStream => _barcodes.stream;

  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();

  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();

  @override
  Widget buildCameraView() => const SizedBox.expand(key: Key('wi252-camera'));

  @override
  Future<MobileScannerViewAttributes> start(StartOptions startOptions) async {
    starts++;
    await gate?.future;
    final error = startError;
    if (error != null) throw error;
    return const MobileScannerViewAttributes(
      cameraDirection: CameraFacing.back,
      currentTorchMode: TorchState.off,
      size: Size(1080, 1920),
    );
  }

  @override
  Future<void> stop() async {
    stops++;
    final error = stopError;
    if (error != null) throw error;
  }

  @override
  Future<void> updateScanWindow(Rect? window) async {}

  @override
  Future<void> dispose() async {}

  /// The camera sees a QR code holding [raw].
  void see(String raw) => _barcodes.add(
    BarcodeCapture(
      barcodes: [Barcode(rawValue: raw, format: BarcodeFormat.qrCode)],
    ),
  );
}

const _declined = MobileScannerException(
  errorCode: MobileScannerErrorCode.permissionDenied,
);

void main() {
  holdFontFetches();

  late _Wi252Platform platform;
  late MobileScannerPlatform previous;

  setUp(() {
    previous = MobileScannerPlatform.instance;
    platform = _Wi252Platform();
    MobileScannerPlatform.instance = platform;
    MobileScannerController.resetPlatformSessionOwner();
  });

  tearDown(() {
    MobileScannerPlatform.instance = previous;
    MobileScannerController.resetPlatformSessionOwner();
  });

  /// Pumps [scanner]'s preview, as the scan screen does.
  Future<void> pumpPreview(WidgetTester tester, MobileQrScanner scanner) =>
      tester.pumpWidget(
        MaterialApp(home: Builder(builder: scanner.buildPreview)),
      );

  group('AC6 MobileQrScanner camera access', () {
    testWidgets(
      'a declined camera is denied even though mobile_scanner does not throw',
      (tester) async {
        platform.startError = _declined;
        final scanner = MobileQrScanner();
        await pumpPreview(tester, scanner);

        final access = await scanner.start();

        expect(platform.starts, 1);
        expect(access, QrCameraAccess.denied);
      },
    );

    testWidgets('a camera that starts is granted', (tester) async {
      final scanner = MobileQrScanner();
      await pumpPreview(tester, scanner);

      final access = await scanner.start();

      expect(platform.starts, 1);
      expect(access, QrCameraAccess.granted);
    });

    testWidgets('a camera that fails to start for another reason is denied', (
      tester,
    ) async {
      platform.startError = const MobileScannerException(
        errorCode: MobileScannerErrorCode.genericError,
      );
      final scanner = MobileQrScanner();
      await pumpPreview(tester, scanner);

      expect(await scanner.start(), QrCameraAccess.denied);
    });

    testWidgets('a preview that never attached is denied after the wait', (
      tester,
    ) async {
      final scanner = MobileQrScanner();
      addTearDown(() async {
        await pumpPreview(tester, scanner);
        await tester.pumpWidget(const SizedBox());
      });

      final pending = scanner.start();
      await tester.pump(const Duration(seconds: 1));

      expect(await pending, QrCameraAccess.denied);
      expect(platform.starts, 0, reason: 'the camera was never asked');
    });

    testWidgets(
      'start after the preview left the tree is denied and asks nothing',
      (tester) async {
        final scanner = MobileQrScanner();
        await pumpPreview(tester, scanner);
        await tester.pumpWidget(const SizedBox());

        final access = await scanner.start();

        expect(access, QrCameraAccess.denied);
        expect(platform.starts, 0);
      },
    );

    testWidgets(
      'a preview that leaves the tree while the camera starts is denied',
      (tester) async {
        final scanner = MobileQrScanner();
        await pumpPreview(tester, scanner);

        platform.gate = Completer<void>();

        final pending = scanner.start();
        await tester.pump();
        expect(platform.starts, 1, reason: 'the camera is starting');
        await tester.pumpWidget(const SizedBox());
        platform.gate!.complete();

        expect(await pending, QrCameraAccess.denied);
      },
    );

    testWidgets('a started camera gives QR codes as raw text', (tester) async {
      final scanner = MobileQrScanner();
      await pumpPreview(tester, scanner);
      final seen = <String>[];
      final sub = scanner.detections.listen(seen.add);
      addTearDown(sub.cancel);
      await scanner.start();

      platform.see('openmemex://connect?x=1');
      await tester.pump();

      expect(seen, ['openmemex://connect?x=1']);
    });

    testWidgets('stop that the platform refuses does not throw', (
      tester,
    ) async {
      final scanner = MobileQrScanner();
      await pumpPreview(tester, scanner);
      await scanner.start();
      platform.stopError = const MobileScannerException(
        errorCode: MobileScannerErrorCode.genericError,
      );

      await scanner.stop();

      expect(platform.stops, 1);
    });

    test('qrScannerProvider makes a device camera scanner each time', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final make = container.read(qrScannerProvider);

      final a = make();
      final b = make();

      expect(a, isA<MobileQrScanner>());
      expect(identical(a, b), isFalse);
    });

    testWidgets('stop stops the camera and a stopped scanner may start again', (
      tester,
    ) async {
      final scanner = MobileQrScanner();
      await pumpPreview(tester, scanner);
      await scanner.start();

      await scanner.stop();

      expect(platform.stops, 1);
      expect(await scanner.start(), QrCameraAccess.granted);
      expect(platform.starts, 2);
    });
  });
}
