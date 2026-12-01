// WI #249 (A0, D3): the native side of the `open_memex/links` channel, played
// in tests. It answers the Dart → native calls (`openUrl`, `openSettings`,
// `takeInitialLink`) and sends the native → Dart `link` call, so any
// `IosLinksChannel` (the app's, a `ChannelUrlOpener`'s) runs its real Dart
// side. Frozen once #249 merges: add, never change.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_memex_app/src/state/ios_links_channel.dart';

/// What the fake native side does for one Dart → native call.
enum FakeLinksReply {
  /// Answers with the configured value.
  value,

  /// Throws a `PlatformException` (its message holds the call's argument,
  /// as a careless native side might).
  platformError,

  /// Has no handler for the call: the Dart side sees a
  /// `MissingPluginException`.
  missing,
}

/// One Dart → native call: its method and argument.
typedef FakeLinksCall = ({String method, Object? argument});

/// The native side of `open_memex/links`. [install] puts it on the test
/// binary messenger until the test ends.
class FakeLinksNative {
  /// Every Dart → native call, oldest first.
  final List<FakeLinksCall> calls = [];

  /// How `openUrl`, `openSettings` and `takeInitialLink` answer.
  FakeLinksReply reply = FakeLinksReply.value;

  /// `openUrl`'s and `openSettings`' bool when [reply] is
  /// [FakeLinksReply.value].
  bool opened = true;

  /// `takeInitialLink`'s answer when [reply] is [FakeLinksReply.value]. It
  /// is handed out once, then null, as native buffers it.
  String? initialLink;

  /// The methods called, oldest first.
  List<String> get methods => [for (final c in calls) c.method];

  /// Installs this fake on the channel; removed when the test ends.
  FakeLinksNative install() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, _handle);
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    return this;
  }

  Future<Object?> _handle(MethodCall call) async {
    calls.add((method: call.method, argument: call.arguments));
    switch (reply) {
      case FakeLinksReply.missing:
        throw MissingPluginException();
      case FakeLinksReply.platformError:
        throw PlatformException(
          code: 'failed',
          message: 'native failed for ${call.arguments}',
          details: call.arguments,
        );
      case FakeLinksReply.value:
        break;
    }
    switch (call.method) {
      case 'openUrl':
      case 'openSettings':
        return opened;
      case 'takeInitialLink':
        final link = initialLink;
        initialLink = null;
        return link;
    }
    throw MissingPluginException();
  }

  static const _channel = MethodChannel(iosLinksChannelName);
}

/// The reply bytes Dart sent for one native → Dart call: null when no Dart
/// handler answered (or it has not answered yet).
class FakeLinksNativeReply {
  bool replied = false;
  ByteData? raw;

  /// The decoded reply envelope, or the [PlatformException] it carries.
  Object? get decoded {
    final data = raw;
    if (data == null) return null;
    try {
      return const StandardMethodCodec().decodeEnvelope(data);
    } on PlatformException catch (e) {
      return e;
    }
  }
}

/// Plays native calling Dart's [method] with [argument] on
/// `open_memex/links` (`link` with a URL for an incoming link).
FakeLinksNativeReply sendNativeLinksCall(String method, [Object? argument]) {
  const codec = StandardMethodCodec();
  final reply = FakeLinksNativeReply();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        iosLinksChannelName,
        codec.encodeMethodCall(MethodCall(method, argument)),
        (data) {
          reply.replied = true;
          reply.raw = data;
        },
      );
  return reply;
}

/// Plays native delivering [link] while the app runs (`link(String)`).
FakeLinksNativeReply sendNativeLink(String link) =>
    sendNativeLinksCall('link', link);
