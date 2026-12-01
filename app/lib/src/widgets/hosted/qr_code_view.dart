import 'package:flutter/widgets.dart';
import 'package:qr/qr.dart';

import '../../theme/colors.dart';

/// A QR code of [data] (pub `qr`, pure Dart, error correction M), drawn
/// [size] square (pack 251, A6.3): `surface1` modules on a radius-8 `fg0`
/// tile with the standard 4-module quiet zone. It adds no semantics; the
/// caller labels it.
class QrCodeView extends StatelessWidget {
  const QrCodeView({super.key, required this.data, this.size = 200});

  /// What the code encodes.
  final String data;

  /// The side of the square it draws.
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: OmColors.fg0,
        borderRadius: BorderRadius.circular(8),
      ),
      child: CustomPaint(painter: _QrPainter(data)),
    ),
  );
}

/// The quiet zone on each side, in modules.
const _quietModules = 4;

class _QrPainter extends CustomPainter {
  _QrPainter(this.data)
    : _image = QrImage(
        QrCode.fromData(data: data, errorCorrectLevel: QrErrorCorrectLevel.M),
      );

  final String data;
  final QrImage _image;

  @override
  void paint(Canvas canvas, Size size) {
    final n = _image.moduleCount;
    final module = size.shortestSide / (n + 2 * _quietModules);
    final origin = module * _quietModules;
    final path = Path();
    for (var row = 0; row < n; row++) {
      var col = 0;
      while (col < n) {
        if (!_image.isDark(row, col)) {
          col++;
          continue;
        }
        // One rect per run of dark modules, so no seams show inside it.
        final start = col;
        while (col < n && _image.isDark(row, col)) {
          col++;
        }
        path.addRect(
          Rect.fromLTWH(
            origin + start * module,
            origin + row * module,
            (col - start) * module,
            module,
          ),
        );
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = OmColors.surface1
        ..isAntiAlias = false,
    );
  }

  @override
  bool shouldRepaint(_QrPainter oldDelegate) => oldDelegate.data != data;
}
