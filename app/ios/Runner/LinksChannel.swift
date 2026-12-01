import Flutter
import UIKit

/// The native half of the `open_memex/links` channel (Spec #248 Req 12,
/// ruling D3; Dart side: `app/lib/src/state/ios_links_channel.dart`). It
/// replaces url_launcher and app_links with one thin pass-through; all
/// mapping is in Dart.
///
/// Dart → native:
/// - `openUrl(String)` → Bool: opens the URL with `UIApplication.open` and
///   replies with whether it opened. A string that is not a URL replies false.
/// - `openSettings()` → Bool: opens this app's page in Settings.
/// - `takeInitialLink()` → String?: the buffered link once, then nil. It also
///   tells this side that Dart listens, so every later link goes straight to
///   Dart.
///
/// Native → Dart: `link(String)` for each link that arrives after
/// `takeInitialLink`. If Dart has no handler for it (its `links` stream is not
/// read yet, was disposed, or the app hot restarted), the link goes back into
/// the buffer for the next `takeInitialLink`. Later links are still sent, so
/// one missed link never stops delivery.
///
/// The scene delegate hands over the cold-start link (the scene's connection
/// options) and later ones (`scene(_:openURLContexts:)`). Until Dart takes the
/// initial link, the newest one is kept here.
///
/// A link can carry an access token, so nothing here logs a link or puts one
/// in an error.
final class LinksChannel {
  static let shared = LinksChannel()

  private var channel: FlutterMethodChannel?

  /// The newest link that arrived before Dart took the initial link.
  private var pendingLink: String?

  /// True once Dart has called `takeInitialLink` on the current engine.
  private var dartListens = false

  private init() {}

  /// Registers the channel on the app's engine.
  func attach(binaryMessenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "open_memex/links", binaryMessenger: binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterMethodNotImplemented)
        return
      }
      self.handle(call, result: result)
    }
    self.channel = channel
    dartListens = false
  }

  /// A link the app was opened with, at launch or later.
  func receive(_ url: URL) {
    let link = url.absoluteString
    if dartListens, let channel = channel {
      channel.invokeMethod("link", arguments: link) { [weak self] reply in
        self?.linkSent(link, reply: reply)
      }
    } else {
      pendingLink = link
    }
  }

  /// Dart's answer to a `link` call. When no Dart handler took it (not
  /// implemented, or an error), the link is buffered again, so the next
  /// `takeInitialLink` returns it instead of the link being lost. Dart still
  /// counts as listening: Dart may set its handler without calling
  /// `takeInitialLink` again, and later links must still reach it.
  private func linkSent(_ link: String, reply: Any?) {
    let missed = (reply as AnyObject?) === FlutterMethodNotImplemented || reply is FlutterError
    if missed {
      pendingLink = link
    }
  }

  // MARK: Dart → native

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "openUrl":
      guard let text = call.arguments as? String, let url = URL(string: text) else {
        result(false)
        return
      }
      UIApplication.shared.open(url, options: [:]) { opened in
        result(opened)
      }
    case "openSettings":
      guard let url = URL(string: UIApplication.openSettingsURLString) else {
        result(false)
        return
      }
      UIApplication.shared.open(url, options: [:]) { opened in
        result(opened)
      }
    case "takeInitialLink":
      let link = pendingLink
      pendingLink = nil
      dartListens = true
      result(link)
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
