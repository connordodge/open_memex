// WI #355 (ruling D4): the shared view-state cases file. A1 (this app) reads
// `input` leniently and must write `lenient`; B2 (#364, Rust) validates
// `input` strictly and must answer `strict`. One contract in two languages.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';

// `flutter test` runs with the package root (`app/`) as cwd.
const _path = 'test/fixtures/mind_map/view_state_cases.json';

List<Map<String, Object?>> _cases() {
  final file =
      jsonDecode(File(_path).readAsStringSync()) as Map<String, Object?>;
  return [for (final c in file['cases']! as List) c as Map<String, Object?>];
}

void main() {
  test('toJson of fromJson equals the lenient value for every case', () {
    final cases = _cases();
    expect(cases, isNotEmpty);
    for (final c in cases) {
      expect(
        MindMapViewState.fromJson(c['input']).toJson(),
        c['lenient'],
        reason: '${c['name']}',
      );
    }
  });

  test('the cases file holds at least 12 well-formed uniquely named cases that read back to their lenient value', () {
    final file =
        jsonDecode(File(_path).readAsStringSync()) as Map<String, Object?>;
    expect(file['format'], 1);
    expect(file.keys.toSet(), {'format', 'cases'});
    final cases = _cases();
    expect(cases.length, greaterThanOrEqualTo(12));
    final names = <String>{};
    for (final c in cases) {
      expect(c.keys.toSet(), {
        'name',
        'input',
        'lenient',
        'strict',
      }, reason: '$c');
      final name = c['name'];
      expect(name, isA<String>());
      name as String;
      expect(name.trim(), isNotEmpty);
      expect(name, isNot(contains("'")), reason: name);
      expect(name, isNot(contains('"')), reason: name);
      expect(names.add(name), isTrue, reason: 'duplicate name $name');
      expect(['ok', 'invalid_argument'], contains(c['strict']), reason: name);
      expect(c['lenient'], isA<Map<String, Object?>>(), reason: name);
      // The lenient value is a fixed point: what A1 writes, A1 reads back
      // unchanged (and B2 accepts it).
      expect(
        MindMapViewState.fromJson(c['lenient']).toJson(),
        c['lenient'],
        reason: name,
      );
    }

    // The cases the WI requires are all present.
    final inputs = [for (final c in cases) c['input']];
    for (final required in <Object?>[
      <String, Object?>{},
      {'layout': 'right'},
      {'layout': 'balanced'},
      {'layout': 3},
      {
        'collapsed': [<String>[]],
      },
      {
        'layout': 'balanced',
        'collapsed': [
          <String>[],
          ['Getting there'],
          ['Eat & drink', 'Pastéis de nata'],
        ],
        'sides': {'Where to stay': 'left'},
      },
    ]) {
      expect(inputs, contains(equals(required)), reason: '$required');
    }
    bool any(bool Function(Map<String, Object?> input) test) => [
      for (final i in inputs)
        if (i is Map<String, Object?> && test(i)) i,
    ].isNotEmpty;
    expect(any((i) => i['layout'] == 'radial'), isTrue, reason: 'radial');
    expect(
      any((i) => i.containsKey('collapsed') && i['collapsed'] is! List),
      isTrue,
      reason: 'collapsed not a list',
    );
    expect(
      any(
        (i) =>
            i['collapsed'] is List &&
            (i['collapsed']! as List).any(
              (p) => p is List && p.any((t) => t is! String),
            ),
      ),
      isTrue,
      reason: 'collapsed entry with a non-string',
    );
    expect(
      any((i) => i['sides'] is Map && (i['sides']! as Map).containsValue('up')),
      isTrue,
      reason: 'sides up',
    );
    expect(
      any((i) => i.containsKey('sides') && i['sides'] is! Map),
      isTrue,
      reason: 'sides not an object',
    );
    expect(
      any(
        (i) => i.keys.any((k) => !{'layout', 'collapsed', 'sides'}.contains(k)),
      ),
      isTrue,
      reason: 'unknown key',
    );
  });
}
