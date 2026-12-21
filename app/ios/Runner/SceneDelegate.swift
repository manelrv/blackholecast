import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  // An .opml file opened with the app: at launch (cold start) it comes in the
  // connection options, later in openURLContexts. Both go to OpmlOpenBridge
  // (AppDelegate.swift), then to the Flutter plugins as usual. A share link
  // (https://share.blackholecast.com/<code>, an associated domain) arrives as
  // a browsing-web user activity: at launch in the connection options, later in
  // scene(_:continue:); the blackholecast://share/<code> fallback arrives like
  // any URL. All go to ShareOpenBridge (AppDelegate.swift).
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    // The window is built here, not from a storyboard, so it shows the app's
    // single engine (AppDelegate.startEngine), which a CarPlay launch may have
    // started already. Before `super`, which needs the root view controller.
    if let windowScene = scene as? UIWindowScene {
      let window = UIWindow(windowScene: windowScene)
      window.rootViewController = Self.rootViewController()
      self.window = window
      window.makeKeyAndVisible()
    }
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    for context in connectionOptions.urlContexts {
      OpmlOpenBridge.shared.open(url: context.url)
      WidgetLink.open(context.url)
      ShareOpenBridge.shared.open(url: context.url)
    }
    for activity in connectionOptions.userActivities
    where activity.activityType == NSUserActivityTypeBrowsingWeb {
      if let url = activity.webpageURL { ShareOpenBridge.shared.open(url: url) }
    }
  }

  override func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
    if userActivity.activityType == NSUserActivityTypeBrowsingWeb,
      let url = userActivity.webpageURL
    {
      ShareOpenBridge.shared.open(url: url)
    }
    super.scene(scene, continue: userActivity)
  }

  /// The Flutter view on the app's engine. `FlutterViewController(engine:)`
  /// does not load the launch-screen overlay the implicit initializer did, so
  /// it is loaded here, before the view. When the engine cannot start, a plain
  /// view with a warning symbol (no text: UI strings live in
  /// ARB files) keeps the window from being blank.
  private static func rootViewController() -> UIViewController {
    guard let engine = (UIApplication.shared.delegate as? AppDelegate)?.startEngine() else {
      let failed = UIViewController()
      failed.view.backgroundColor = .systemBackground
      let image = UIImageView(image: UIImage(systemName: "exclamationmark.triangle"))
      image.tintColor = .secondaryLabel
      image.translatesAutoresizingMaskIntoConstraints = false
      failed.view.addSubview(image)
      NSLayoutConstraint.activate([
        image.centerXAnchor.constraint(equalTo: failed.view.centerXAnchor),
        image.centerYAnchor.constraint(equalTo: failed.view.centerYAnchor),
      ])
      return failed
    }
    let controller = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
    controller.loadDefaultSplashScreenView()
    return controller
  }

  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    for context in URLContexts {
      OpmlOpenBridge.shared.open(url: context.url)
      WidgetLink.open(context.url)
      ShareOpenBridge.shared.open(url: context.url)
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
