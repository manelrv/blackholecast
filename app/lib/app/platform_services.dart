import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, immutable;

/// Which platform-specific services the app starts on a platform.
///
/// Everything here has a native side that exists only on some platforms
/// (the local audio engine, `workmanager`, `quick_actions`, App Intents, the
/// iPadOS window controls, `home_widget`). Where a flag is false the service
/// is not created, so no platform channel is called and nothing throws
/// `MissingPluginException`. Windows runs with every flag false until it gets
/// its own implementation; Linux has only the desktop window.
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

  /// The home-screen widget (Android).
  final bool homeWidget;

  /// The native desktop window (macOS, Linux): player-only shrink, keep on
  /// top. On Linux the channel has no native side yet (slice 1b), and the
  /// Dart side ignores the missing plugin: the window keeps its size.
  final bool desktopWindow;

  /// The native menu bar with keyboard shortcuts (macOS).
  final bool menuBar;

  /// The unified title bar (macOS, T3d): the window content runs under a
  /// transparent title bar and the shell draws its own top bar there.
  final bool unifiedTitleBar;

  /// "Transcribe this episode" on the device (whisper.cpp, D34): the entries
  /// in the player, the transcript sheet's generate flow and the model rows
  /// in Settings. On iOS, Android (checked on a Redmi 13C: slow, so the app
  /// measures the speed and warns, see `transcription_speed.dart`) and macOS.
  /// Transcripts from the feed, and ones already generated, work wherever this
  /// is false.
  final bool onDeviceTranscription;

  /// The automatic transcription queue (D35, S7): the Mac downloads the
  /// audio of the new episodes of the chosen podcasts, transcribes them and
  /// deletes the audio. macOS only; elsewhere the queue is inert.
  final bool autoTranscription;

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
      other.autoTranscription == autoTranscription;

  @override
  int get hashCode => Object.hash(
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
  );
}

/// The services of [platform].
PlatformServices platformServicesFor(TargetPlatform platform) {
  final ios = platform == TargetPlatform.iOS;
  final android = platform == TargetPlatform.android;
  return PlatformServices(
    nativeAudioEngine: ios,
    androidEffects: android,
    backgroundRefresh: ios || android,
    quickActions: ios || android,
    appIntents: ios,
    windowControls: ios,
    homeWidget: android,
    desktopWindow:
        platform == TargetPlatform.macOS || platform == TargetPlatform.linux,
    menuBar: platform == TargetPlatform.macOS,
    unifiedTitleBar: platform == TargetPlatform.macOS,
    onDeviceTranscription: ios || android || platform == TargetPlatform.macOS,
    autoTranscription: platform == TargetPlatform.macOS,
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
