import Flutter
import Foundation

/// Carries the action id of a Siri / Shortcuts App Intent to Dart (D29).
///
/// One method channel, `blackholecast/shortcuts`:
/// - Swift -> Dart `run(id)`: an intent ran while Dart listens (warm start).
/// - Dart -> Swift `takePending`: returns (and clears) the ids that arrived
///   before Dart was ready (cold start) and marks Dart as listening, so every
///   later id is sent with `run`.
/// Each id goes through exactly one of the two paths.
final class ShortcutBridge {
  static let shared = ShortcutBridge()

  private var channel: FlutterMethodChannel?
  private var dartReady = false
  private var pending: [String] = []

  private init() {}

  /// Registers the channel on the app's engine (AppDelegate).
  func attach(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "blackholecast/shortcuts", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "takePending" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let self else { return result([String]()) }
      self.dartReady = true
      let ids = self.pending
      self.pending = []
      result(ids)
    }
    self.channel = channel
  }

  /// An intent ran: send the id now, or keep it until Dart asks.
  @MainActor
  func run(_ id: String) {
    if dartReady, let channel {
      channel.invokeMethod("run", arguments: id)
    } else {
      pending.append(id)
    }
  }
}
