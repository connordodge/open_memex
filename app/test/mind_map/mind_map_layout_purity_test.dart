// WI #357 AC 1 (TD5, ruling D3): the layout and the drop geometry import
// nothing from package:flutter, only dart: libraries (dart:ui geometry) and
// the mind map model, transitively.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _package = 'package:open_memex_app/';

List<String> _directives(String path) => [
  for (final line in const LineSplitter().convert(
    File(path).readAsStringSync(),
  ))
    if (RegExp(r'^\s*(import|export|part)\s').hasMatch(line)) line,
];

String _uri(String directive) =>
    RegExp(r'''['"]([^'"]+)['"]''').firstMatch(directive)!.group(1)!;

String? _resolve(String from, String uri) {
  if (uri.startsWith('dart:')) return null;
  if (uri.startsWith(_package)) return 'lib/${uri.substring(_package.length)}';
  if (uri.startsWith('package:')) return null;
  return File(from).parent.uri.resolve(uri).toFilePath();
}

Map<String, List<String>> _closure(String root) {
  final seen = <String, List<String>>{};
  final todo = [File(root).absolute.path];
  while (todo.isNotEmpty) {
    final path = todo.removeLast();
    if (seen.containsKey(path)) continue;
    seen[path] = _directives(path);
    for (final d in seen[path]!) {
      final next = _resolve(path, _uri(d));
      if (next != null) todo.add(File(next).absolute.path);
    }
  }
  return seen;
}

void main() {
  test(
    'mind map layout and drop files import nothing from package flutter',
    () {
      // `flutter test` runs with the package root (`app/`) as cwd.
      for (final (path, symbol) in [
        (
          'lib/src/mind_map/mind_map_layout.dart',
          'MindMapLayout layoutMindMap(',
        ),
        ('lib/src/mind_map/mind_map_drop.dart', 'DropOutcome dropOutcomeAt('),
      ]) {
        expect(File(path).readAsStringSync(), contains(symbol), reason: path);
        final closure = _closure(path);
        // Control: the closure reaches the model.
        expect(
          closure.keys,
          contains(endsWith('mind_map/mind_map_document.dart')),
          reason: path,
        );
        for (final MapEntry(key: file, value: directives) in closure.entries) {
          for (final line in directives) {
            expect(
              _uri(line),
              isNot(startsWith('package:flutter')),
              reason: file,
            );
          }
        }
        // The file itself imports only dart: libraries and the mind map
        // model files beside it.
        for (final d in _directives(path)) {
          final uri = _uri(d);
          expect(
            uri.startsWith('dart:') ||
                RegExp(r'^mind_map_[a-z_]+\.dart$').hasMatch(uri),
            isTrue,
            reason: '$path imports $uri',
          );
        }
      }
    },
  );
}
