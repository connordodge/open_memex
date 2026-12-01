import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The device word for copy (ruling C3): "iPhone" or "iPad", by device
/// idiom. It follows the device's display, never the window: "iPhone" when
/// the display's shortest side (`View.display.size` / `devicePixelRatio`,
/// in logical points) is under 600, else "iPad". An iPad in Split View
/// still reads "iPad". The display is the binding's
/// (`WidgetsBinding.instance.platformDispatcher`), so flutter_test's
/// `tester.view.display` drives it. Tests may override it.
final deviceWordProvider = Provider<String>((_) => '');
