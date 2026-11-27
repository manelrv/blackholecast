import AppIntents

// The four shortcut actions of D29 as App Intents (iOS 16+, no entitlement).
// The ids match `ShortcutAction.id` in lib/domain/shortcuts.dart. Each intent
// opens the app and hands its id to ShortcutBridge.

@available(iOS 16.0, *)
struct ResumeListeningIntent: AppIntent {
  static var title: LocalizedStringResource = "Continue listening"
  static var description = IntentDescription("Resume the last episode you started.")
  static var openAppWhenRun: Bool = true

  @MainActor
  func perform() async throws -> some IntentResult {
    ShortcutBridge.shared.run("resume")
    return .result()
  }
}

@available(iOS 16.0, *)
struct OpenUpNextIntent: AppIntent {
  static var title: LocalizedStringResource = "Up Next"
  static var description = IntentDescription("Open your queue.")
  static var openAppWhenRun: Bool = true

  @MainActor
  func perform() async throws -> some IntentResult {
    ShortcutBridge.shared.run("up_next")
    return .result()
  }
}

@available(iOS 16.0, *)
struct OpenNewEpisodesIntent: AppIntent {
  static var title: LocalizedStringResource = "New episodes"
  static var description = IntentDescription("Open the new episodes of your podcasts.")
  static var openAppWhenRun: Bool = true

  @MainActor
  func perform() async throws -> some IntentResult {
    ShortcutBridge.shared.run("new_episodes")
    return .result()
  }
}

@available(iOS 16.0, *)
struct OpenSearchIntent: AppIntent {
  static var title: LocalizedStringResource = "Search"
  static var description = IntentDescription("Search for podcasts and episodes.")
  static var openAppWhenRun: Bool = true

  @MainActor
  func perform() async throws -> some IntentResult {
    ShortcutBridge.shared.run("search")
    return .result()
  }
}

@available(iOS 16.0, *)
struct BlackholeCastShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: ResumeListeningIntent(),
      phrases: [
        "Continue listening in \(.applicationName)",
        "Resume \(.applicationName)",
      ],
      shortTitle: "Continue listening",
      systemImageName: "play.circle"
    )
    AppShortcut(
      intent: OpenUpNextIntent(),
      phrases: [
        "Open the \(.applicationName) queue",
        "Up Next in \(.applicationName)",
      ],
      shortTitle: "Up Next",
      systemImageName: "list.bullet"
    )
    AppShortcut(
      intent: OpenNewEpisodesIntent(),
      phrases: [
        "New episodes in \(.applicationName)",
        "Open new episodes in \(.applicationName)",
      ],
      shortTitle: "New episodes",
      systemImageName: "sparkles"
    )
    AppShortcut(
      intent: OpenSearchIntent(),
      phrases: [
        "Search in \(.applicationName)",
        "Search \(.applicationName)",
      ],
      shortTitle: "Search",
      systemImageName: "magnifyingglass"
    )
  }
}
