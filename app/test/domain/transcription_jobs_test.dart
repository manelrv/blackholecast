import 'package:blackholecast/domain/transcription_jobs.dart';
import 'package:flutter_test/flutter_test.dart';

/// T4 (S9): the thermal levels that pause a job, and the language rule.
void main() {
  test('only serious and critical are hot (S9)', () {
    expect(
      {for (final l in ThermalLevel.values) l: l.isHot},
      {
        ThermalLevel.unknown: false,
        ThermalLevel.nominal: false,
        ThermalLevel.fair: false,
        ThermalLevel.serious: true,
        ThermalLevel.critical: true,
      },
    );
  });

  test('thermalPaceFor: nominal and unknown full speed, fair half the '
      'threads and a gap as long as the chunk, hotter the same', () {
    for (final level in [ThermalLevel.nominal, ThermalLevel.unknown]) {
      final pace = thermalPaceFor(level);
      expect(pace.threadsFor(4), 4);
      expect(pace.gapFactor, 0);
      expect(pace.throttled, isFalse);
    }
    for (final level in [
      ThermalLevel.fair,
      ThermalLevel.serious,
      ThermalLevel.critical,
    ]) {
      final pace = thermalPaceFor(level);
      expect(pace.threadsFor(4), 2);
      expect(pace.threadsFor(6), 3);
      expect(pace.threadsFor(3), 1);
      expect(pace.threadsFor(1), 1, reason: 'never fewer than one');
      expect(pace.gapFactor, 1);
      expect(pace.throttled, isTrue);
    }
  });

  group('whisperLanguageCode', () {
    test('takes the primary subtag, ignoring case and underscores', () {
      expect(whisperLanguageCode('es'), 'es');
      expect(whisperLanguageCode('es-MX'), 'es');
      expect(whisperLanguageCode('CA_ES'), 'ca');
      expect(whisperLanguageCode(' en-GB '), 'en');
      expect(whisperLanguageCode('pt-BR'), 'pt');
    });

    test('maps old and alternative codes to whisper\'s', () {
      expect(whisperLanguageCode('nb-NO'), 'no');
      expect(whisperLanguageCode('iw'), 'he');
      expect(whisperLanguageCode('in'), 'id');
      expect(whisperLanguageCode('jv'), 'jw');
      expect(whisperLanguageCode('fil'), 'tl');
    });

    test('null for empty, null and languages whisper does not know', () {
      expect(whisperLanguageCode(null), isNull);
      expect(whisperLanguageCode(''), isNull);
      expect(whisperLanguageCode('  '), isNull);
      expect(whisperLanguageCode('xx'), isNull);
      expect(whisperLanguageCode('tlh'), isNull);
    });
  });

  group('whisperLanguageFor', () {
    test('the feed language wins over the app locale', () {
      expect(whisperLanguageFor(feedLanguage: 'ca', appLocale: 'es-ES'), 'ca');
    });

    test('falls back to the app locale when the feed has none or an '
        'unknown one', () {
      expect(whisperLanguageFor(appLocale: 'es-ES'), 'es');
      expect(whisperLanguageFor(feedLanguage: 'xx', appLocale: 'en-US'), 'en');
    });

    test('null when neither is known: the UI asks', () {
      expect(whisperLanguageFor(), isNull);
      expect(whisperLanguageFor(feedLanguage: 'xx', appLocale: 'yy'), isNull);
    });
  });
}
