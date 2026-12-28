import 'package:blackholecast/app/platform_services.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('platformServicesFor', () {
    test('iOS: native engine, background refresh, quick actions, intents, '
        'window controls, on-device transcription, widgets', () {
      const s = PlatformServices(
        nativeAudioEngine: true,
        androidEffects: false,
        backgroundRefresh: true,
        quickActions: true,
        appIntents: true,
        windowControls: true,
        homeWidget: true,
        desktopWindow: false,
        menuBar: false,
        unifiedTitleBar: false,
        onDeviceTranscription: true,
        openedFiles: true,
        shareLinks: true,
        shareIntake: true,
        carPlay: true,
      );
      expect(platformServicesFor(TargetPlatform.iOS), s);
    });

    test(
      'Android: standard engine effects, refresh, quick actions, widgets; '
      'on-device transcription (tested on a Redmi 13C), automatic stays off',
      () {
        const s = PlatformServices(
          nativeAudioEngine: false,
          androidEffects: true,
          backgroundRefresh: true,
          quickActions: true,
          appIntents: false,
          windowControls: false,
          homeWidget: true,
          desktopWindow: false,
          menuBar: false,
          unifiedTitleBar: false,
          onDeviceTranscription: true,
          openedFiles: true,
          shareLinks: true,
          shareIntake: true,
          watchedFolder: true,
          batteryGuide: true,
        );
        expect(platformServicesFor(TargetPlatform.android), s);
      },
    );

    test('macOS: native engine, desktop window, on-device and automatic '
        'transcription', () {
      const s = PlatformServices(
        nativeAudioEngine: true,
        androidEffects: false,
        backgroundRefresh: false,
        quickActions: false,
        appIntents: false,
        windowControls: false,
        homeWidget: false,
        desktopWindow: true,
        menuBar: true,
        unifiedTitleBar: true,
        onDeviceTranscription: true,
        autoTranscription: true,
        lowBatteryGate: true,
        openedFiles: true,
        shareLinks: true,
        fileDrop: true,
      );
      expect(platformServicesFor(TargetPlatform.macOS), s);
    });

    test('.opml files opened from the OS reach the app on every platform '
        'but Fuchsia; the command-line route is Windows and Linux only', () {
      for (final p in TargetPlatform.values) {
        final pc = p == TargetPlatform.linux || p == TargetPlatform.windows;
        expect(platformServicesFor(p).launchArguments, pc, reason: '$p');
        expect(
          platformServicesFor(p).openedFiles,
          p != TargetPlatform.fuchsia,
          reason: '$p',
        );
      }
    });

    test('share links reach the app on every platform but Fuchsia', () {
      for (final p in TargetPlatform.values) {
        expect(
          platformServicesFor(p).shareLinks,
          p != TargetPlatform.fuchsia,
          reason: '$p',
        );
      }
    });

    test('the low-battery gate of automatic transcription is real on macOS '
        'only (D50): never on Linux, Windows or the phones', () {
      for (final p in TargetPlatform.values) {
        expect(
          platformServicesFor(p).lowBatteryGate,
          p == TargetPlatform.macOS,
          reason: '$p',
        );
      }
    });

    test('automatic transcription is on for the desktops (macOS, Linux, '
        'Windows) only', () {
      for (final p in TargetPlatform.values) {
        expect(
          platformServicesFor(p).autoTranscription,
          p == TargetPlatform.macOS ||
              p == TargetPlatform.linux ||
              p == TargetPlatform.windows,
          reason: '$p',
        );
      }
    });

    test('Linux: plain just_audio on libmpv, desktop window with its own '
        'header bar and Ctrl shortcuts, on-device and automatic '
        'transcription; no menu bar, no background refresh', () {
      const s = PlatformServices(
        nativeAudioEngine: false,
        androidEffects: false,
        backgroundRefresh: false,
        quickActions: false,
        appIntents: false,
        windowControls: false,
        homeWidget: false,
        desktopWindow: true,
        menuBar: false,
        unifiedTitleBar: true,
        onDeviceTranscription: true,
        autoTranscription: true,
        clientDecorations: true,
        ctrlShortcuts: true,
        openedFiles: true,
        launchArguments: true,
        shareLinks: true,
        fileDrop: true,
        supportLink: true,
      );
      expect(platformServicesFor(TargetPlatform.linux), s);
    });

    test('Windows: plain just_audio on Media Foundation, desktop window with '
        'its own header bar and Ctrl shortcuts, on-device and automatic '
        'transcription; no menu bar, no background refresh', () {
      const s = PlatformServices(
        nativeAudioEngine: false,
        androidEffects: false,
        backgroundRefresh: false,
        quickActions: false,
        appIntents: false,
        windowControls: false,
        homeWidget: false,
        desktopWindow: true,
        menuBar: false,
        unifiedTitleBar: true,
        onDeviceTranscription: true,
        autoTranscription: true,
        clientDecorations: true,
        ctrlShortcuts: true,
        openedFiles: true,
        launchArguments: true,
        shareLinks: true,
        fileDrop: true,
        supportLink: true,
      );
      expect(platformServicesFor(TargetPlatform.windows), s);
    });

    test('only Linux and Windows draw their own window buttons and use Ctrl '
        'shortcuts: macOS keeps its menu bar and Cmd', () {
      for (final p in TargetPlatform.values) {
        final services = platformServicesFor(p);
        final own = p == TargetPlatform.linux || p == TargetPlatform.windows;
        expect(services.clientDecorations, own, reason: '$p');
        expect(services.ctrlShortcuts, own, reason: '$p');
      }
    });

    test('the CarPlay channel exists only on iOS', () {
      for (final p in TargetPlatform.values) {
        expect(
          platformServicesFor(p).carPlay,
          p == TargetPlatform.iOS,
          reason: '$p',
        );
      }
    });

    test('audio effects (silence trimming, voice boost) on iOS, macOS and '
        'Android only', () {
      for (final p in TargetPlatform.values) {
        expect(
          platformServicesFor(p).hasAudioEffects,
          p == TargetPlatform.iOS ||
              p == TargetPlatform.macOS ||
              p == TargetPlatform.android,
          reason: '$p',
        );
      }
    });

    test('the native engine (the effects router) is on iOS and macOS only', () {
      for (final p in TargetPlatform.values) {
        expect(
          platformServicesFor(p).nativeAudioEngine,
          p == TargetPlatform.iOS || p == TargetPlatform.macOS,
          reason: '$p',
        );
      }
    });

    test('Fuchsia has no platform services', () {
      expect(
        platformServicesFor(TargetPlatform.fuchsia),
        const PlatformServices(
          nativeAudioEngine: false,
          androidEffects: false,
          backgroundRefresh: false,
          quickActions: false,
          appIntents: false,
          windowControls: false,
          homeWidget: false,
          desktopWindow: false,
          menuBar: false,
          unifiedTitleBar: false,
          onDeviceTranscription: false,
        ),
      );
    });
  });

  test('audio shared or opened into My files: iOS and Android only; a watched '
      'folder: Android only', () {
    for (final p in TargetPlatform.values) {
      final s = platformServicesFor(p);
      expect(
        s.shareIntake,
        p == TargetPlatform.iOS || p == TargetPlatform.android,
        reason: '$p',
      );
      expect(s.watchedFolder, p == TargetPlatform.android, reason: '$p');
    }
  });

  test('the battery guidance is Android only', () {
    for (final p in TargetPlatform.values) {
      expect(
        platformServicesFor(p).batteryGuide,
        p == TargetPlatform.android,
        reason: '$p',
      );
    }
  });

  test('the support link (donations, S5) is Windows and Linux only', () {
    for (final p in TargetPlatform.values) {
      expect(
        platformServicesFor(p).supportLink,
        p == TargetPlatform.windows || p == TargetPlatform.linux,
        reason: '$p',
      );
    }
  });
}
