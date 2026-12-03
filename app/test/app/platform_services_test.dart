import 'package:blackholecast/app/platform_services.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('platformServicesFor', () {
    test('iOS: native engine, background refresh, quick actions, intents, '
        'window controls, on-device transcription; no widgets', () {
      const s = PlatformServices(
        nativeAudioEngine: true,
        androidEffects: false,
        backgroundRefresh: true,
        quickActions: true,
        appIntents: true,
        windowControls: true,
        homeWidget: false,
        desktopWindow: false,
        menuBar: false,
        unifiedTitleBar: false,
        onDeviceTranscription: true,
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
        );
        expect(platformServicesFor(TargetPlatform.android), s);
      },
    );

    test('macOS: plain just_audio, desktop window, on-device and automatic '
        'transcription', () {
      const s = PlatformServices(
        nativeAudioEngine: false,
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
      );
      expect(platformServicesFor(TargetPlatform.macOS), s);
    });

    test('automatic transcription is on for the desktops (macOS, Linux) '
        'only', () {
      for (final p in TargetPlatform.values) {
        expect(
          platformServicesFor(p).autoTranscription,
          p == TargetPlatform.macOS || p == TargetPlatform.linux,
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
      );
      expect(platformServicesFor(TargetPlatform.linux), s);
    });

    test('only Linux draws its own window buttons and uses Ctrl shortcuts: '
        'macOS keeps its menu bar and Cmd', () {
      for (final p in TargetPlatform.values) {
        final services = platformServicesFor(p);
        expect(
          services.clientDecorations,
          p == TargetPlatform.linux,
          reason: '$p',
        );
        expect(services.ctrlShortcuts, p == TargetPlatform.linux, reason: '$p');
      }
    });

    test('audio effects (silence trimming, voice boost) only on iOS and '
        'Android', () {
      for (final p in TargetPlatform.values) {
        expect(
          platformServicesFor(p).hasAudioEffects,
          p == TargetPlatform.iOS || p == TargetPlatform.android,
          reason: '$p',
        );
      }
    });

    test('Windows and Fuchsia have no platform services yet', () {
      for (final p in [TargetPlatform.windows, TargetPlatform.fuchsia]) {
        expect(
          platformServicesFor(p),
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
          reason: '$p',
        );
      }
    });
  });
}
