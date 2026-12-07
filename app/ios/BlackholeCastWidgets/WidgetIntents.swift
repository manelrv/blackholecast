import AppIntents

// The buttons of the widgets (iOS 17+). This file is compiled into BOTH the
// app and the widget extension: the extension needs the types for
// `Button(intent:)`, the app runs them.
//
// They are `AudioPlaybackIntent`s, so the system performs them in the app
// process (launching it in the background if it is not running) and does not
// bring the app to the front. `perform` hands the command to
// WidgetCommandBridge, which sends it to Dart (lib/data/widget/widget_commands.dart),
// where it acts on the same player as the lock-screen buttons.

@available(iOS 17.0, *)
struct WidgetTogglePlayPauseIntent: AudioPlaybackIntent {
  static var title: LocalizedStringResource = "widget.intent.toggle"
  static var isDiscoverable: Bool = false

  func perform() async throws -> some IntentResult {
    #if !WIDGET_EXTENSION
      await WidgetCommandBridge.shared.run("toggle")
    #endif
    return .result()
  }
}

@available(iOS 17.0, *)
struct WidgetSkipForwardIntent: AudioPlaybackIntent {
  static var title: LocalizedStringResource = "widget.intent.skipForward"
  static var isDiscoverable: Bool = false

  func perform() async throws -> some IntentResult {
    #if !WIDGET_EXTENSION
      await WidgetCommandBridge.shared.run("skip_forward")
    #endif
    return .result()
  }
}
