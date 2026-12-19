import 'package:blackholecast/domain/playback_effects.dart';
import 'package:blackholecast/domain/podcast_effects.dart';
import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_podcast_playback_settings_repository.dart';

/// The effects of the playing podcast: its override, else the global ones
/// (listen-better, S2/S3).
void main() {
  final feedA = Uri.parse('https://a.test/feed');
  final feedB = Uri.parse('https://b.test/feed');

  late InMemoryPlaybackEffects global;
  late FakePodcastPlaybackSettingsRepository settings;
  late PodcastEffects effects;
  late List<PlaybackEffects> seen;

  setUp(() {
    global = InMemoryPlaybackEffects(
      const PlaybackEffects(trim: TrimLevel.medium, boost: true),
    );
    settings = FakePodcastPlaybackSettingsRepository();
    effects = PodcastEffects(global: global, settings: settings);
    seen = [];
    effects.changes.listen(seen.add);
    addTearDown(effects.dispose);
  });

  const globalFx = PlaybackEffects(trim: TrimLevel.medium, boost: true);

  test('before any podcast is followed the effects are the global ones', () {
    expect(effects.current, globalFx);
  });

  test('a podcast without overrides follows the global effects', () async {
    await effects.follow(feedA);
    expect(effects.current, globalFx);
    expect(seen, isEmpty);
  });

  test('an override wins over the global value, field by field', () async {
    settings.seed(
      feedA,
      const PodcastPlaybackSettings(trimLevel: TrimLevel.off),
    );
    await effects.follow(feedA);
    expect(effects.current, const PlaybackEffects(boost: true));
    settings.seed(
      feedA,
      const PodcastPlaybackSettings(
        trimLevel: TrimLevel.strong,
        voiceBoost: false,
      ),
    );
    await pumpEventQueue();
    expect(effects.current, const PlaybackEffects(trim: TrimLevel.strong));
  });

  test('the effects are ready when follow completes', () async {
    settings.seed(feedA, const PodcastPlaybackSettings(voiceBoost: false));
    await effects.follow(feedA);
    expect(effects.current.boost, isFalse);
  });

  test('changing the override of the followed podcast emits the new '
      'effects', () async {
    await effects.follow(feedA);
    await settings.setTrimLevel(feedA, TrimLevel.light);
    await pumpEventQueue();
    expect(seen, [const PlaybackEffects(trim: TrimLevel.light, boost: true)]);
    await settings.setTrimLevel(feedA, null);
    await pumpEventQueue();
    expect(seen.last, globalFx);
  });

  test('the override of another podcast changes nothing', () async {
    await effects.follow(feedA);
    await settings.setTrimLevel(feedB, TrimLevel.off);
    await pumpEventQueue();
    expect(effects.current, globalFx);
    expect(seen, isEmpty);
  });

  test('a change that leaves the effects the same emits nothing', () async {
    await effects.follow(feedA);
    await settings.setSpeed(feedA, 1.5);
    await settings.setTrimLevel(feedA, TrimLevel.medium);
    await pumpEventQueue();
    expect(seen, isEmpty);
  });

  test(
    'a global change shows through where the podcast has no override',
    () async {
      settings.seed(
        feedA,
        const PodcastPlaybackSettings(trimLevel: TrimLevel.off),
      );
      await effects.follow(feedA);
      await global.setBoost(false);
      await pumpEventQueue();
      expect(effects.current, PlaybackEffects.none);
      await global.setTrim(TrimLevel.strong);
      await pumpEventQueue();
      // Trim is the podcast's own, so the global trim change is invisible.
      expect(effects.current, PlaybackEffects.none);
      expect(seen.last, PlaybackEffects.none);
      expect(seen, hasLength(2), reason: 'the trim change was invisible');
    },
  );

  test(
    'following another podcast switches and stops watching the old one',
    () async {
      settings.seed(
        feedA,
        const PodcastPlaybackSettings(trimLevel: TrimLevel.off),
      );
      settings.seed(feedB, const PodcastPlaybackSettings(voiceBoost: false));
      await effects.follow(feedA);
      expect(settings.activeWatchers, 1);
      await effects.follow(feedB);
      expect(settings.activeWatchers, 1);
      expect(
        effects.current,
        const PlaybackEffects(trim: TrimLevel.medium, boost: false),
      );
      await pumpEventQueue();
      expect(seen.last, effects.current);
    },
  );

  test('following the same podcast again watches it once', () async {
    await effects.follow(feedA);
    await effects.follow(feedA);
    expect(settings.activeWatchers, 1);
  });

  test('following nothing goes back to the global effects', () async {
    settings.seed(
      feedA,
      const PodcastPlaybackSettings(trimLevel: TrimLevel.off),
    );
    await effects.follow(feedA);
    await effects.follow(null);
    expect(effects.current, globalFx);
    expect(settings.activeWatchers, 0);
  });

  test('dispose stops watching', () async {
    await effects.follow(feedA);
    await effects.dispose();
    expect(settings.activeWatchers, 0);
  });
  group('a follow that is replaced before its first value', () {
    test(
      'completes, so nobody waits for a podcast no longer followed',
      () async {
        final first = effects.follow(feedA);
        final second = effects.follow(feedB);
        await first.timeout(const Duration(seconds: 2));
        await second.timeout(const Duration(seconds: 2));
        expect(effects.current, globalFx);
      },
    );

    test('following nothing completes it too', () async {
      final first = effects.follow(feedA);
      final second = effects.follow(null);
      await first.timeout(const Duration(seconds: 2));
      await second;
    });

    test('dispose completes it', () async {
      final first = effects.follow(feedA);
      await effects.dispose();
      await first.timeout(const Duration(seconds: 2));
    });

    test(
      'the replaced podcast never overrides the one that is followed',
      () async {
        settings.seed(feedA, const PodcastPlaybackSettings(voiceBoost: false));
        final first = effects.follow(feedA);
        final second = effects.follow(feedB);
        await Future.wait([first, second]);
        await pumpEventQueue();
        expect(effects.current, globalFx);
      },
    );
  });
}
