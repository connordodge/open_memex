// WI #357 (Spec #349 R37, R49; rulings D3, D18): MindMapAnimationConfig,
// modelled on CanvasAnimationConfig. `.instant` is the widget-test seam.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/mind_map_animation_config.dart';

void main() {
  test('the mind map animation config defaults to a 200 ms reflow and a 5 s snackbar and instant is zero', () {
    const config = MindMapAnimationConfig();
    expect(config.reflowDuration, const Duration(milliseconds: 200));
    expect(config.snackbarDuration, const Duration(seconds: 5));
    expect(MindMapAnimationConfig.instant.reflowDuration, Duration.zero);
    expect(MindMapAnimationConfig.instant.snackbarDuration, Duration.zero);

    final plain = ProviderContainer();
    addTearDown(plain.dispose);
    final read = plain.read(mindMapAnimationConfigProvider);
    expect(read.reflowDuration, const Duration(milliseconds: 200));
    expect(read.snackbarDuration, const Duration(seconds: 5));

    final overridden = ProviderContainer(
      overrides: [
        mindMapAnimationConfigProvider.overrideWithValue(
          MindMapAnimationConfig.instant,
        ),
      ],
    );
    addTearDown(overridden.dispose);
    expect(
      overridden.read(mindMapAnimationConfigProvider),
      same(MindMapAnimationConfig.instant),
    );
  });
}
