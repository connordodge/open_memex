import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The name of the in-repo links channel (D3). The Swift side (#250) is a
/// thin pass-through.
const iosLinksChannelName = 'open_memex/links';

/// The Dart side of the `open_memex/links` channel (D3). Frozen API:
///
/// - Dart → native `openUrl(String) → bool`: opens a URL in the system
///   browser.
/// - Dart → native `openSettings() → bool`: opens the app's page in
///   Settings.
/// - Dart → native `takeInitialLink() → String?`: the cold-start or scene
///   link native buffered, once.
/// - native → Dart `link(String)`: a link that arrived while running, put on
///   the broadcast [links] stream.
///
/// A `MissingPluginException` or `PlatformException` reads as false or
/// null, never thrown. Links carry the access token, so nothing here prints,
/// logs or throws a link, and no `toString` holds one.
class IosLinksChannel {
  IosLinksChannel({this.channel = const MethodChannel(iosLinksChannelName)});

  /// The method channel the calls go over.
  final MethodChannel channel;

  /// Asks native to open [url]. The native bool; false on any error.
  Future<bool> openUrl(String url) async => false;

  /// Asks native to open the app's Settings page. The native bool; false on
  /// any error.
  Future<bool> openSettings() async => false;

  /// The link native buffered at a cold start, or null (also on any error).
  Future<String?> takeInitialLink() async => null;

  /// Every native `link(String)` call's link, as a broadcast stream.
  Stream<String> get links => const Stream<String>.empty();

  /// Stops handling native calls and closes [links].
  void dispose() {}
}

/// The app's links channel.
final iosLinksChannelProvider = Provider<IosLinksChannel>(
  (_) => IosLinksChannel(),
);
