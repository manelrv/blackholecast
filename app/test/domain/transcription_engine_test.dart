import 'package:blackholecast/domain/transcription_engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('planTranscriptionChunks', () {
    const minute = 60 * 1000;

    test('splits into five-minute chunks that tile the whole duration', () {
      final chunks = planTranscriptionChunks(12 * minute);
      expect(chunks, [
        (0, 5 * minute),
        (5 * minute, 10 * minute),
        (10 * minute, 12 * minute),
      ]);
    });

    test('an exact multiple has no empty last chunk', () {
      expect(planTranscriptionChunks(10 * minute), [
        (0, 5 * minute),
        (5 * minute, 10 * minute),
      ]);
    });

    test('a short tail joins the previous chunk', () {
      // 5 min 20 s: the 20 s tail is under the 30 s minimum.
      expect(planTranscriptionChunks(5 * minute + 20000), [
        (0, 5 * minute + 20000),
      ]);
      // 10 min 29.999 s: still merged; 10 min 30 s: its own chunk.
      expect(planTranscriptionChunks(10 * minute + 29999), [
        (0, 5 * minute),
        (5 * minute, 10 * minute + 29999),
      ]);
      expect(planTranscriptionChunks(10 * minute + 30000), [
        (0, 5 * minute),
        (5 * minute, 10 * minute),
        (10 * minute, 10 * minute + 30000),
      ]);
    });

    test('audio shorter than a chunk is one chunk', () {
      expect(planTranscriptionChunks(90 * 1000), [(0, 90 * 1000)]);
      expect(planTranscriptionChunks(1), [(0, 1)]);
    });

    test('no audio, no chunks', () {
      expect(planTranscriptionChunks(0), isEmpty);
      expect(planTranscriptionChunks(-5), isEmpty);
    });

    test('a three-hour episode is contiguous and every chunk is bounded', () {
      const duration = 3 * 60 * minute + 12345;
      final chunks = planTranscriptionChunks(duration);
      expect(chunks.first.$1, 0);
      expect(chunks.last.$2, duration);
      for (var i = 1; i < chunks.length; i++) {
        expect(
          chunks[i].$1,
          chunks[i - 1].$2,
          reason: 'chunk $i starts where the previous ends',
        );
      }
      for (final (start, end) in chunks) {
        expect(end - start, greaterThan(0));
        expect(
          end - start,
          lessThan(transcriptionChunkMs + transcriptionMinTailMs),
        );
      }
    });

    test('rejects a chunk length that is not positive', () {
      expect(
        () => planTranscriptionChunks(1000, chunkMs: 0),
        throwsArgumentError,
      );
    });
  });
}
