import 'package:blackholecast/domain/transcription_speed.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('blendSpeedFactor (EWMA, weight 0.3)', () {
    test('the first sample is the factor', () {
      expect(blendSpeedFactor(null, 1.52), 1.52);
    });

    test('later samples move it 30 % of the way', () {
      expect(blendSpeedFactor(1.0, 2.0), closeTo(1.3, 1e-9));
      expect(blendSpeedFactor(2.0, 1.0), closeTo(1.7, 1e-9));
    });
  });

  group('estimateTranscription', () {
    test('is the audio length times the factor', () {
      expect(
        estimateTranscription(const Duration(minutes: 65), 1.52),
        const Duration(minutes: 98, seconds: 48),
      );
    });
  });

  group('isSlowFactor', () {
    test('slower than the audio only above 1.0', () {
      expect(isSlowFactor(1.52), isTrue);
      expect(isSlowFactor(1.0), isFalse);
      expect(isSlowFactor(0.1), isFalse);
    });
  });

  group('isPlausibleSpeedSample', () {
    test('finite, positive and at most 50', () {
      expect(isPlausibleSpeedSample(1.5), isTrue);
      expect(isPlausibleSpeedSample(50), isTrue);
      expect(isPlausibleSpeedSample(50.1), isFalse);
      expect(isPlausibleSpeedSample(121), isFalse);
      expect(isPlausibleSpeedSample(0), isFalse);
      expect(isPlausibleSpeedSample(-1), isFalse);
      expect(isPlausibleSpeedSample(double.nan), isFalse);
      expect(isPlausibleSpeedSample(double.infinity), isFalse);
    });
  });

  group('stopwatchClock', () {
    test('only moves forward', () async {
      final clock = stopwatchClock();
      final a = clock();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(clock() >= a, isTrue);
      expect(clock() > Duration.zero, isTrue);
    });
  });

  group('estimateFactor', () {
    const enough = Duration(seconds: 60);

    test('the stored factor seeds it without a live pace', () {
      expect(estimateFactor(stored: 1.0, liveAudio: Duration.zero), 1.0);
    });

    test('under 60 s of audio the live pace is ignored', () {
      expect(
        estimateFactor(
          stored: 1.0,
          live: 3.0,
          liveAudio: const Duration(seconds: 59),
        ),
        1.0,
      );
    });

    test('slower than measured: the live pace replaces it', () {
      expect(estimateFactor(stored: 1.0, live: 2.0, liveAudio: enough), 2.0);
    });

    test('as measured (within 25 %): the stored factor stays', () {
      expect(estimateFactor(stored: 1.0, live: 1.25, liveAudio: enough), 1.0);
      expect(estimateFactor(stored: 1.0, live: 0.8, liveAudio: enough), 1.0);
    });

    test('a much faster pace replaces it too', () {
      expect(estimateFactor(stored: 2.0, live: 1.0, liveAudio: enough), 1.0);
    });

    test('an implausible live pace is ignored', () {
      expect(estimateFactor(stored: 1.0, live: 99, liveAudio: enough), 1.0);
    });
  });
}
