// WI #356 AC 1 (ruling D2): the edit commands are pure Dart. The file, and
// everything it imports from this package, imports nothing from
// package:flutter and nothing from dart:ui. The test also runs one command,
// so the closure it checks is the code that does the work, not a stub.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_edits.dart';

import 'mind_map_edits_helpers.dart';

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
    final directives = _directives(path);
    seen[path] = directives;
    for (final d in directives) {
      final next = _resolve(path, _uri(d));
      if (next != null) todo.add(File(next).absolute.path);
    }
  }
  return seen;
}

void main() {
  test('mind map edits import nothing from package flutter or dart ui', () {
    // `flutter test` runs with the package root (`app/`) as cwd.
    const path = 'lib/src/mind_map/mind_map_edits.dart';
    expect(File(path).readAsStringSync(), contains('applyMindMapCommand'));
    final closure = _closure(path);
    expect(closure.keys, contains(endsWith('mind_map/mind_map_document.dart')));
    for (final MapEntry(key: file, value: directives) in closure.entries) {
      for (final line in directives) {
        expect(line, isNot(contains('package:flutter')), reason: file);
        expect(line, isNot(contains('dart:ui')), reason: file);
      }
    }

    // The checked closure is the one that edits bodies.
    final edit = runEdit('- a\n', const SetText([0], 'b'));
    expect(edit.body, '- b\n');
    expect(edit.changed, isTrue);
  });
}
