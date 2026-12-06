// WI #368 (B6, Spec #349 R87, R88, TD12): two canvas fixes in canvas_view.dart.
// - Per-note move persist timers: a drag end of note N restarts only N's
//   timer, so dragging B inside A's debounce no longer cancels A's save.
// - The edge inspector edits only the selected link: when the selected id is
//   not in the detail it builds no inspector (no fallback to the first edge)
//   and clears the selection after the frame.
// The view is pumped bare through the #89 canvas harness and doubles.
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:open_memex_app/src/db.dart';
import 'package:open_memex_app/src/memex_cli.dart';
import 'package:open_memex_app/src/state/canvas_state.dart';
import 'package:open_memex_app/src/state/vault_state.dart';
import 'package:open_memex_app/src/widgets/canvas_view.dart';

import '../support/canvas_robot.dart';
import '../support/canvas_seeds.dart';
import '../support/font_fetch_hold.dart';

const _vault = LocalVaultRef('/tmp/om-368-vault');
const _id = 'cv-368-board';

/// Second link on the board: Beta -> Gamma (`extends`, label `builds on`).
const _e2 = 'l-368-bg';

/// A link id that is never in any detail.
const _ghost = 'l-368-ghost';

final _inspector = find.byKey(const Key('edge-inspector'));

/// Alpha (10, 20), Beta (300, 40) and Gamma (100, 300), with [edges].
CanvasDetailRow _wi368Detail(List<CanvasEdgeRow> edges) => wi89Detail(
  _id,
  nodes: [
    wi89Node(C89.alpha, 'Alpha', 10, 20),
    wi89Node(C89.beta, 'Beta', 300, 40, zOrder: 1),
    wi89Node(C89.gamma, 'Gamma', 100, 300, zOrder: 2),
  ],
  edges: edges,
);

CanvasEdgeRow _wi368E1() =>
    wi89Edge(C89.link, C89.alpha, C89.beta, label: 'ties');

CanvasEdgeRow _wi368E2() =>
    wi89Edge(_e2, C89.beta, C89.gamma, kind: 'extends', label: 'builds on');

/// A canvas domain that fails `moveNode` (after recording it) for
/// [failNoteId] only, and holds every move on a gate while [holdMoves].
class _Wi368Canvas extends Wi89Canvas {
  _Wi368Canvas({super.details});

  String? failNoteId;
  Object failure = Exception('disk full');

  bool holdMoves = false;
  final heldMoves = <Completer<void>>[];

  @override
  Future<CanvasNodeInfo> moveNode({
    required String canvasId,
    required String noteId,
    required double x,
    required double y,
    int? zOrder,
  }) async {
    final result = await super.moveNode(
      canvasId: canvasId,
      noteId: noteId,
      x: x,
      y: y,
      zOrder: zOrder,
    );
    if (holdMoves) {
      final gate = Completer<void>();
      heldMoves.add(gate);
      await gate.future;
    }
    if (noteId == failNoteId) throw failure;
    return result;
  }
}

Future<CanvasHarness> _wi368Pump(WidgetTester tester, _Wi368Canvas canvas) =>
    CanvasHarness.pump(tester, _id, canvases: {_vault: canvas});

/// Lets a fired timer's async write land and the refresh it triggers build.
Future<void> _wi368Land(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  await tester.pump();
}

/// Replaces the served detail with [edges] and bumps the revision, so the
/// view refetches; pumps until the new detail is built and its post-frame
/// callbacks have run.
Future<void> _wi368Refresh(
  WidgetTester tester,
  CanvasHarness h,
  List<CanvasEdgeRow> edges,
) async {
  h.canvas.details[_id] = _wi368Detail(edges);
  h.container.read(vaultRevisionProvider.notifier).state++;
  await tester.pump();
  await tester.pump();
  await tester.pump();
}

String? _wi368Selected(CanvasHarness h) =>
    h.container.read(canvasSelectionProvider(_id)).selectedEdgeId;

