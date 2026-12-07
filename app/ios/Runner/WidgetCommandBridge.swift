import Flutter
import Foundation

/// Carries a widget button (iOS 17+ App Intents in WidgetIntents.swift) to
/// Dart (lib/data/widget/widget_commands.dart).
///
/// One method channel, `blackholecast/widget_commands`:
/// - Swift -> Dart `run(id)`: a command arrived while Dart listens; Dart answers
///   when the command is done and its effect is published.
/// - Dart -> Swift `takePending`: returns (and clears) the `{id, at}` entries
///   (`at` in epoch milliseconds) that arrived before Dart was ready and marks
///   Dart as listening. Dart drops the ones that waited more than 30 s: a
///   play that starts minutes later, when the app is opened, would be a
///   surprise.
/// Each command goes through exactly one of the two paths.
final class WidgetCommandBridge {
  static let shared = WidgetCommandBridge()

  private var channel: FlutterMethodChannel?
  private var dartReady = false
  private var pending: [[String: Any]] = []

  private init() {}

  /// Registers the channel on the app's engine (AppDelegate).
  func attach(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "blackholecast/widget_commands", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "takePending" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let self else { return result([[String: Any]]()) }
      self.dartReady = true
      let entries = self.pending
      self.pending = []
      result(entries)
    }
    self.channel = channel
  }

  /// A widget button ran: send the command now, or keep it until Dart asks.
  ///
  /// When Dart listens this returns only after Dart has done the command and
  /// published the new state (or after [answerTimeout]): the system reloads
  /// the widget as soon as the intent ends, and it must read the new state,
  /// not the one from before the press (a pause would otherwise show the old
  /// "playing" timeline, with the ring still advancing).
  @MainActor
  func run(_ id: String) async {
    guard dartReady, let channel else {
      pending.append(["id": id, "at": Int(Date().timeIntervalSince1970 * 1000)])
      return
    }
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      let once = Once(continuation)
      channel.invokeMethod("run", arguments: id) { _ in once.resume() }
      DispatchQueue.main.asyncAfter(deadline: .now() + Self.answerTimeout) { once.resume() }
    }
  }

  /// A command Dart does not answer in this time is not waited for.
  private static let answerTimeout: TimeInterval = 3
}

/// Resumes a continuation once, whichever of the answer or the timeout comes
/// first (both run on the main thread).
private final class Once {
  private var continuation: CheckedContinuation<Void, Never>?

  init(_ continuation: CheckedContinuation<Void, Never>) { self.continuation = continuation }

  func resume() {
    continuation?.resume()
    continuation = nil
  }
}
