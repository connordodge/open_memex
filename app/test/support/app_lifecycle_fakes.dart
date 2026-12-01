// WI #249 (A0, D2 (4)): the app-lifecycle fake. Mobile tests drive
// `inactive`, `paused` and `resumed` through it instead of the binding.
// Frozen once #249 merges: add, never change.
import 'package:flutter/widgets.dart';
import 'package:open_memex_app/src/state/app_lifecycle.dart';

/// An [AppLifecycle] that attaches no binding listener. It starts at
/// [initial] (resumed by default) and changes only when a test drives it.
/// Override `appLifecycleProvider` with `() => FakeAppLifecycle()`.
class FakeAppLifecycle extends AppLifecycle {
  FakeAppLifecycle([this.initial = AppLifecycleState.resumed]);

  /// The state the provider builds with.
  final AppLifecycleState initial;

  /// Every state the test drove, oldest first (the initial state excluded).
  final List<AppLifecycleState> driven = [];

  @override
  AppLifecycleState build() => initial;

  /// The app moves to [next], in one step.
  void set(AppLifecycleState next) {
    driven.add(next);
    state = next;
  }

  /// The app loses focus but stays visible (a system sheet, the app
  /// switcher).
  void inactive() => set(AppLifecycleState.inactive);

  /// The app goes to the background as iOS reports it: inactive, hidden,
  /// then paused. Each step is its own state change.
  void pause() {
    for (final s in const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      if (state != s) set(s);
    }
  }

  /// The app comes back to the foreground: from paused through hidden and
  /// inactive to resumed; from inactive straight to resumed.
  void resume() {
    final steps = switch (state) {
      AppLifecycleState.paused || AppLifecycleState.detached => const [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ],
      AppLifecycleState.hidden => const [
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ],
      AppLifecycleState.inactive => const [AppLifecycleState.resumed],
      AppLifecycleState.resumed => const <AppLifecycleState>[],
    };
    steps.forEach(set);
  }
}
