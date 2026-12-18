// WI #375 (rulings D14b, D16): one drag implementation serves both hosts, so
// its files must not reach into the desktop host or the editor. The pure
// session imports no Flutter package; the drag layer and the pill import
// nothing from widgets/editor/, note_editor.dart, screens/, the desktop map
// view or the note host (the phone mounts them). Hygiene, not an AC.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _forbidden = [
  'widgets/editor/',
  'note_editor.dart',
  'screens/',
  'mind_map_view.dart',
  'mind_map_note_host.dart',
];

List<String> _imports(File file) => [
  for (final line in file.readAsLinesSync())
    if (line.startsWith('import ') || line.startsWith('export ')) line,
];

void main() {
  test('the pure drag session imports no Flutter package', () {
    final file = File('lib/src/mind_map/mind_map_drag.dart');
    expect(file.existsSync(), isTrue);
    expect(_imports(file).where((l) => l.contains('package:flutter')), isEmpty);
  });

  test('the drag layer and the pill import nothing from the desktop host or the editor', () {
    for (final path in [
      'lib/src/widgets/mind_map/mind_map_drag_layer.dart',
      'lib/src/widgets/mind_map/mind_map_drop_pill.dart',
    ]) {
      final file = File(path);
      if (!file.existsSync()) continue;
      for (final line in _imports(file)) {
        for (final bad in _forbidden) {
          expect(line.contains(bad), isFalse, reason: '$path: $line');
        }
      }
    }
  });
}
