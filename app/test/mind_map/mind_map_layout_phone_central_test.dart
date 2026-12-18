// WI #373 (C3, Spec #349 R19; pack 373 P6): the empty central card of a new
// map. On desktop it is the new-map card, 184.8 wide (D3-01); on the phone its
// padding is 4 narrower each side, so 180.8 (board P6); a typed title widens
// it past that by its text and padding, and a non-empty central node is text
// plus padding with no minimum. Invented
// note text only.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';
import 'package:open_memex_app/src/mind_map/mind_map_layout.dart';

import 'mind_map_layout_fixtures.dart';

double _centralWidth(String title, MindMapMetrics metrics) {
  final doc = MindMapDocument.parse(title, '');
  return layoutWith(doc, metrics: metrics).nodes['c']!.rect.width;
}

void main() {
  test(
    'an empty central card is 184.8 wide on desktop and 180.8 on the phone',
    () {
      expect(_centralWidth('', MindMapMetrics.desktop), closeTo(184.8, 0.001));
      expect(_centralWidth('', MindMapMetrics.phone), closeTo(180.8, 0.001));
      expect(
        _centralWidth('   ', MindMapMetrics.phone),
        closeTo(180.8, 0.001),
        reason: 'blank is empty',
      );
    },
  );

  test('a one character title is its text plus padding with no minimum', () {
    // FakeMeasure: 7 per character, at least 10.
    final phone = MindMapMetrics.phone.central.padX;
    expect(
      _centralWidth('x', MindMapMetrics.phone),
      closeTo(10 + 2 * phone, 0.001),
      reason: 'a title is text plus padding, no minimum',
    );
  });

  test('a long typed title makes the card its text plus 2 x padding', () {
    const title = 'A long central title for the map';
    final phone = MindMapMetrics.phone.central.padX;
    expect(
      _centralWidth(title, MindMapMetrics.phone),
      closeTo(7.0 * title.length + 2 * phone, 0.001),
    );
    expect(
      _centralWidth(title, MindMapMetrics.desktop),
      closeTo(
        7.0 * title.length + 2 * MindMapMetrics.desktop.central.padX,
        0.001,
      ),
    );
  });
}
