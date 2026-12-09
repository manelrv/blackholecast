import 'package:blackholecast/domain/ivoox_preview.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

Episode _episode({
  String url = 'https://www.ivoox.com/a_mf_184782083_feed_1.mp3',
  int? lengthBytes = 169346370,
  Duration? duration = const Duration(hours: 2, minutes: 56, seconds: 24),
}) => Episode(
  guid: 'g',
  title: 't',
  enclosure: Enclosure(url: Uri.parse(url), lengthBytes: lengthBytes),
  duration: duration,
);

void main() {
  group('isIvooxAudio', () {
    test('iVoox hosts', () {
      expect(isIvooxAudio(Uri.parse('https://www.ivoox.com/a.mp3')), isTrue);
      expect(isIvooxAudio(Uri.parse('https://ivoox.com/a.mp3')), isTrue);
      expect(isIvooxAudio(Uri.parse('https://WWW.IVOOX.COM/a.mp3')), isTrue);
    });

    test('other hosts', () {
      expect(isIvooxAudio(Uri.parse('https://cdn.example.com/a.mp3')), isFalse);
      expect(isIvooxAudio(Uri.parse('https://notivoox.com/a.mp3')), isFalse);
    });
  });

  group('ivooxPreviewLength', () {
    test('an iVoox Original: 10.4 MB served of 169 MB declared', () {
      // Measured 2026-12-09: El Centinela del Misterio, "La Catástrofe del
      // Hindenburg", ranged GET total 10455069 bytes.
      final length = ivooxPreviewLength(_episode(), servedBytes: 10455069);
      expect(length, isNotNull);
      expect(length!.inMinutes, 10);
      expect(previewMinutes(length), 11);
    });

    test('an ordinary iVoox episode: served equals declared', () {
      expect(
        ivooxPreviewLength(
          _episode(lengthBytes: 73574191),
          servedBytes: 73574191,
        ),
        isNull,
      );
    });

    test('half or more of the declared size is not a preview', () {
      expect(ivooxPreviewLength(_episode(), servedBytes: 84673185), isNull);
      expect(ivooxPreviewLength(_episode(), servedBytes: 84673184), isNotNull);
    });

    test('no answer without a declared size or duration, or off iVoox', () {
      expect(
        ivooxPreviewLength(_episode(lengthBytes: null), servedBytes: 1),
        isNull,
      );
      expect(
        ivooxPreviewLength(_episode(lengthBytes: 0), servedBytes: 1),
        isNull,
      );
      expect(
        ivooxPreviewLength(_episode(duration: null), servedBytes: 1),
        isNull,
      );
      expect(
        ivooxPreviewLength(
          _episode(url: 'https://cdn.example.com/a.mp3'),
          servedBytes: 1,
        ),
        isNull,
      );
    });
  });

  test('previewMinutes rounds and never says 0', () {
    expect(previewMinutes(const Duration(seconds: 20)), 1);
    expect(previewMinutes(const Duration(minutes: 10, seconds: 29)), 10);
    expect(previewMinutes(const Duration(minutes: 10, seconds: 30)), 11);
  });
}