/// A CanvasView that [shown] removes from the tree, as closing its tab does.
Future<({ProviderContainer container, ValueNotifier<bool> shown})>
_wi368PumpClosable(WidgetTester tester, _Wi368Canvas canvas) async {
  tester.view.physicalSize = const Size(800, 600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final shown = ValueNotifier<bool>(true);
  addTearDown(shown.dispose);
  final container = ProviderContainer(
    overrides: [
      canvasAnimationConfigProvider.overrideWithValue(
        const CanvasAnimationConfig(
          zoomDuration: Duration.zero,
          persistDebounce: wi89Debounce,
        ),
      ),
      ...wi89DoubleOverrides(
        canvases: {_vault: canvas},
        notes: {_vault: Wi89Notes()},
        first: _vault,
      ),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: shown,
            builder: (_, on, _) =>
                on ? const CanvasView(canvasId: _id) : const SizedBox(),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return (container: container, shown: shown);
}

void main() {
  holdFontFetches();

  group('per-note move timers', () {
    testWidgets(
      'moving two nodes within one debounce persists both at their released positions',
      (tester) async {
        final h = await _wi368Pump(
          tester,
          _Wi368Canvas(details: {_id: _wi368Detail([])}),
        );
        final robot = CanvasRobot(tester, _id);

        await robot.dragNode(C89.alpha, const Offset(100, 80));
        final a = robot.nodePosition(C89.alpha);
        await tester.pump(const Duration(milliseconds: 50));
        await robot.dragNode(C89.beta, const Offset(60, 120));
        final b = robot.nodePosition(C89.beta);
        expect(a, isNot(const Offset(10, 20)));
        expect(b, isNot(const Offset(300, 40)));

        await tester.pump(wi89Debounce);
        await _wi368Land(tester);
        await tester.pump(wi89Debounce);
        await _wi368Land(tester);

        final moves = h.canvas.moves;
        expect(moves, hasLength(2));
        final byNote = {for (final m in moves) m.noteId: m};
        expect(byNote.keys.toSet(), {C89.alpha, C89.beta});
        expect(byNote[C89.alpha]!.x, closeTo(a.dx, 0.01));
        expect(byNote[C89.alpha]!.y, closeTo(a.dy, 0.01));
        expect(byNote[C89.beta]!.x, closeTo(b.dx, 0.01));
        expect(byNote[C89.beta]!.y, closeTo(b.dy, 0.01));
        for (final m in moves) {
          expect(m.canvasId, _id);
          expect(m.zOrder, isNull);
        }
      },
    );

    testWidgets('a second node release does not delay the first node persist', (
      tester,
    ) async {
      final h = await _wi368Pump(
        tester,
        _Wi368Canvas(details: {_id: _wi368Detail([])}),
      );
      final robot = CanvasRobot(tester, _id);

      // t = 0: release A.
      await robot.dragNode(C89.alpha, const Offset(100, 80));
      final a = robot.nodePosition(C89.alpha);
      // t = 150 ms: release B.
      await tester.pump(const Duration(milliseconds: 150));
      await robot.dragNode(C89.beta, const Offset(60, 120));
      final b = robot.nodePosition(C89.beta);

      // t = 199 ms: nothing yet.
      await tester.pump(const Duration(milliseconds: 49));
      expect(h.canvas.moves, isEmpty);

      // t = 200 ms: A only.
      await tester.pump(const Duration(milliseconds: 1));
      await _wi368Land(tester);
      expect(h.canvas.moves, hasLength(1));
      expect(h.canvas.moves.single.noteId, C89.alpha);
      expect(h.canvas.moves.single.x, closeTo(a.dx, 0.01));
      expect(h.canvas.moves.single.y, closeTo(a.dy, 0.01));

      // t = 349 ms: still only A.
      await tester.pump(const Duration(milliseconds: 149));
      expect(h.canvas.moves, hasLength(1));

      // t = 350 ms: A then B.
      await tester.pump(const Duration(milliseconds: 1));
      await _wi368Land(tester);
      expect([for (final m in h.canvas.moves) m.noteId], [C89.alpha, C89.beta]);
      expect(h.canvas.moves.last.x, closeTo(b.dx, 0.01));
      expect(h.canvas.moves.last.y, closeTo(b.dy, 0.01));
    });

    testWidgets(
      'three nodes released within one debounce persist three moves one per note at the last position',
      (tester) async {
        final h = await _wi368Pump(
          tester,
          _Wi368Canvas(details: {_id: _wi368Detail([])}),
        );
        final robot = CanvasRobot(tester, _id);

        await robot.dragNode(C89.alpha, const Offset(100, 80));
        await tester.pump(const Duration(milliseconds: 40));
        await robot.dragNode(C89.beta, const Offset(60, 120));
        await tester.pump(const Duration(milliseconds: 40));
        await robot.dragNode(C89.gamma, const Offset(200, 50));
        await tester.pump(const Duration(milliseconds: 40));
        // Gamma moves again inside its own debounce: only the last counts.
        await robot.dragNode(C89.gamma, const Offset(30, 30));
        final last = {
          for (final n in [C89.alpha, C89.beta, C89.gamma])
            n: robot.nodePosition(n),
        };

        await tester.pump(wi89Debounce);
        await _wi368Land(tester);
        await tester.pump(wi89Debounce);
        await _wi368Land(tester);

        expect(h.canvas.moves, hasLength(3));
        final byNote = {for (final m in h.canvas.moves) m.noteId: m};
        expect(byNote.keys.toSet(), {C89.alpha, C89.beta, C89.gamma});
        for (final n in byNote.keys) {
          expect(byNote[n]!.x, closeTo(last[n]!.dx, 0.01), reason: n);
          expect(byNote[n]!.y, closeTo(last[n]!.dy, 0.01), reason: n);
        }
      },
    );

    testWidgets(
      'one node released twice within one debounce persists one move at the second position',
      (tester) async {
        final h = await _wi368Pump(
          tester,
          _Wi368Canvas(details: {_id: _wi368Detail([])}),
        );
        final robot = CanvasRobot(tester, _id);

        await robot.dragNode(C89.alpha, const Offset(100, 80));
        final first = robot.nodePosition(C89.alpha);
        await tester.pump(const Duration(milliseconds: 50));
        // Another note in between must not merge with or drop Alpha.
        await robot.dragNode(C89.beta, const Offset(60, 120));
        await tester.pump(const Duration(milliseconds: 50));
        await robot.dragNode(C89.alpha, const Offset(40, 40));
        final second = robot.nodePosition(C89.alpha);
        expect(second, isNot(first));

        // 150 ms after the first Alpha release: Alpha restarted, so nothing.
        await tester.pump(const Duration(milliseconds: 150));
        await _wi368Land(tester);
        final early = [for (final m in h.canvas.moves) m.noteId];
        expect(early.where((n) => n == C89.alpha), isEmpty);

        await tester.pump(wi89Debounce);
        await _wi368Land(tester);
        await tester.pump(wi89Debounce);
        await _wi368Land(tester);

        final alphaMoves = h.canvas.moves
            .where((m) => m.noteId == C89.alpha)
            .toList();
        expect(alphaMoves, hasLength(1));
        expect(alphaMoves.single.x, closeTo(second.dx, 0.01));
        expect(alphaMoves.single.y, closeTo(second.dy, 0.01));
        expect(h.canvas.moves.where((m) => m.noteId == C89.beta), hasLength(1));
        expect(h.canvas.moves, hasLength(2));
      },
    );

    testWidgets('each landed move bumps the vault revision by exactly one', (
      tester,
    ) async {
      final h = await _wi368Pump(
        tester,
        _Wi368Canvas(details: {_id: _wi368Detail([])}),
      );
      final robot = CanvasRobot(tester, _id);
      expect(h.revision, 0);

      await robot.dragNode(C89.alpha, const Offset(100, 80));
      await tester.pump(const Duration(milliseconds: 100));
      await robot.dragNode(C89.beta, const Offset(60, 120));

      await tester.pump(const Duration(milliseconds: 100));
      await _wi368Land(tester);
      expect(h.canvas.moves, hasLength(1));
      expect(h.revision, 1);

      await tester.pump(const Duration(milliseconds: 100));
      await _wi368Land(tester);
      expect(h.canvas.moves, hasLength(2));
      expect(h.revision, 2);

      await tester.pump(const Duration(seconds: 1));
      await _wi368Land(tester);
      expect(h.revision, 2);
    });

    testWidgets(
      'closing the canvas view within the debounce sends no pending move afterwards and throws nothing',
      (tester) async {
        final canvas = _Wi368Canvas(details: {_id: _wi368Detail([])});
        final host = await _wi368PumpClosable(tester, canvas);
        final robot = CanvasRobot(tester, _id);

        // A at t = 0, B at t = 150; A lands at t = 200, B is still pending.
        await robot.dragNode(C89.alpha, const Offset(100, 80));
        await tester.pump(const Duration(milliseconds: 150));
        await robot.dragNode(C89.beta, const Offset(60, 120));
        await tester.pump(const Duration(milliseconds: 60));
        await _wi368Land(tester);
        expect([for (final m in canvas.moves) m.noteId], [C89.alpha]);

        host.shown.value = false;
        await tester.pump();
        expect(find.byKey(const Key('canvas-view-$_id')), findsNothing);

        await tester.pump(wi89Debounce * 3);
        await _wi368Land(tester);

        expect(tester.takeException(), isNull);
        expect([for (final m in canvas.moves) m.noteId], [C89.alpha]);
        expect(host.container.read(vaultRevisionProvider), 1);
        expect(find.byType(SnackBar), findsNothing);
      },
    );

    testWidgets(
      'a failed move shows Move failed once and does not stop another note pending move',
      (tester) async {
        final canvas = _Wi368Canvas(details: {_id: _wi368Detail([])})
          ..failNoteId = C89.alpha;
        final h = await _wi368Pump(tester, canvas);
        final robot = CanvasRobot(tester, _id);

        await robot.dragNode(C89.alpha, const Offset(100, 80));
        await tester.pump(const Duration(milliseconds: 100));
        await robot.dragNode(C89.beta, const Offset(60, 120));
        final b = robot.nodePosition(C89.beta);

        await tester.pump(wi89Debounce);
        await _wi368Land(tester);
        await tester.pump(wi89Debounce);
        await _wi368Land(tester);

        expect(
          h.canvas.moves.where((m) => m.noteId == C89.alpha),
          hasLength(1),
        );
        final beta = h.canvas.moves.where((m) => m.noteId == C89.beta);
        expect(beta, hasLength(1));
        expect(beta.single.x, closeTo(b.dx, 0.01));
        expect(beta.single.y, closeTo(b.dy, 0.01));
        expect(h.canvas.moves, hasLength(2));
        expect(find.text('Move failed: ${canvas.failure}'), findsOneWidget);
        expect(find.textContaining('Move failed: '), findsOneWidget);
        // Only Beta landed.
        expect(h.revision, 1);
      },
    );

    testWidgets(
      'a new release of a note while its earlier move is in flight is still cancelled by closing the view',
      (tester) async {
        final canvas = _Wi368Canvas(details: {_id: _wi368Detail([])})
          ..holdMoves = true;
        final host = await _wi368PumpClosable(tester, canvas);
        final robot = CanvasRobot(tester, _id);

        await robot.dragNode(C89.alpha, const Offset(100, 80));
        await tester.pump(wi89Debounce);
        await tester.pump();
        expect(canvas.moves, hasLength(1));
        expect(canvas.heldMoves, hasLength(1));

        // Alpha again while the first write is in flight.
        await robot.dragNode(C89.alpha, const Offset(40, 40));
        canvas.heldMoves.single.complete();
        await _wi368Land(tester);

        host.shown.value = false;
        await tester.pump();
        await tester.pump(wi89Debounce * 3);
        await _wi368Land(tester);

        expect(tester.takeException(), isNull);
        expect(canvas.moves, hasLength(1));
      },
    );
  });

  group('edge inspector selection', () {
    testWidgets(
      'a refresh without the selected edge removes the inspector and clears the selection without updating a link',
      (tester) async {
        final h = await _wi368Pump(
          tester,
          _Wi368Canvas(
            details: {
              _id: _wi368Detail([_wi368E1(), _wi368E2()]),
            },
          ),
        );
        await CanvasRobot(tester, _id).selectEdge(h.container, _e2);
        expect(_inspector, findsOneWidget);

        await _wi368Refresh(tester, h, [_wi368E1()]);

        expect(tester.takeException(), isNull);
        expect(_inspector, findsNothing);
        expect(find.text('Save'), findsNothing);
        expect(_wi368Selected(h), isNull);
        expect(h.notesA.updatedLinks, isEmpty);
        // The selection stays cleared on later frames.
        await tester.pump();
        expect(_inspector, findsNothing);
        expect(_wi368Selected(h), isNull);
      },
    );

    testWidgets(
      'a refresh with zero edges while the only edge is selected throws nothing and clears the selection',
      (tester) async {
        final h = await _wi368Pump(
          tester,
          _Wi368Canvas(
            details: {
              _id: _wi368Detail([_wi368E1()]),
            },
          ),
        );
        await CanvasRobot(tester, _id).selectEdge(h.container, C89.link);
        expect(_inspector, findsOneWidget);

        h.canvas.details[_id] = _wi368Detail([]);
        h.container.read(vaultRevisionProvider.notifier).state++;
        await tester.pump();
        expect(tester.takeException(), isNull);
        await tester.pump();
        expect(tester.takeException(), isNull);
        await tester.pump();
        expect(tester.takeException(), isNull);

        expect(_inspector, findsNothing);
        expect(_wi368Selected(h), isNull);
        expect(h.notesA.updatedLinks, isEmpty);
      },
    );

    testWidgets(
      'a refresh that keeps the selected edge keeps the typed unsaved label',
      (tester) async {
        final h = await _wi368Pump(
          tester,
          _Wi368Canvas(
            details: {
              _id: _wi368Detail([_wi368E1(), _wi368E2()]),
            },
          ),
        );
        await CanvasRobot(tester, _id).selectEdge(h.container, C89.link);
        await tester.enterText(
          find.byKey(const Key('edge-label-input')),
          'typed but not saved',
        );
        await tester.tap(find.byKey(const Key('edge-kind-chip-contradicts')));
        await tester.pump();

        // Same link id, same stored label, new row instances.
        await _wi368Refresh(tester, h, [_wi368E1(), _wi368E2()]);

        expect(_inspector, findsOneWidget);
        final field = tester.widget<TextField>(
          find.byKey(const Key('edge-label-input')),
        );
        expect(field.controller!.text, 'typed but not saved');
        expect(
          tester
              .widget<FilterChip>(
                find.byKey(const Key('edge-kind-chip-contradicts')),
              )
              .selected,
          isTrue,
        );
        expect(_wi368Selected(h), C89.link);
      },
    );

    testWidgets(
      'selecting a second edge shows its kind and label and Save updates only that link',
      (tester) async {
        final h = await _wi368Pump(
          tester,
          _Wi368Canvas(
            details: {
              _id: _wi368Detail([_wi368E1(), _wi368E2()]),
            },
          ),
        );
        final robot = CanvasRobot(tester, _id);
        await robot.selectEdge(h.container, C89.link);
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('edge-label-input')))
              .controller!
              .text,
          'ties',
        );

        await robot.selectEdge(h.container, _e2);

        expect(_inspector, findsOneWidget);
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('edge-label-input')))
              .controller!
              .text,
          'builds on',
        );
        expect(
          tester
              .widget<FilterChip>(
                find.byKey(const Key('edge-kind-chip-extends')),
              )
              .selected,
          isTrue,
        );
        expect(
          tester
              .widget<FilterChip>(
                find.byKey(const Key('edge-kind-chip-references')),
              )
              .selected,
          isFalse,
        );

        await tester.tap(find.text('Save'));
        await tester.pump();
        await tester.pump();

        expect(h.notesA.updatedLinks, hasLength(1));
        expect(h.notesA.updatedLinks.single.linkId, _e2);
        expect(h.notesA.updatedLinks.single.kind, isNull);
        expect(h.notesA.updatedLinks.single.label, 'builds on');
      },
    );

    testWidgets(
      'a selected id missing from the detail builds no inspector and no Save button for another link',
      (tester) async {
        final h = await _wi368Pump(
          tester,
          _Wi368Canvas(
            details: {
              _id: _wi368Detail([_wi368E1()]),
            },
          ),
        );
        final selection = h.container.read(
          canvasSelectionProvider(_id).notifier,
        );
        selection.state = const CanvasSelection(selectedEdgeId: _ghost);
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(_inspector, findsNothing);
        expect(find.text('Save'), findsNothing);
        expect(find.text('Edit link'), findsNothing);
        expect(find.byKey(const Key('edge-label-input')), findsNothing);

        await tester.pump();
        expect(_wi368Selected(h), isNull);
        expect(_inspector, findsNothing);
        expect(h.notesA.updatedLinks, isEmpty);
      },
    );

    testWidgets(
      'the deferred clear leaves a selection that moved to another edge before it ran',
      (tester) async {
        final h = await _wi368Pump(
          tester,
          _Wi368Canvas(
            details: {
              _id: _wi368Detail([_wi368E1()]),
            },
          ),
        );
        final selection = h.container.read(
          canvasSelectionProvider(_id).notifier,
        );
        selection.state = const CanvasSelection(selectedEdgeId: _ghost);
        // Runs in the same frame, before the view callback scheduled by the
        // build that finds the ghost id missing.
        tester.binding.addPostFrameCallback((_) {
          selection.state = const CanvasSelection(selectedEdgeId: C89.link);
        });
        await tester.pump();
        await tester.pump();
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(_wi368Selected(h), C89.link);
        expect(_inspector, findsOneWidget);
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('edge-label-input')))
              .controller!
              .text,
          'ties',
        );
      },
    );

    testWidgets(
      'the deferred clear does nothing when the view is gone before it runs',
      (tester) async {
        final host = await _wi368PumpClosable(
          tester,
          _Wi368Canvas(
            details: {
              _id: _wi368Detail([_wi368E1()]),
            },
          ),
        );
        final selection = host.container.read(
          canvasSelectionProvider(_id).notifier,
        );
        selection.state = const CanvasSelection(selectedEdgeId: _ghost);
        // Runs in the same frame, before the view callback scheduled by the
        // build that finds the ghost id missing: unmounts the view first.
        tester.binding.addPostFrameCallback((_) {
          host.shown.value = false;
          final owner = tester.binding.buildOwner!;
          owner.buildScope(tester.binding.rootElement!);
          owner.finalizeTree();
        });
        await tester.pump();
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('canvas-view-$_id')), findsNothing);
        // The view never cleared the stale selection: it was already gone.
        expect(
          host.container.read(canvasSelectionProvider(_id)).selectedEdgeId,
          _ghost,
        );
      },
    );

    testWidgets(
      'the edge inspector close button clears the selection and leaves the link unchanged',
      (tester) async {
        final h = await _wi368Pump(
          tester,
          _Wi368Canvas(
            details: {
              _id: _wi368Detail([_wi368E1(), _wi368E2()]),
            },
          ),
        );
        await CanvasRobot(tester, _id).selectEdge(h.container, _e2);
        expect(_inspector, findsOneWidget);

        await tester.tap(
          find.descendant(
            of: _inspector,
            matching: find.widgetWithIcon(IconButton, LucideIcons.x),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(_wi368Selected(h), isNull);
        expect(_inspector, findsNothing);
        expect(h.notesA.updatedLinks, isEmpty);
      },
    );
  });
}
