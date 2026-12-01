import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_platform.dart';
import 'ios_links_channel.dart';

/// Runs [executable] with [arguments] (the shape of `Process.run`), so the
/// default [UrlOpener] can be tested without launching anything.
typedef UrlProcessRunner =
    Future<ProcessResult> Function(String executable, List<String> arguments);

/// Opens a link's URL outside the app (D14). Live preview Cmd+click calls it
/// only for `http`, `https` and `mailto` URLs.
abstract interface class UrlOpener {
  /// Opens [url], exactly as written in the link.
  Future<void> open(String url);
}

/// The default [UrlOpener]: runs `/usr/bin/open <url>` (the macOS app isn't
/// sandboxed) through [run], `Process.run` by default.
class SystemUrlOpener implements UrlOpener {
  SystemUrlOpener({UrlProcessRunner? run}) : _run = run ?? Process.run;

  final UrlProcessRunner _run;

  @override
  Future<void> open(String url) async {
    await _run('/usr/bin/open', [url]);
  }
}

/// The iOS [UrlOpener] (D2 (2), D3): sends `openUrl` with the URL exactly
/// as written over the `open_memex/links` channel ([channel], a new
/// [IosLinksChannel] by default). A false reply or a channel error is not
/// thrown.
class ChannelUrlOpener implements UrlOpener {
  ChannelUrlOpener({IosLinksChannel? channel})
    : _channel = channel ?? IosLinksChannel();

  final IosLinksChannel _channel;

  @override
  Future<void> open(String url) async {
    await _channel.openUrl(url);
  }
}

/// The app's [UrlOpener]: [ChannelUrlOpener] over `iosLinksChannelProvider`
/// on ios, [SystemUrlOpener] on desktop. Tests override it with a fake.
final urlOpenerProvider = Provider<UrlOpener>(
  (ref) => switch (ref.watch(appPlatformProvider)) {
    AppPlatform.ios => ChannelUrlOpener(
      channel: ref.watch(iosLinksChannelProvider),
    ),
    AppPlatform.desktop => SystemUrlOpener(),
  },
);
