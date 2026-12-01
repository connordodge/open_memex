import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The shell the app runs (D1): the macOS desktop app or the iOS and iPadOS
/// Mobile app.
enum AppPlatform { desktop, ios }

/// The [AppPlatform] for a host where `dart:io` `Platform.isIOS` is
/// [isIOS]: [AppPlatform.ios] when true, else [AppPlatform.desktop].
/// `main()` reads `Platform.isIOS` once and hands it here; nothing reads
/// `defaultTargetPlatform` for this, because flutter_test reports android.
AppPlatform appPlatformOf({required bool isIOS}) =>
    isIOS ? AppPlatform.ios : AppPlatform.desktop;

/// The app's platform. Desktop unless `main()` overrides it with the value
/// it read once at launch. Mobile widget tests override it with
/// [AppPlatform.ios] (through `test/support/mobile_pump.dart`).
final appPlatformProvider = Provider<AppPlatform>((_) => AppPlatform.desktop);
