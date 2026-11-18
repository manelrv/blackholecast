import 'package:blackholecast/data/player/playback_mapping.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

void main() {
  const base = PlaybackState.idle;

  group('applyProcessing', () {
    test('loading and buffering set loading', () {
      for (final p in [ProcessingState.loading, ProcessingState.buffering]) {
        expect(
          applyProcessing(base, playing: true, processing: p).loading,
          isTrue,
        );
      }
    });
    test('ready is not loading and keeps playing', () {
      final s = applyProcessing(
        base,
        playing: true,
        processing: ProcessingState.ready,
      );
      expect(s.loading, isFalse);
      expect(s.playing, isTrue);
    });
    test('paused ready is not playing', () {
      final s = applyProcessing(
        base,
        playing: false,
        processing: ProcessingState.ready,
      );
      expect(s.playing, isFalse);
    });
    test('only the completed processing state sets completed', () {
      for (final p in ProcessingState.values) {
        expect(
          applyProcessing(base, playing: true, processing: p).completed,
          p == ProcessingState.completed,
        );
      }
    });
    test('completed is not playing', () {
      final s = applyProcessing(
        base,
        playing: true,
        processing: ProcessingState.completed,
      );
      expect(s.playing, isFalse);
      expect(s.loading, isFalse);
    });
    test('idle processing is not loading', () {
      final s = applyProcessing(
        base,
        playing: false,
        processing: ProcessingState.idle,
      );
      expect(s.loading, isFalse);
    });
  });

  group('resolveDuration', () {
    test('prefers the reported duration', () {
      expect(
        resolveDuration(const Duration(minutes: 5), const Duration(minutes: 6)),
        const Duration(minutes: 6),
      );
    });
    test('falls back to the feed duration until one is reported', () {
      expect(
        resolveDuration(const Duration(minutes: 5), null),
        const Duration(minutes: 5),
      );
    });
    test('null when neither is known', () {
      expect(resolveDuration(null, null), isNull);
    });
  });

  group('errorFrom', () {
    test('keeps the underlying message', () {
      expect(errorFrom(PlayerException(0, 'bad source', null)), 'bad source');
    });
    test('falls back to the string form', () {
      expect(errorFrom(StateError('x')), contains('x'));
    });
  });
}
