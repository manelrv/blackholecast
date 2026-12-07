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
      WidgetLink.open(context.url)
    }
  }

  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    for context in URLContexts {
      OpmlOpenBridge.shared.open(url: context.url)
      WidgetLink.open(context.url)
    }
    super.scene(scene, openURLContexts: URLContexts)
  }
}

/// A tap on a widget opens `blackholecast://player`: the app shows the player
/// through the shortcut channel (the app has Flutter deep linking off, so no
/// URL reaches the Dart router).
enum WidgetLink {
  static func open(_ url: URL) {
    guard url.scheme == "blackholecast", url.host == "player" else { return }
    Task { @MainActor in ShortcutBridge.shared.run("player") }
  }
}
