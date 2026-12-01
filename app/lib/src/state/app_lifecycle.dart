import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The app's lifecycle state (D2 (4)), from the binding: the state the
/// binding holds when first read (resumed before any is known), then every
/// change it reports. Mobile code listens to it to flush on `inactive` or
/// `paused` and to retry on `resumed`. Tests override it with
/// `FakeAppLifecycle` (`test/support/app_lifecycle_fakes.dart`).
final appLifecycleProvider = NotifierProvider<AppLifecycle, AppLifecycleState>(
  AppLifecycle.new,
);

/// The app-lifecycle seam. Tests override [appLifecycleProvider] with a
/// subclass that attaches no binding listener.
class AppLifecycle extends Notifier<AppLifecycleState> {
  @override
  AppLifecycleState build() {
    final binding = WidgetsBinding.instance;
    final observer = _LifecycleObserver((next) => state = next);
    binding.addObserver(observer);
    ref.onDispose(() => binding.removeObserver(observer));
    return binding.lifecycleState ?? AppLifecycleState.resumed;
  }
}

/// Hands every lifecycle change the binding reports to [onChange].
class _LifecycleObserver with WidgetsBindingObserver {
  _LifecycleObserver(this.onChange);

  final void Function(AppLifecycleState) onChange;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => onChange(state);
}
