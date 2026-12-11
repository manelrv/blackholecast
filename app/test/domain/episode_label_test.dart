import 'package:blackholecast/domain/episode_label.dart';
import 'package:flutter_test/flutter_test.dart';

bool states(String title, {String? display, int? season, double? number}) =>
    titleStatesEpisodeLabel(
      title,
      numberDisplay: display,
      season: season,
      number: number,
    );

void main() {
  group('season and number', () {
    for (final title in [
      'T13E12 - Puedes verlo todo',
      's13e12 Puedes',
      'Algo T13 E12',
      'Algo S13.E12',
      'Algo T13-E12',
      'Algo 13x12',
      'S013E012 - zero padded',
      'Show (T13E12)',
    ]) {
      test('hides for "$title"', () {
        expect(states(title, season: 13, number: 12), isTrue);
      });
    }

    test('does not match a longer episode number', () {
      expect(states('T13E120 - Algo', season: 13, number: 12), isFalse);
    });
    test('does not match a longer season number', () {
      expect(states('S10E2', season: 1, number: 2), isFalse);
    });
    test('does not match a different number', () {
      expect(states('T13E11 - Algo', season: 13, number: 12), isFalse);
    });
    test('does not match a longer number before the x', () {
      expect(states('113x12', season: 13, number: 12), isFalse);
    });
    test('a bare keyword number is not enough when a season is known', () {
      expect(states('Episodio 12', season: 13, number: 12), isFalse);
    });
    test('a fractional number never matches', () {
      expect(states('T13E12 - Algo', season: 13, number: 12.5), isFalse);
    });
  });

  group('number only', () {
    for (final title in [
      '#145 - Algo',
      'Ep. 12: Algo',
      'Ep 12 Algo',
      'Episodio 12',
      'Episode 12 - Algo',
      'Capítulo 12',
      'Cap. 12 Algo',
      'Chapter 12',
      '12 - Algo',
      '012 - Algo',
      'Algo (Episodio 12)',
      'Algo EPISODE 12',
    ]) {
      final n = title.contains('145') ? 145.0 : 12.0;
      test('hides for "$title"', () {
        expect(states(title, number: n), isTrue);
      });
    }

    test('hides for "116-Navidad"', () {
      expect(states('116-Navidad', number: 116), isTrue);
    });
    test('does not match the number inside a longer one', () {
      expect(states('Ep. 120 Algo', number: 12), isFalse);
      expect(states('E12 Algo', number: 1), isFalse);
      expect(states('120 canciones', number: 12), isFalse);
    });
    test('does not match a number that is not leading nor after a keyword', () {
      expect(states('Top 12 películas', number: 12), isFalse);
      expect(states('El 2024 en 12 canciones', number: 12), isFalse);
    });
    test('does not match a keyword inside a word', () {
      expect(states('Step 12', number: 12), isFalse);
    });
    test('does not match a different number', () {
      expect(states('Ep. 13 Algo', number: 12), isFalse);
    });
    test('does not match a decimal that starts with the number', () {
      expect(states('12.5 Algo', number: 12), isFalse);
    });
  });

  group('season only', () {
    for (final title in [
      'T3 - Algo',
      'Algo S3',
      'Temporada 3: Algo',
      'Algo Season 3',
    ]) {
      test('hides for "$title"', () {
        expect(states(title, season: 3), isTrue);
      });
    }
    test('does not match a longer season', () {
      expect(states('T30 Algo', season: 3), isFalse);
      expect(states('Season 31', season: 3), isFalse);
    });
    test('does not match when the title says more (episode too)', () {
      expect(states('S3E4 Algo', season: 3), isFalse);
    });
  });

  group('numberDisplay', () {
    test('hides when the title contains it as a whole token', () {
      expect(states('Algo - Bonus 7', display: 'Bonus 7'), isTrue);
      expect(states('bonus 7: Algo', display: ' Bonus 7 '), isTrue);
    });
    test('does not match inside a longer token', () {
      expect(states('Bonus 71', display: 'Bonus 7'), isFalse);
    });
    test('wins over season and number', () {
      expect(
        states('T1E1 Algo', display: 'Bonus 7', season: 1, number: 1),
        isFalse,
      );
    });
  });

  test('nothing known never hides', () {
    expect(states('T13E12'), isFalse);
  });
}
