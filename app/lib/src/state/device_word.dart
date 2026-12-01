import 'dart:ui' show Display;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The device word for copy (ruling C3): "iPhone" or "iPad", by device
/// idiom. It follows the device's display, never the window: "iPhone" when
/// the display's shortest side (`View.display.size` / `devicePixelRatio`,
/// in logical points) is under 600, else "iPad". An iPad in Split View
/// still reads "iPad". The display is the binding's
/// (`WidgetsBinding.instance.platformDispatcher`), so flutter_test's
/// `tester.view.display` drives it. Tests may override it.
final deviceWordProvider = Provider<String>((_) {
  final dispatcher = WidgetsBinding.instance.platformDispatcher;
  final view = dispatcher.implicitView ?? dispatcher.views.firstOrNull;
  return deviceWordFor(view?.display);
});

/// The shortest side of a display, in logical points, from which it is an
/// iPad's.
const iPadMinShortestSide = 600.0;

/// The device word for [display]: "iPhone" when its shortest side in
/// logical points is under [iPadMinShortestSide] (or there is no display),
/// else "iPad".
String deviceWordFor(Display? display) {
  if (display == null || display.devicePixelRatio <= 0) return 'iPhone';
  final shortest = display.size.shortestSide / display.devicePixelRatio;
  return shortest < iPadMinShortestSide ? 'iPhone' : 'iPad';
}
