import Flutter
import UIKit

/// The app's one window scene. Besides Flutter's own handling, it hands every
/// `openmemex://` link to `LinksChannel`: the cold-start link from the
/// connection options and later ones from `scene(_:openURLContexts:)`.
/// Info.plist sets `FlutterDeepLinkingEnabled` to false, so the engine never
/// pushes a link as a route (ruling D3).
class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    for context in connectionOptions.urlContexts {
      LinksChannel.shared.receive(context.url)
    }
  }

  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    super.scene(scene, openURLContexts: URLContexts)
    for context in URLContexts {
      LinksChannel.shared.receive(context.url)
    }
  }
}
