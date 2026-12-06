// WI #355 (ruling D1, TD5): the mind map model is pure Dart. Each new file,
// and everything it imports from this package, imports nothing from
// package:flutter and nothing from dart:ui. The document model reuses the
// editor's line grammar and wikilink parse rather than forking them (D1).

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _package = 'package:open_memex_app/';

/// The import, export and part directives of the Dart file at [path].
List<String> _directives(String path) {
  final source = File(path).readAsStringSync();
  return [
    for (final line in const LineSplitter().convert(source))
      if (RegExp(r'^\s*(import|export|part)\s').hasMatch(line)) line,
  ];
}

/// The URI of [directive].
String _uri(String directive) =>
    RegExp(r'''['"]([^'"]+)['"]''').firstMatch(directive)!.group(1)!;

/// The package-local file [uri] names, seen from [from], or null for a
/// `dart:` or other package's URI.
String? _resolve(String from, String uri) {
  if (uri.startsWith('dart:')) return null;
  if (uri.startsWith(_package)) return 'lib/${uri.substring(_package.length)}';
  if (uri.startsWith('package:')) return null;
  return File(from).parent.uri.resolve(uri).toFilePath();
}

/// Every package-local file reachable from [root] (itself included), mapped
/// to its directives.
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
  test(
    'mind map model files import nothing from package flutter or dart ui',
    () {
      // `flutter test` runs with the package root (`app/`) as cwd.
      for (final (path, symbol) in [
        ('lib/src/mind_map/mind_map_document.dart', 'MindMapDocument'),
        ('lib/src/mind_map/mind_map_view_state.dart', 'MindMapViewState'),
        ('lib/src/editor/auto_added_links.dart', 'autoAddedLinksLines'),
      ]) {
        expect(File(path).readAsStringSync(), contains(symbol), reason: path);
        final closure = _closure(path);
        for (final MapEntry(key: file, value: directives) in closure.entries) {
          for (final line in directives) {
            expect(
              line,
              isNot(contains('package:flutter')),
              reason: '$file (from $path)',
            );
            expect(
              line,
              isNot(contains('dart:ui')),
              reason: '$file (from $path)',
            );
          }
        }
      }

      // D1: reuse classifyLines and the wikilink parse, and locate the footer
      // with the editor's segment split; never fork them.
      final document = [
        for (final d in _directives('lib/src/mind_map/mind_map_document.dart'))
          _uri(d),
      ];
      expect(document, contains(endsWith('editor/markdown_lines.dart')));
      expect(document, contains(endsWith('editor/markdown_inline.dart')));
      final documentFiles = _closure('lib/src/mind_map/mind_map_document.dart')
          .keys;
      expect(documentFiles, contains(endsWith('editor/segments.dart')));
      expect(
        _closure('lib/src/editor/auto_added_links.dart').keys,
        contains(endsWith('editor/segments.dart')),
      );
    },
  );
}
