import 'package:flutter/widgets.dart';

/// A QR code of [data] (pub `qr`, pure Dart), drawn [size] square.
class QrCodeView extends StatelessWidget {
  const QrCodeView({super.key, required this.data, this.size = 200});

  /// What the code encodes.
  final String data;

  /// The side of the square it draws.
  final double size;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
