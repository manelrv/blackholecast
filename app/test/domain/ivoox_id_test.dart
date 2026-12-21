import 'package:blackholecast/domain/ivoox_id.dart';
import 'package:flutter_test/flutter_test.dart';

/// S15 of `odd/tasks/i42-local-audio.md`: the iVoox audio id in a file name.
void main() {
  group('ivooxAudioId', () {
    test('reads the ivoox<digits> tail iVoox gives its downloads', () {
      expect(
        ivooxAudioId(
          'lode17x10doctordoomcomics-orbitadeendor-ivoox185319262.mp3',
        ),
        '185319262',
      );
      expect(ivooxAudioId('Some Show-IVOOX185319262.m4a'), '185319262');
      expect(ivooxAudioId('ivoox185319262'), '185319262');
    });

    test('reads the _mf_ and _rf_ forms of iVoox URLs and file names', () {
      expect(
        ivooxAudioId('lode-17x10-doctor-doom-comics_mf_185319262_feed_1.mp3'),
        '185319262',
      );
      expect(ivooxAudioId('x_rf_185319262_1.mp3'), '185319262');
    });

    test('finds nothing in a name without an iVoox id', () {
      for (final name in [
        '',
        'Kaos2 - Episode 3.mp3',
        'ivoox.mp3',
        'ivoox-185319262.mp3', // the id must follow the word
        'ivoox12.mp3', // too short to be an id
        'episode_mf_abc_.mp3',
        'track_rf_185319262.mp3', // no closing underscore
        '185319262.mp3',
        'show-ivoox1234567890123.mp3', // 13 digits: no id, never truncated
        'x_mf_1234567890123_feed.mp3',
        'x_rf_1234567890123_1.mp3',
      ]) {
        expect(ivooxAudioId(name), isNull, reason: name);
      }
    });
  });
}
