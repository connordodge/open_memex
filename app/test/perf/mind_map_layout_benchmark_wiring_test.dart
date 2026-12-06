// WI #357 (Spec #349 TD9, R90): the wiring around the non-gating mind map
// layout benchmark, checked without running it (as #133's
// long_note_benchmark_wiring_test does). The benchmark lays out a 500-node
// map, then measures a one-node text change and a fold re-layout against the
// 16 ms target, and reports through `binding.reportData` assigned in a
// `finally`. It sits outside `test/`, so `flutter test` (the gate) never
// runs it.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// `flutter test` runs with the package root (`app/`) as cwd.
const _benchmark = 'integration_test/mind_map_layout_benchmark_test.dart';

String _read(String path) {
  final f = File(path);
  if (!f.existsSync()) throw TestFailure('$path does not exist');
  return f.readAsStringSync();
}

/// [source] without line comments.
String _code(String source) =>
    [for (final line in source.split('\n')) line.split('//').first].join('\n');

final _printCall = RegExp(r'(^|[^A-Za-z0-9_.$])print\(');
final _homePath = RegExp(r'/(Users|home)/[A-Za-z0-9._-]+/');

void main() {
  test('the mind map layout benchmark is wired as a non gating reportData benchmark', () {
    final src = _code(_read(_benchmark));

    // Outside test/: flutter test never lists it; nothing under test/ is it.
    expect(_benchmark.startsWith('test/'), isFalse);
    final underTest = [
      for (final e in Directory('test').listSync(recursive: true))
        if (e.path.endsWith('mind_map_layout_benchmark_test.dart')) e.path,
    ];
    expect(underTest, isEmpty);

    // The real binding, the real layout, a 500-node map, the three timings
    // and the 16 ms target.
    for (final needle in [
      'IntegrationTestWidgetsFlutterBinding.ensureInitialized',
      'layoutMindMap(',
      'MindMapMetrics.desktop',
      'MindMapMeasurer(',
      "'first_layout'",
      "'text_change'",
      "'fold_relayout'",
    ]) {
      expect(src, contains(needle), reason: needle);
    }
    expect(RegExp(r'\b500\b').hasMatch(src), isTrue, reason: '500 nodes');
    expect(RegExp(r'\b16\b').hasMatch(src), isTrue, reason: '16 ms target');

    // reportData is only ever assigned inside a finally block.
    final writes = RegExp(r'binding\.reportData\s*=[^=]')
        .allMatches(src)
        .length;
    expect(writes, greaterThanOrEqualTo(1));
    final inFinally = RegExp(
      r'finally\s*\{[^}]*?binding\.reportData\s*=[^=]',
      dotAll: true,
    ).allMatches(src).length;
    expect(inFinally, writes, reason: 'reportData assigned in finally');

    // Every debug* setter sits under a kDebugMode guard (it throws in
    // profile and release).
    final write = RegExp(r'\bdebug[A-Z]\w*\s*=[^=]');
    final lines = src.split('\n');
    for (var i = 0; i < lines.length; i++) {
      if (!write.hasMatch(lines[i])) continue;
      final near = lines.sublist(i < 3 ? 0 : i - 3, i + 1).join('\n');
      expect(near, contains('kDebugMode'), reason: '$_benchmark:${i + 1}');
    }

    // Reports only through reportData: no print, no home path.
    for (var i = 0; i < lines.length; i++) {
      expect(_printCall.hasMatch(lines[i]), isFalse, reason: lines[i]);
    }
    expect(_homePath.hasMatch(_read(_benchmark)), isFalse);

    // No CI workflow or script runs it.
    for (final root in [
      Directory('../.github/workflows'),
      Directory('../scripts'),
    ]) {
      if (!root.existsSync()) continue;
      for (final e in root.listSync(recursive: true)) {
        if (e is! File) continue;
        final String text;
        try {
          text = e.readAsStringSync();
        } on FileSystemException {
          continue;
        } on FormatException {
          continue;
        }
        expect(
          text,
          isNot(contains('mind_map_layout_benchmark')),
          reason: e.path,
        );
      }
    }
  });
}
