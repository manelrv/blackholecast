import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, immutable;

/// Which platform-specific services the app starts on a platform.
///
/// Everything here has a native side that exists only on some platforms
/// (the local audio engine, `workmanager`, `quick_actions`, App Intents, the
/// iPadOS window controls, `home_widget`). Where a flag is false the service
/// is not created, so no platform channel is called and nothing throws
/// `MissingPluginException`. Linux and Windows have the desktop window, their
/// own header bar and the Ctrl shortcuts.
@immutable
class PlatformServices {
  const PlatformServices({
    required this.nativeAudioEngine,
    required this.androidEffects,
    required this.backgroundRefresh,
    required this.quickActions,
    required this.appIntents,
    required this.windowControls,
    required this.homeWidget,
    required this.desktopWindow,
    required this.menuBar,
    required this.unifiedTitleBar,
    required this.onDeviceTranscription,
    this.autoTranscription = false,
    this.lowBatteryGate = false,
    this.clientDecorations = false,
    this.ctrlShortcuts = false,
    this.openedFiles = false,
    this.launchArguments = false,
    this.shareLinks = false,
    this.fileDrop = false,
    this.shareIntake = false,
    this.watchedFolder = false,
    this.carPlay = false,
    this.batteryGuide = false,
    this.supportLink = false,
  });

  /// The local Swift audio engine (iOS): effects on downloaded episodes.
  final bool nativeAudioEngine;

  /// The Android effects of the standard engine (silence skipping, boost).
  final bool androidEffects;

  /// Periodic feed refresh while the app is closed (`workmanager`), and the
  /// new-episode notification that only it posts.
  final bool backgroundRefresh;

  /// Launcher shortcuts and Home Screen quick actions (`quick_actions`).
  final bool quickActions;

  /// Siri and Shortcuts app bridge (iOS App Intents).
  final bool appIntents;

  /// The iPadOS window controls query.
  final bool windowControls;

  /// The home-screen widgets (Android; iOS WidgetKit extension).
  final bool homeWidget;

  /// The native desktop window (macOS, Linux, Windows): player-only shrink,
  /// keep on top, and on Linux and Windows minimize, maximize, full screen and
  /// close.
  final bool desktopWindow;

  /// The native menu bar with keyboard shortcuts (macOS).
  final bool menuBar;

  /// The shell's own top bar over the whole window: on macOS (T3d) under a
  /// transparent title bar, on Linux and Windows ([clientDecorations]) as the
  /// only one.
  final bool unifiedTitleBar;

  /// "Transcribe this episode" on the device (whisper.cpp, D34): the entries
  /// in the player, the transcript sheet's generate flow and the model rows
  /// in Settings. On iOS, Android (checked on a Redmi 13C: slow, so the app
  /// measures the speed and warns, see `transcription_speed.dart`), macOS and
  /// Linux (CPU only, audio decoded with the system FFmpeg). Transcripts from the feed, and ones already generated, work wherever this
  /// is false.
  final bool onDeviceTranscription;

  /// The automatic transcription queue (D35, S7): the desktop downloads the
  /// audio of the new episodes of the chosen podcasts, transcribes them and
  /// deletes the audio, while the app is open. macOS and Linux only;
  /// elsewhere the queue is inert.
  final bool autoTranscription;

  /// The automatic queue waits while the battery is low (D50): under 20 %
  /// and not charging, or Low Power Mode. macOS only, the one platform with a
  /// reader (`blackholecast/battery`); Linux and Windows never wait, and the
  /// phones have no automatic transcription.
  final bool lowBatteryGate;

  /// Client-side decorations (Linux, S4, and Windows, S10, of
  /// `odd/tasks/desktop-windows-linux.md`): the native window has no title
  /// bar, so the top bar draws the ☰ app menu and the minimize, maximize and
  /// close buttons (Windows-style on Windows), and moves the window.
  final bool clientDecorations;

  /// Keyboard shortcuts with Ctrl instead of the macOS menu bar's Cmd (Linux,
  /// Windows):
  /// destinations, search, the Ctrl+K action palette, F10 and F11.
  final bool ctrlShortcuts;

  /// `.opml` files opened with the app from outside (Files, Finder, file
  /// managers) reach it through the `blackholecast/opml_open` channel (iOS,
  /// macOS, Android), or as command-line arguments through
  /// [launchArguments] (Windows, Linux).
  final bool openedFiles;

  /// The runner hands the app its command-line arguments, and those of a
  /// second launch it forwards to the running instance, through the
  /// `blackholecast/desktop_open` channel (Windows, Linux): how a
  /// double-clicked `.opml` file and a `blackholecast://` link arrive there.
  final bool launchArguments;

  /// Share links (`https://share.blackholecast.com/<code>`, and
  /// `blackholecast://share/<code>`) opened with the app reach it through the
  /// `blackholecast/share_open` channel (iOS, Android, macOS), or as a
  /// command-line argument through [launchArguments] (Windows, Linux: only the
  /// `blackholecast://` form, which the share page's Open button uses).
  final bool shareLinks;

  /// Audio files dragged onto the window reach My files through the
  /// `blackholecast/file_drop` channel, and My files shows its drop zone
  /// (T6 of `odd/tasks/i42-local-audio.md`). macOS, Windows and Linux; a
  /// dropped `.opml` or `.zip` is routed by Dart on Windows and Linux (macOS
  /// native does it).
  final bool fileDrop;

