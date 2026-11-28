import 'package:blackholecast/app/platform_services.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('platformServicesFor', () {
    test('iOS: native engine, background refresh, quick actions, intents, '
        'window controls; no widgets', () {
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
      );
      expect(platformServicesFor(TargetPlatform.iOS), s);
    });

    test(
      'Android: standard engine effects, refresh, quick actions, widgets',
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
        );
        expect(platformServicesFor(TargetPlatform.android), s);
      },
    );

    test('macOS: plain just_audio, everything platform-specific off', () {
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
      );
      expect(platformServicesFor(TargetPlatform.macOS), s);
    });

    test('Windows, Linux and Fuchsia have no platform services yet', () {
      for (final p in [
        TargetPlatform.windows,
        TargetPlatform.linux,
        TargetPlatform.fuchsia,
      ]) {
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
          ),
          reason: '$p',
        );
      }
    });
  });
}
