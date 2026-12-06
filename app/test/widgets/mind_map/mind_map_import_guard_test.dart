// WI #359 (A5, ruling D14b): the phone view (C2) reuses the node labels, the
// conflict banner, the reveal helper and the viewport provider, so none of
// them may reach the desktop view, the note editor or the note menu, directly
// or through another file they import.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Files the shared files must stay out of the import closure of.
const _desktopFiles = <String>{
  'lib/src/widgets/mind_map/mind_map_view.dart',
  'lib/src/widgets/note_editor.dart',
  'lib/src/widgets/editor/note_menu.dart',
};

/// The files that must stay importable without the desktop widgets.
const _sharedFiles = <String>[
  'lib/src/mind_map/mind_map_semantics.dart',
  'lib/src/widgets/mind_map/mind_map_conflict_banner.dart',
  'lib/src/widgets/mind_map/mind_map_reveal.dart',
  'lib/src/state/mind_map_view_providers.dart',
];

final _importLine = RegExp(
  r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''',
  multiLine: true,
);

/// The `lib/` files [path] imports or exports, as paths relative to `app/`.
List<String> _importsOf(String path) {
  final root = Directory.current.uri;
  final out = <String>[];
  for (final m in _importLine.allMatches(File(path).readAsStringSync())) {
    final target = m.group(1)!;
    if (target.startsWith('dart:')) continue;
    if (target.startsWith('package:open_memex_app/')) {
      out.add('lib/${target.substring('package:open_memex_app/'.length)}');
    } else if (!target.startsWith('package:')) {
      final resolved = root.resolve(path).resolve(target);
      out.add(resolved.path.substring(root.path.length));
    }
  }
  return out;
}

/// Every file reachable from [start] through imports, with the file that
/// first reached it.
Map<String, String> _closure(String start) {
  final seen = <String, String>{start: start};
  final queue = <String>[start];
  while (queue.isNotEmpty) {
    final next = queue.removeLast();
    for (final dep in _importsOf(next)) {
      if (seen.containsKey(dep) || !File(dep).existsSync()) continue;
      seen[dep] = next;
      queue.add(dep);
    }
  }
  return seen;
}

void main() {
  test('mind map semantics banner reveal and viewport files import no desktop widgets', () {
    for (final f in [..._sharedFiles, ..._desktopFiles]) {
      expect(File(f).existsSync(), isTrue, reason: '$f must exist');
    }
    for (final shared in _sharedFiles) {
      final reached = _closure(shared);
      for (final desktop in _desktopFiles) {
        expect(
          reached.containsKey(desktop),
          isFalse,
          reason: '$shared reaches $desktop, imported by ${reached[desktop]}',
        );
      }
    }
  });
}
