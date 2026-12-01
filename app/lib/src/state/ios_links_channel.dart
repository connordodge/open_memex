import 'dart:async';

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
///
/// Ordering (D3a): consumers subscribe to [links] BEFORE awaiting
/// [takeInitialLink], and call [takeInitialLink] again after any handler
/// reset (hot restart, channel re-created). The native side buffers a link
/// Dart did not take and hands it over only on the next [takeInitialLink];
/// later links keep being forwarded through `link`.
///
/// The channel answers native calls from the first read of [links] until
/// [dispose]: a `link` call with a String argument is put on [links] and
/// answered with null; a `link` call with any other argument is dropped and
/// answered with null; any other method is answered as not implemented. No
/// answer carries the call's argument.
class IosLinksChannel {
  IosLinksChannel({this.channel = const MethodChannel(iosLinksChannelName)});

  /// The method channel the calls go over.
  final MethodChannel channel;

  StreamController<String>? _links;

  /// Asks native to open [url]. The native bool; false on any error.
  Future<bool> openUrl(String url) async =>
      await _invoke('openUrl', url) == true;

  /// Asks native to open the app's Settings page. The native bool; false on
  /// any error.
  Future<bool> openSettings() async => await _invoke('openSettings') == true;

  /// The link native buffered at a cold start, or null (also on any error).
  /// Subscribe to [links] first, and call again after a handler reset.
  Future<String?> takeInitialLink() async {
    final link = await _invoke('takeInitialLink');
    return link is String ? link : null;
  }

  /// Every native `link(String)` call's link, as a broadcast stream. The
  /// first read starts answering native calls; subscribe before awaiting
  /// [takeInitialLink].
  Stream<String> get links {
    var controller = _links;
    if (controller == null) {
      controller = _links = StreamController<String>.broadcast();
      channel.setMethodCallHandler(_handle);
    }
    return controller.stream;
  }

  /// Stops handling native calls and closes [links].
  void dispose() {
    final controller = _links;
    if (controller == null) return;
    _links = null;
    channel.setMethodCallHandler(null);
    controller.close();
  }

  /// Sends [method] with [argument] and returns native's answer, or null on
  /// any channel error (the error, which may hold the argument, is dropped).
  Future<Object?> _invoke(String method, [Object? argument]) async {
    try {
      return await channel.invokeMethod<Object?>(method, argument);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<Object?> _handle(MethodCall call) async {
    if (call.method != 'link') throw MissingPluginException();
    final link = call.arguments;
    if (link is String) _links?.add(link);
    return null;
  }
}

/// The app's links channel, disposed with the provider.
final iosLinksChannelProvider = Provider<IosLinksChannel>((ref) {
  final channel = IosLinksChannel();
  ref.onDispose(channel.dispose);
  return channel;
});
