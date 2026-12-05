// WI #355 (Spec #349 R15, R17, TD3; ruling D4): MindMapViewState codec,
// forDocument and lookups. Pure Dart.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';

const _td3 = '''
{"layout": "balanced",
 "collapsed": [[], ["Getting there"], ["Eat & drink", "Pastéis de nata"]],
 "sides": {"Where to stay": "left"}}
''';

void _expectDefaults(MindMapViewState state, String reason) {
  expect(state.layout, MindMapLayoutStyle.balanced, reason: reason);
  expect(state.collapsed, isEmpty, reason: reason);
  expect(state.sides, isEmpty, reason: reason);
  expect(state.toJson(), isEmpty, reason: reason);
}

void main() {
  group('fromJson (R15, R17, D4)', () {
    test(
      'fromJson reads the TD3 example and null or empty as the defaults',
      () {
        final state = MindMapViewState.fromJson(jsonDecode(_td3));
        expect(state.layout, MindMapLayoutStyle.balanced);
        expect(state.collapsed, [
          <String>[],
          ['Getting there'],
          ['Eat & drink', 'Pastéis de nata'],
        ]);
        expect(state.sides, {'Where to stay': MindMapSide.left});

        _expectDefaults(MindMapViewState.fromJson(null), 'null');
        _expectDefaults(MindMapViewState.fromJson(<String, Object?>{}), '{}');
      },
    );

    test('fromJson keeps the good entries and ignores each malformed one', () {
      final state = MindMapViewState.fromJson(<String, Object?>{
        'layout': 'right',
        'collapsed': [
          ['Plan'],
          ['Plan', 3],
          'Budget',
          null,
          <Object?>[],
          ['Food', 'Cafe'],
        ],
        'sides': {'Plan': 'up', 'Food': 'right', 'Budget': 1, 'Stay': 'left'},
        'zoom': 2,
      });
      expect(state.layout, MindMapLayoutStyle.right);
      expect(state.collapsed, [
        ['Plan'],
        <String>[],
        ['Food', 'Cafe'],
      ]);
      expect(state.sides, {
        'Food': MindMapSide.right,
        'Stay': MindMapSide.left,
      });
    });

    test('fromJson of any malformed value opens with the defaults', () {
      for (final json in <Object?>[
        'text',
        3,
        true,
        <Object?>[<String>[]],
        {'layout': 'radial', 'collapsed': 'x', 'sides': <Object?>[]},
        {'layout': null, 'collapsed': null, 'sides': null},
        {3: 'right'},
      ]) {
        _expectDefaults(MindMapViewState.fromJson(json), '$json');
      }
      // A good layout survives bad siblings.
      expect(
        MindMapViewState.fromJson({'layout': 'right', 'sides': 'x'}).layout,
        MindMapLayoutStyle.right,
      );
    });
  });

  group('toJson (D4)', () {
    test('toJson writes only non-default keys', () {
      expect(const MindMapViewState().toJson(), <String, Object?>{});
      // Built from run-time values, not const.
      final layout = MindMapLayoutStyle.values.byName('balanced');
      expect(
        MindMapViewState(
          layout: layout,
          collapsed: <List<String>>[],
          sides: <String, MindMapSide>{},
        ).toJson(),
        <String, Object?>{},
      );
      expect(
        MindMapViewState(layout: MindMapLayoutStyle.values.byName('right'))
            .toJson(),
        {'layout': 'right'},
      );
      expect(
        MindMapViewState(
          collapsed: [
            <String>[],
            ['Plan', 'Hotel'],
          ],
        ).toJson(),
        {
          'collapsed': [
            <String>[],
            ['Plan', 'Hotel'],
          ],
        },
      );
      expect(
        MindMapViewState(
          sides: {'Plan': MindMapSide.left, 'Food': MindMapSide.right},
        ).toJson(),
        {
          'sides': {'Plan': 'left', 'Food': 'right'},
        },
      );
    });

    test('toJson of every field round trips through JSON text', () {
      final state = MindMapViewState(
        layout: MindMapLayoutStyle.right,
        collapsed: [
          ['Eat & drink', 'Pastéis de nata'],
        ],
        sides: {'Where to stay': MindMapSide.left},
      );
      final text = jsonEncode(state.toJson());
      expect(jsonDecode(text), {
        'layout': 'right',
        'collapsed': [
          ['Eat & drink', 'Pastéis de nata'],
        ],
        'sides': {'Where to stay': 'left'},
      });
      final back = MindMapViewState.fromJson(jsonDecode(text));
      expect(back.layout, MindMapLayoutStyle.right);
      expect(back.collapsed, state.collapsed);
      expect(back.sides, state.sides);
    });
  });

  group('forDocument (R17, D4)', () {
    const body =
        '- Getting there\n'
        '- Where to stay\n'
        '  - Hotel\n'
        '- Eat & drink\n'
        '  - Pastéis de nata\n';

    test('forDocument drops unmatched entries and orders collapsed and sides in body order', () {
      final doc = MindMapDocument.parse('Lisbon', body);
      final state = MindMapViewState.fromJson(<String, Object?>{
        'layout': 'right',
        'collapsed': [
          ['Eat & drink', 'Pastéis de nata'],
          ['Gone'],
          <String>[],
          ['Hotel'],
          ['Getting there'],
          ['Where to stay', 'Hotel'],
        ],
        'sides': {
          'Eat & drink': 'right',
          'Missing': 'left',
          'Hotel': 'left',
          'Where to stay': 'left',
        },
      }).forDocument(doc);
      expect(state.layout, MindMapLayoutStyle.right);
      expect(state.collapsed, [
        <String>[],
        ['Getting there'],
        ['Where to stay', 'Hotel'],
        ['Eat & drink', 'Pastéis de nata'],
      ]);
      expect(state.sides.keys.toList(), ['Where to stay', 'Eat & drink']);
      expect(state.sides['Where to stay'], MindMapSide.left);
      expect(state.sides['Eat & drink'], MindMapSide.right);
      final json = state.toJson();
      expect((json['sides']! as Map).keys.toList(), [
        'Where to stay',
        'Eat & drink',
      ]);
    });

    test('forDocument with nothing left matching writes the defaults', () {
      final doc = MindMapDocument.parse('Lisbon', body);
      final state = MindMapViewState(
        collapsed: [
          ['Nope'],
          ['Getting there', 'Nope'],
        ],
        sides: {'Nope': MindMapSide.left, 'Hotel': MindMapSide.right},
      ).forDocument(doc);
      expect(state.collapsed, isEmpty);
      expect(state.sides, isEmpty);
      expect(state.toJson(), <String, Object?>{});
    });

    test(
      'a path matching repeated sibling texts applies to the first match',
      () {
        final doc = MindMapDocument.parse(
          'Lisbon',
          '- A\n  - x\n- A\n  - y\n- B\n',
        );
        final state = MindMapViewState.fromJson(<String, Object?>{
          'collapsed': [
            ['A'],
          ],
          'sides': {'A': 'left'},
        }).forDocument(doc);
        final first = doc.mainBranches[0];
        final second = doc.mainBranches[1];
        expect(state.isFolded(first), isTrue);
        expect(state.isFolded(second), isFalse);
        expect(state.sideOverride(first), MindMapSide.left);
        expect(state.sideOverride(second), isNull);
        expect(state.toJson(), {
          'collapsed': [
            ['A'],
          ],
          'sides': {'A': 'left'},
        });
      },
    );
  });

  group('lookups (R15)', () {
    test('isFolded and sideOverride answer per node', () {
      final doc = MindMapDocument.parse(
        'Lisbon',
        '- Plan\n  - Hotel\n- Food\n',
      );
      final state = MindMapViewState.fromJson(<String, Object?>{
        'collapsed': [
          <String>[],
          ['Plan', 'Hotel'],
        ],
        'sides': {'Food': 'right'},
      }).forDocument(doc);
      final plan = doc.mainBranches[0];
      final hotel = plan.children.single;
      final food = doc.mainBranches[1];
      expect(state.isFolded(doc.central), isTrue);
      expect(state.isFolded(hotel), isTrue);
      expect(state.isFolded(plan), isFalse);
      expect(state.isFolded(food), isFalse);
      expect(state.sideOverride(food), MindMapSide.right);
      expect(state.sideOverride(plan), isNull);

      const none = MindMapViewState();
      expect(none.forDocument(doc).isFolded(doc.central), isFalse);
      expect(none.forDocument(doc).sideOverride(food), isNull);
    });
  });

  group('lookups before forDocument (verify)', () {
    test('isFolded and sideOverride match by text path before forDocument', () {
      final doc = MindMapDocument.parse(
        'Lisbon',
        '- Plan\n  - Hotel\n- Food\n- Plan\n  - Hotel\n',
      );
      final state = MindMapViewState.fromJson(<String, Object?>{
        'collapsed': [
          <String>[],
          ['Plan', 'Hotel'],
        ],
        'sides': {'Food': 'left', 'Hotel': 'right'},
      });
      final plan = doc.mainBranches[0];
      final food = doc.mainBranches[1];
      final secondPlan = doc.mainBranches[2];
      expect(state.isFolded(doc.central), isTrue);
      expect(state.isFolded(plan), isFalse);
      expect(state.isFolded(plan.children.single), isTrue);
      expect(state.isFolded(secondPlan.children.single), isTrue);
      expect(state.isFolded(food), isFalse);
      expect(state.sideOverride(food), MindMapSide.left);
      expect(state.sideOverride(plan), isNull);
      // Only main branches take a side: a nested Hotel does not.
      expect(state.sideOverride(plan.children.single), isNull);
    });

    test('a path that differs from the node text path in one entry does not fold it', () {
      final doc = MindMapDocument.parse(
        'Lisbon',
        '- Plan\n  - Hotel\n  - Bar\n',
      );
      final state = MindMapViewState.fromJson(<String, Object?>{
        'collapsed': [
          ['Plan', 'Hotel'],
        ],
      });
      final plan = doc.mainBranches.single;
      expect(state.isFolded(plan.children[0]), isTrue);
      expect(state.isFolded(plan.children[1]), isFalse);
      expect(state.isFolded(plan), isFalse);
    });

    test('a state built with the constructor keeps its fields and has empty defaults', () {
      const state = MindMapViewState(
        layout: MindMapLayoutStyle.right,
        collapsed: [
          ['a'],
        ],
        sides: {'a': MindMapSide.left},
      );
      expect(state.layout, MindMapLayoutStyle.right);
      expect(state.collapsed, [
        ['a'],
      ]);
      expect(state.sides, {'a': MindMapSide.left});
      const defaults = MindMapViewState();
      expect(defaults.layout, MindMapLayoutStyle.balanced);
      expect(defaults.collapsed, isEmpty);
      expect(defaults.sides, isEmpty);
    });
  });
}
