// Mind map animation timings (Spec #349 R37, R49; rulings D3, D18; WI #357).
// Modelled on CanvasAnimationConfig. `.instant` is the widget-test seam;
// Reduce Motion is read from MediaQuery by the views (D18), not from here.

import 'package:flutter_riverpod/flutter_riverpod.dart';

class MindMapAnimationConfig {
  const MindMapAnimationConfig({
    this.reflowDuration = const Duration(milliseconds: 200),
    this.snackbarDuration = const Duration(seconds: 5),
  });

  /// Zero durations, for widget tests.
  static const instant = MindMapAnimationConfig(
    reflowDuration: Duration.zero,
    snackbarDuration: Duration.zero,
  );

  /// The layout reflow after a structural, fold, side or text change (R37).
  final Duration reflowDuration;

  /// How long the undo snackbar stays (R49).
  final Duration snackbarDuration;
}

final mindMapAnimationConfigProvider = Provider<MindMapAnimationConfig>(
  (_) => const MindMapAnimationConfig(),
);