  /// Audio opened with the app or shared to it from other apps ("Open with",
  /// the share sheet) goes into My files: iOS and Android.
  final bool shareIntake;

  /// A folder the user chose is watched and its new audio added to My files
  /// (Settings > Storage): Android only, through the document tree picker.
  final bool watchedFolder;

  /// The CarPlay browse channel (`blackholecast/carplay`, iOS only): the
  /// native CarPlay templates read the Android Auto tree through it.
  final bool carPlay;

  /// The Settings > Playback row that explains how to exclude the app from
  /// the phone's battery saving (some Android makers close background apps).
  /// Android only: iOS and the desktop have no such behaviour to work around.
  final bool batteryGuide;

  /// The About row "Support the project" that opens the Ko-fi page in the
  /// browser (donations, S5 of `odd/tasks/donations.md`). Windows and Linux
  /// only: hidden on Android for the launch, and on iOS and macOS.
  final bool supportLink;

  /// Whether an audio engine applies silence trimming and voice boost (iOS,
  /// macOS and Android); elsewhere the rows that set them are not shown.
  bool get hasAudioEffects => nativeAudioEngine || androidEffects;

  @override
  bool operator ==(Object other) =>
      other is PlatformServices &&
      other.nativeAudioEngine == nativeAudioEngine &&
      other.androidEffects == androidEffects &&
      other.backgroundRefresh == backgroundRefresh &&
      other.quickActions == quickActions &&
      other.appIntents == appIntents &&
      other.windowControls == windowControls &&
      other.homeWidget == homeWidget &&
      other.desktopWindow == desktopWindow &&
      other.menuBar == menuBar &&
      other.unifiedTitleBar == unifiedTitleBar &&
      other.onDeviceTranscription == onDeviceTranscription &&
      other.autoTranscription == autoTranscription &&
      other.lowBatteryGate == lowBatteryGate &&
      other.clientDecorations == clientDecorations &&
      other.ctrlShortcuts == ctrlShortcuts &&
      other.openedFiles == openedFiles &&
      other.launchArguments == launchArguments &&
      other.shareLinks == shareLinks &&
      other.fileDrop == fileDrop &&
      other.shareIntake == shareIntake &&
      other.watchedFolder == watchedFolder &&
      other.carPlay == carPlay &&
      other.batteryGuide == batteryGuide &&
      other.supportLink == supportLink;

  @override
  int get hashCode => Object.hashAll([
    nativeAudioEngine,
    androidEffects,
    backgroundRefresh,
    quickActions,
    appIntents,
    windowControls,
    homeWidget,
    desktopWindow,
    menuBar,
    unifiedTitleBar,
    onDeviceTranscription,
    autoTranscription,
    lowBatteryGate,
    clientDecorations,
    ctrlShortcuts,
    openedFiles,
    launchArguments,
    shareLinks,
    fileDrop,
    shareIntake,
    watchedFolder,
    carPlay,
    batteryGuide,
    supportLink,
  ]);
}

/// The services of [platform].
PlatformServices platformServicesFor(TargetPlatform platform) {
  final ios = platform == TargetPlatform.iOS;
  final android = platform == TargetPlatform.android;
  // Linux and Windows: no menu bar, so the app draws its own header bar.
  final pcDesktop =
      platform == TargetPlatform.linux || platform == TargetPlatform.windows;
  final desktop = pcDesktop || platform == TargetPlatform.macOS;
  return PlatformServices(
    nativeAudioEngine: ios || platform == TargetPlatform.macOS,
    androidEffects: android,
    backgroundRefresh: ios || android,
    quickActions: ios || android,
    appIntents: ios,
    windowControls: ios,
    homeWidget: ios || android,
    desktopWindow: desktop,
    menuBar: platform == TargetPlatform.macOS,
    unifiedTitleBar: desktop,
    onDeviceTranscription:
        ios || android || platform == TargetPlatform.macOS || pcDesktop,
    autoTranscription: platform == TargetPlatform.macOS || pcDesktop,
    lowBatteryGate: platform == TargetPlatform.macOS,
    clientDecorations: pcDesktop,
    ctrlShortcuts: pcDesktop,
    openedFiles:
        ios || android || platform == TargetPlatform.macOS || pcDesktop,
    launchArguments: pcDesktop,
    shareLinks: ios || android || platform == TargetPlatform.macOS || pcDesktop,
    fileDrop: platform == TargetPlatform.macOS || pcDesktop,
    shareIntake: ios || android,
    watchedFolder: android,
    carPlay: ios,
    batteryGuide: android,
    supportLink: pcDesktop,
  );
}

/// The name of [platform] in the sync API (`macos`, `ios`, `android`,
/// `windows` or `linux`), null for a platform the API does not know.
String? syncPlatformName(TargetPlatform platform) => switch (platform) {
  TargetPlatform.macOS => 'macos',
  TargetPlatform.iOS => 'ios',
  TargetPlatform.android => 'android',
  TargetPlatform.windows => 'windows',
  TargetPlatform.linux => 'linux',
  TargetPlatform.fuchsia => null,
};

/// The services of the platform the app runs on.
PlatformServices get currentPlatformServices =>
    platformServicesFor(defaultTargetPlatform);
