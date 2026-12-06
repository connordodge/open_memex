// WI #357 (Spec #349 TD9, R90): the non-gating mind map layout benchmark.
// It lays out a generated 500-node map with the real text measurer and
// times three cases against the 16 ms frame budget:
// - first_layout: a fresh measurer, so every visible node is measured;
// - text_change: one node's text changed, the cache warm (one measure);
// - fold_relayout: a main branch folded, nothing new to measure.
// Each case runs several times; the report holds the median and the worst
// time in milliseconds. It reports only through `binding.reportData`.
//
// Run it in profile mode with a foreground window (see README.md):
//
//   flutter drive --profile -d macos \
//     --driver=test_driver/integration_test.dart \
//     --target=integration_test/mind_map_layout_benchmark_test.dart
//
// `flutter test` never runs it: it sits outside `test/`, and the gate's
// `test/perf/mind_map_layout_benchmark_wiring_test.dart` pins that.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:open_memex_app/src/mind_map/mind_map_document.dart';
import 'package:open_memex_app/src/mind_map/mind_map_layout.dart';
import 'package:open_memex_app/src/mind_map/mind_map_paint.dart';
import 'package:open_memex_app/src/mind_map/mind_map_view_state.dart';

/// Nodes in the generated map (the central node not counted).
const _nodes = 500;

/// The frame budget each case is judged against, in milliseconds.
const _targetMs = 16.0;

/// Timed runs per case.
const _runs = 15;

/// A deterministic 500-node map: 10 main branches, each with 7 children,
/// each of those with 6 leaves (10 + 70 + 420 = 500).
String _body() {
  final lines = <String>[];
  var n = 0;
  for (var m = 0; m < 10; m++) {
    lines.add('- Topic $m of the plan');
    n++;
    for (var c = 0; c < 7; c++) {
      lines.add('  - Idea $m.$c with a few words');
      n++;
      for (var l = 0; l < 6; l++) {
        lines.add('    - Detail $m.$c.$l to follow up');
        n++;
      }
    }
  }
  assert(n == _nodes);
  return '${lines.join('\n')}\n';
}

/// Times [run] [_runs] times: median and worst, in milliseconds.
Map<String, Object?> _time(void Function() run) {
  final samples = <double>[];
  for (var i = 0; i < _runs; i++) {
    final watch = Stopwatch()..start();
    run();
    samples.add(watch.elapsedMicroseconds / 1000.0);
  }
  samples.sort();
  final median = samples[samples.length ~/ 2];
  return {
    'median_ms': median,
    'max_ms': samples.last,
    'within_target': median <= _targetMs,
  };
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('mind map layout of a 500 node map', (tester) async {
    final results = <String, Object?>{};
    try {
      final body = _body();
      final doc = MindMapDocument.parse('Benchmark map', body);
      expect(doc.nodes, hasLength(_nodes));
      const viewState = MindMapViewState();
      final real = mindMapTextMeasurer(MindMapMetrics.desktop);

      results['first_layout'] = _time(() {
        layoutMindMap(
          doc,
          viewState,
          MindMapMetrics.desktop,
          MindMapMeasurer(real.measureText),
        );
      });

      final warm = MindMapMeasurer(real.measureText);
      layoutMindMap(doc, viewState, MindMapMetrics.desktop, warm);
      // Parsed up front: only the layout is timed. Each run renames the
      // node to a new text, so each measures exactly one node.
      final edits = [
        for (var i = 0; i < _runs; i++)
          MindMapDocument.parse(
            'Benchmark map',
            body.replaceFirst('Detail 4.3.2', 'Detail 4.3.2 edited $i'),
          ),
      ];
      var edit = 0;
      results['text_change'] = _time(() {
        layoutMindMap(edits[edit++], viewState, MindMapMetrics.desktop, warm);
      });

      final folded = const MindMapViewState(
        collapsed: [
          ['Topic 3 of the plan'],
        ],
      ).forDocument(doc);
      results['fold_relayout'] = _time(() {
        layoutMindMap(doc, folded, MindMapMetrics.desktop, warm);
      });
    } finally {
      binding.reportData = {
        'mind_map_layout': results,
        'nodes': _nodes,
        'target_ms': _targetMs,
      };
    }
  });
}
