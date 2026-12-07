import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  // An .opml file opened with the app: at launch (cold start) it comes in the
  // connection options, later in openURLContexts. Both go to OpmlOpenBridge
  // (AppDelegate.swift), then to the Flutter plugins as usual.
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    for context in connectionOptions.urlContexts {
      OpmlOpenBridge.shared.open(url: context.url)
    }
  }

  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    for context in URLContexts {
      OpmlOpenBridge.shared.open(url: context.url)
    }
    super.scene(scene, openURLContexts: URLContexts)
  }
}
