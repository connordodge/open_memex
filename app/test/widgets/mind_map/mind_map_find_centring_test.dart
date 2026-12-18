// WI #376 (C6, Spec #349 R40; fix round r1): the contract of
// MindMapFindCentring. A map host re-centres Find's current match when the
// room it centres in changes (the keyboard rose, the sheet hid) only while
// the map still shows the last centring: `holds` is false before the first
// centring, true while one runs and true while the viewport is the one it
// ended on, false once the person panned or zoomed. The centring itself is
// at once for a zero duration and eased over a longer one. Invented only.
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/mind_map_view_providers.dart';
import 'package:open_memex_app/src/widgets/mind_map/mind_map_find_bar.dart';

const _start = MindMapViewport(offset: Offset(10, 20), zoom: 0.8);
const _end = MindMapViewport(offset: Offset(110, 220), zoom: 0.8);

void main() {
  testWidgets('holds is false before the first centring', (tester) async {
    final centring = MindMapFindCentring(const TestVSync());
    addTearDown(centring.dispose);

    expect(centring.holds(_start), isFalse);
    expect(centring.holds(const MindMapViewport()), isFalse);
  });

  testWidgets('a centring of no duration moves at once and holds on its end', (
    tester,
  ) async {
    final centring = MindMapFindCentring(const TestVSync());
    addTearDown(centring.dispose);
    final seen = <MindMapViewport>[];

    centring.centre(
      from: _start,
      to: _end,
      duration: Duration.zero,
      set: seen.add,
    );

    expect(seen, [_end], reason: 'once, at once');
    expect(centring.holds(_end), isTrue);
    expect(
      centring.holds(
        const MindMapViewport(offset: Offset(111, 220), zoom: 0.8),
      ),
      isFalse,
      reason: 'panned',
    );
    expect(
      centring.holds(
        const MindMapViewport(offset: Offset(110, 220), zoom: 0.9),
      ),
      isFalse,
      reason: 'zoomed',
    );
    expect(centring.holds(_start), isFalse);
  });

  testWidgets('a centring to where the map already is moves at once', (
    tester,
  ) async {
    final centring = MindMapFindCentring(const TestVSync());
    addTearDown(centring.dispose);
    final seen = <MindMapViewport>[];

    centring.centre(
      from: _end,
      to: _end,
      duration: const Duration(milliseconds: 200),
      set: seen.add,
    );

    expect(seen, [_end]);
    expect(centring.holds(_end), isTrue);
    await tester.pump(const Duration(milliseconds: 300));
    expect(seen, [_end], reason: 'nothing runs');
  });

  testWidgets('a running centring holds whatever the viewport is', (
    tester,
  ) async {
    final centring = MindMapFindCentring(const TestVSync());
    addTearDown(centring.dispose);
    final seen = <MindMapViewport>[];

    centring.centre(
      from: _start,
      to: _end,
      duration: const Duration(milliseconds: 200),
      set: seen.add,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(seen, isNotEmpty);
    expect(seen.last.offset.dx, closeTo(60, 0.01), reason: 'eased half way');
    expect(seen.last.offset.dy, closeTo(120, 0.01));
    expect(seen.last.zoom, 0.8, reason: 'a centring never zooms');
    expect(centring.holds(seen.last), isTrue);
    expect(centring.holds(const MindMapViewport()), isTrue, reason: 'running');

    await tester.pump(const Duration(milliseconds: 200));
    expect(seen.last, _end);
    expect(centring.holds(_end), isTrue);
    expect(centring.holds(_start), isFalse, reason: 'over, and moved since');
  });

  testWidgets('a second centring replaces the first', (tester) async {
    final centring = MindMapFindCentring(const TestVSync());
    addTearDown(centring.dispose);
    const other = MindMapViewport(offset: Offset(-50, -60), zoom: 0.8);

    centring.centre(
      from: _start,
      to: _end,
      duration: Duration.zero,
      set: (_) {},
    );
    centring.centre(
      from: _end,
      to: other,
      duration: Duration.zero,
      set: (_) {},
    );

    expect(centring.holds(other), isTrue);
    expect(centring.holds(_end), isFalse);
  });
}
