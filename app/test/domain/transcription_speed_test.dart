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
}
