import Flutter
import UIKit

/// Tells Dart how much extra top space the iPadOS 26 window controls need.
///
/// On iPadOS 26 a windowed app shows the system window controls (three dots)
/// in its top-leading corner, and Flutter's safe area does not include them
/// (flutter/flutter#170461). Remove this file once Flutter handles it.
///
/// One method channel, `blackholecast/window_controls`, values in logical
/// points:
/// - Dart -> Swift `get`: the current extra top inset.
/// - Swift -> Dart `inset(value)`: pushed when the value changes.
///
/// The value is the top of the safe area with vertical corner adaptation
/// (`UIView.LayoutRegion.safeArea(cornerAdaptation: .vertical)`, iOS 26)
/// minus the plain safe-area top: 0 on iPhone, full screen, and below iOS 26.
final class WindowControlsBridge {
  static let shared = WindowControlsBridge()

  private var channel: FlutterMethodChannel?
  private var lastSent: Double = 0
  private var observer: WindowControlsObserver?

  private init() {}

  /// Registers the channel on the app's engine (AppDelegate).
  func attach(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "blackholecast/window_controls", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "get" else {
        result(FlutterMethodNotImplemented)
        return
      }
      DispatchQueue.main.async {
        guard let self else { return result(0.0) }
        self.observeIfNeeded()
        result(self.currentInset())
      }
    }
    self.channel = channel
    let center = NotificationCenter.default
    for name in [
      UIApplication.didBecomeActiveNotification,
      UIScene.didActivateNotification,
      UIScene.willEnterForegroundNotification,
    ] {
      center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        self?.observeIfNeeded()
        self?.update()
      }
    }
  }

  /// Pushes the inset to Dart when it differs from the last pushed value.
  func update() {
    let value = currentInset()
    guard value != lastSent else { return }
    lastSent = value
    channel?.invokeMethod("inset", arguments: value)
  }

  private func rootView() -> UIView? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    let window = scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
    return window?.rootViewController?.view
  }

  private func currentInset() -> Double {
    guard #available(iOS 26.0, *), let view = rootView() else { return 0 }
    let adapted = view.edgeInsets(for: .safeArea(cornerAdaptation: .vertical)).top
    let plain = view.edgeInsets(for: .safeArea()).top
    return Double(max(0, adapted - plain))
  }

  /// Adds the layout observer to the Flutter view once (and again if the
  /// root view changed).
  private func observeIfNeeded() {
    guard let view = rootView() else { return }
    if let observer, observer.superview === view { return }
    observer?.removeFromSuperview()
    let observer = WindowControlsObserver(frame: view.bounds)
    observer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    observer.isUserInteractionEnabled = false
    observer.alpha = 0
    observer.accessibilityElementsHidden = true
    view.addSubview(observer)
    self.observer = observer
  }
}

/// An invisible full-size subview of the Flutter view: it is laid out on every
/// size or safe-area change of the window, which is when the inset can change.
private final class WindowControlsObserver: UIView {
  override func layoutSubviews() {
    super.layoutSubviews()
    WindowControlsBridge.shared.update()
  }

  override func safeAreaInsetsDidChange() {
    super.safeAreaInsetsDidChange()
    WindowControlsBridge.shared.update()
  }
}
