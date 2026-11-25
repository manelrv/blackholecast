import 'package:blackholecast/domain/episode_player.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('trimmed starts at zero and copyWith sets and keeps it', () {
    expect(PlaybackState.idle.trimmed, Duration.zero);
    final s = PlaybackState.idle.copyWith(trimmed: const Duration(seconds: 4));
    expect(s.trimmed, const Duration(seconds: 4));
    expect(s.copyWith(speed: 1.5).trimmed, const Duration(seconds: 4));
  });

  test('idle state has no episode and is not playing or loading', () {
    const s = PlaybackState.idle;
    expect(s.podcast, isNull);
    expect(s.episode, isNull);
    expect(s.playing, isFalse);
    expect(s.loading, isFalse);
    expect(s.position, Duration.zero);
    expect(s.duration, isNull);
    expect(s.error, isNull);
    expect(s.speed, 1.0);
  });

  test('copyWith sets the speed and keeps it otherwise', () {
    final s = PlaybackState.idle.copyWith(speed: 1.5);
    expect(s.speed, 1.5);
    expect(s.copyWith(playing: true).speed, 1.5);
  });

  test('copyWith changes only the given fields and can clear the error', () {
    final s = PlaybackState.idle.copyWith(
      playing: true,
      error: 'boom',
      duration: const Duration(seconds: 9),
    );
    expect(s.playing, isTrue);
    expect(s.error, 'boom');
    final t = s.copyWith(
      clearError: true,
      position: const Duration(seconds: 2),
    );
    expect(t.error, isNull);
    expect(t.playing, isTrue);
    expect(t.duration, const Duration(seconds: 9));
    expect(t.position, const Duration(seconds: 2));
  });

  group('skipBy', () {
    const total = Duration(minutes: 10);
    test('moves within range', () {
      expect(
        skipBy(const Duration(minutes: 1), const Duration(seconds: 30), total),
        const Duration(minutes: 1, seconds: 30),
      );
    });
    test('clamps to zero near the start', () {
      expect(
        skipBy(const Duration(seconds: 5), const Duration(seconds: -15), total),
        Duration.zero,
      );
    });
    test('clamps to the duration near the end', () {
      expect(
        skipBy(
          const Duration(minutes: 9, seconds: 50),
          const Duration(seconds: 30),
          total,
        ),
        total,
      );
    });
    test('without a duration only clamps at zero', () {
      expect(
        skipBy(const Duration(seconds: 5), const Duration(seconds: 30), null),
        const Duration(seconds: 35),
      );
      expect(
        skipBy(const Duration(seconds: 5), const Duration(seconds: -15), null),
        Duration.zero,
      );
    });
  });
}
