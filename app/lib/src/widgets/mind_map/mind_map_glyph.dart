// A Lucide glyph the Map view's chrome draws (WI #359): the icon font's
// glyph painted straight onto the canvas, so a control's text is only its
// words (an `Icon` is a RichText of a private-use character).

import 'package:material_ui/material_ui.dart';

/// [icon] at [size] in [color], painted with the icon's font; no text
/// widget and no semantics.
class MindMapGlyph extends StatelessWidget {
  const MindMapGlyph(this.icon, {super.key, this.size = 14, this.color});

  final IconData icon;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(
      painter: _GlyphPainter(
        icon,
        size,
        color ?? IconTheme.of(context).color ?? const Color(0xFFFFFFFF),
      ),
    ),
  );
}

class _GlyphPainter extends CustomPainter {
  _GlyphPainter(this.icon, this.size, this.color);

  final IconData icon;
  final double size;
  final Color color;

  @override
  void paint(Canvas canvas, Size box) {
    final painter = TextPainter(
      textDirection: TextDirection.ltr,
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          inherit: false,
          color: color,
          fontSize: size,
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
          height: 1,
        ),
      ),
    )..layout();
    painter.paint(
      canvas,
      Offset(
        (box.width - painter.width) / 2,
        (box.height - painter.height) / 2,
      ),
    );
    painter.dispose();
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.icon != icon || old.size != size || old.color != color;
}
