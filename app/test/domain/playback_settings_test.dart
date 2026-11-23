import 'package:blackholecast/domain/playback_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('defaults are 1.0x, 15 s back and 30 s forward', () {
    const s = PlaybackSettings();
    expect(s.speed, 1.0);
    expect(s.skipBack, 15);
    expect(s.skipForward, 30);
    expect(s.skipBackDuration, const Duration(seconds: 15));
    expect(s.skipForwardDuration, const Duration(seconds: 30));
  });

  test('the allowed skip options are those of the spec', () {
    expect(skipBackOptions, [5, 10, 15, 30, 45, 60]);
    expect(skipForwardOptions, [10, 15, 30, 45, 60, 90]);
    expect(speedPresets, [0.8, 1.0, 1.2, 1.5, 2.0]);
  });

  test('normalizeSpeed clamps to 0.5-3.0 and rounds to 0.1 steps', () {
    expect(normalizeSpeed(0.1), 0.5);
    expect(normalizeSpeed(5), 3.0);
    expect(normalizeSpeed(1.26), 1.3);
    expect(normalizeSpeed(1.24), 1.2);
    expect(normalizeSpeed(0.5), 0.5);
    expect(normalizeSpeed(3.0), 3.0);
    expect(normalizeSpeed(double.nan), 1.0);
  });

  test('settings compare by value', () {
    expect(
      const PlaybackSettings(speed: 1.5),
      const PlaybackSettings(speed: 1.5),
    );
    expect(
      const PlaybackSettings().hashCode,
      const PlaybackSettings().hashCode,
    );
    expect(
      const PlaybackSettings(speed: 1.5) == const PlaybackSettings(),
      isFalse,
    );
  });

  test('the queue settings default to autoplay on and skipping seconds', () {
    const s = PlaybackSettings();
    expect(s.autoplayQueue, isTrue);
    expect(s.headsetButtons, HeadsetButtonsMode.skip);
  });

  test('continue with the podcast defaults to on and copyWith changes it', () {
    const s = PlaybackSettings();
    expect(s.continueWithPodcast, isTrue);
    final changed = s.copyWith(continueWithPodcast: false);
    expect(changed.continueWithPodcast, isFalse);
    expect(changed.autoplayQueue, isTrue);
    expect(changed, isNot(s));
    expect(changed, const PlaybackSettings(continueWithPodcast: false));
    expect(
      changed.hashCode,
      const PlaybackSettings(continueWithPodcast: false).hashCode,
    );
  });

  test('copyWith changes the queue settings and compares by value', () {
    final changed = const PlaybackSettings().copyWith(
      autoplayQueue: false,
      headsetButtons: HeadsetButtonsMode.episode,
    );
    expect(changed.autoplayQueue, isFalse);
    expect(changed.headsetButtons, HeadsetButtonsMode.episode);
    expect(changed.speed, 1.0);
    expect(changed, isNot(const PlaybackSettings()));
    expect(
      changed,
      const PlaybackSettings(
        autoplayQueue: false,
        headsetButtons: HeadsetButtonsMode.episode,
      ),
    );
  });

  test('the download setting defaults to Wi-Fi only', () {
    const s = PlaybackSettings();
    expect(s.allowMobileData, isFalse);
    final changed = s.copyWith(allowMobileData: true);
    expect(changed.allowMobileData, isTrue);
    expect(changed, isNot(s));
    expect(changed, const PlaybackSettings(allowMobileData: true));
  });
}
