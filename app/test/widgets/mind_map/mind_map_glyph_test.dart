// WI #359 follow-up (pre-release mutation batch, Spec #349): the Map view's
// glyph repaints whenever its icon, size or colour changes, and only then.
// Invented note text only.
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_memex_app/src/widgets/mind_map/mind_map_glyph.dart';

/// The painter the shown glyph hands its CustomPaint.
CustomPainter _painter(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(
    find.descendant(
      of: find.byType(MindMapGlyph),
      matching: find.byType(CustomPaint),
    ),
  );
  return paint.painter!;
}

Future<CustomPainter> _pump(
  WidgetTester tester, {
  required IconData icon,
  required double size,
  required Color color,
}) async {
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: MindMapGlyph(icon, size: size, color: color),
    ),
  );
  return _painter(tester);
}

void main() {
  const red = Color(0xFFCC3333);
  const blue = Color(0xFF3333CC);

  testWidgets(
    'the glyph painter repaints for a new icon a new size or a new colour and not for the same three',
    (tester) async {
      final base = await _pump(
        tester,
        icon: LucideIcons.plus,
        size: 14,
        color: red,
      );

      final same = await _pump(
        tester,
        icon: LucideIcons.plus,
        size: 14,
        color: red,
      );
      expect(identical(same, base), isFalse, reason: 'a fresh painter');
      expect(same.shouldRepaint(base), isFalse, reason: 'nothing changed');

      final otherIcon = await _pump(
        tester,
        icon: LucideIcons.minus,
        size: 14,
        color: red,
      );
      expect(otherIcon.shouldRepaint(same), isTrue, reason: 'icon');
      expect(same.shouldRepaint(otherIcon), isTrue, reason: 'icon back');

      final otherSize = await _pump(
        tester,
        icon: LucideIcons.plus,
        size: 16,
        color: red,
      );
      expect(otherSize.shouldRepaint(same), isTrue, reason: 'size');
      expect(same.shouldRepaint(otherSize), isTrue, reason: 'size back');

      final otherColor = await _pump(
        tester,
        icon: LucideIcons.plus,
        size: 14,
        color: blue,
      );
      expect(otherColor.shouldRepaint(same), isTrue, reason: 'colour');
      expect(same.shouldRepaint(otherColor), isTrue, reason: 'colour back');
    },
  );
}
