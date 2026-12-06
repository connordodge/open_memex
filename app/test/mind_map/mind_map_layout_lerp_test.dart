// WI #357 (Spec #349 R37; pack 357 "Animation config"): lerpLayout matches
// nodes by index path for A5's and C2's reflow. A node only in b grows from
// its parent's outer-edge midpoint and fades in; a node only in a is dropped
// once t > 0.

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';
import 'package:open_memex_app/src/mind_map/mind_map_layout.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';

import 'mind_map_layout_fixtures.dart';

const _right = MindMapViewState(layout: MindMapLayoutStyle.right);

void _expectRect(Rect actual, Rect expected, String why) {
  expect(actual.left, closeTo(expected.left, 0.01), reason: why);
  expect(actual.top, closeTo(expected.top, 0.01), reason: why);
  expect(actual.right, closeTo(expected.right, 0.01), reason: why);
  expect(actual.bottom, closeTo(expected.bottom, 0.01), reason: why);
}

void main() {
  test('lerpLayout gives a at 0 and b at 1 and a moved node at the midpoint at 0.5', () {
    // Keys: a = c 0 1 1.0, b = c 0 0.0 1 2.
    final docA = MindMapDocument.parse(
      'Reflow',
      '- Alpha\n- Bravo\n  - b one\n',
    );
    final docB = MindMapDocument.parse(
      'Reflow',
      '- Alpha\n  - a one\n- Bravo\n- Charlie\n',
    );
    final a = layoutWith(docA, viewState: _right);
    final b = layoutWith(docB, viewState: _right);
    expect(a.nodes.keys, ['c', '0', '1', '1.0']);
    expect(b.nodes.keys, ['c', '0', '0.0', '1', '2']);

    final at0 = lerpLayout(a, b, 0);
    expect(at0.nodes.keys, a.nodes.keys);
    for (final key in a.nodes.keys) {
      expect(at0.nodes[key]!.rect, a.nodes[key]!.rect, reason: key);
      expect(at0.nodes[key]!.opacity, 1);
    }
    final at1 = lerpLayout(a, b, 1);
    expect(at1.nodes.keys, b.nodes.keys);
    for (final key in b.nodes.keys) {
      expect(at1.nodes[key]!.rect, b.nodes[key]!.rect, reason: key);
      expect(at1.nodes[key]!.opacity, 1);
    }
    expect(at1.bounds, b.bounds);

    // Bravo moves (a third main branch re-centres the block).
    final bravoA = a.nodes['1']!.rect;
    final bravoB = b.nodes['1']!.rect;
    expect((bravoA.top - bravoB.top).abs(), greaterThan(5));
    final half = lerpLayout(a, b, 0.5);
    _expectRect(
      half.nodes['1']!.rect,
      Rect.lerp(bravoA, bravoB, 0.5)!,
      'Bravo',
    );
    expect(half.nodes['1']!.opacity, 1);

    // Only in a: dropped once t > 0.
    expect(half.nodes.containsKey('1.0'), isFalse);
    expect(lerpLayout(a, b, 0.01).nodes.containsKey('1.0'), isFalse);
  });

  test(
    'a node only in b grows from its parent outer edge midpoint and fades in',
    () {
      final docA = MindMapDocument.parse('Reflow', '- Alpha\n- Bravo\n');
      final docB = MindMapDocument.parse(
        'Reflow',
        '- Alpha\n  - a one\n- Bravo\n',
      );
      final a = layoutWith(docA, viewState: _right);
      final b = layoutWith(docB, viewState: _right);
      expect(b.nodes.keys, ['c', '0', '0.0', '1']);
      final grown = b.nodes['0.0']!.rect;

      final early = lerpLayout(a, b, 0.001);
      final parent = early.nodes['0']!.rect;
      final start = early.nodes['0.0']!;
      expect(start.rect.center.dx, closeTo(parent.right, 0.5));
      expect(start.rect.center.dy, closeTo(parent.center.dy, 0.5));
      expect(start.rect.width, lessThan(1));
      expect(start.opacity, closeTo(0.001, 0.01));

      final half = lerpLayout(a, b, 0.5);
      final mid = half.nodes['0.0']!;
      expect(mid.opacity, closeTo(0.5, 0.01));
      expect(mid.rect.width, closeTo(grown.width / 2, 0.01));
      expect(mid.node.text, 'a one');
      expect(half.nodes['0']!.opacity, 1);
    },
  );

  test('lerpLayout interpolates a moved node connector and a new node connector starts at its parent', () {
    final docA = MindMapDocument.parse('Reflow', '- Alpha\n- Bravo\n');
    final docB = MindMapDocument.parse(
      'Reflow',
      '- Alpha\n  - a one\n- Bravo\n- Charlie\n',
    );
    final a = layoutWith(docA, viewState: _right);
    final b = layoutWith(docB, viewState: _right);
    final connA = a.nodes['1']!.connector;
    final connB = b.nodes['1']!.connector;
    expect(connA, hasLength(4));
    expect(connB, hasLength(4));
    expect(connA, isNot(connB));
    final half = lerpLayout(a, b, 0.5).nodes['1']!.connector;
    expect(half, hasLength(4));
    for (var i = 0; i < 4; i++) {
      expect(half[i].dx, closeTo((connA[i].dx + connB[i].dx) / 2, 0.01));
      expect(half[i].dy, closeTo((connA[i].dy + connB[i].dy) / 2, 0.01));
    }
    // A new node's connector collapses onto its parent's outer edge at t ~ 0.
    final early = lerpLayout(a, b, 0.001);
    final parent = early.nodes['0']!.rect;
    for (final p in early.nodes['0.0']!.connector) {
      expect(p.dx, closeTo(parent.right, 0.5));
      expect(p.dy, closeTo(parent.center.dy, 0.5));
    }
    // A new main branch (no parent card but the centre) grows from the centre.
    final charlie = lerpLayout(a, b, 0.001).nodes['2']!;
    final centre = early.nodes['c']!.rect;
    expect(charlie.rect.center.dx, closeTo(centre.right, 0.5));
    expect(charlie.opacity, closeTo(0.001, 0.01));
  });
}
