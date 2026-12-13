import 'package:blackholecast/domain/feed_move.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';

/// The rules behind the newer-feed notice (S1, S4 of
/// `odd/tasks/abandoned-feed-notice.md`).
void main() {
  Episode episode(String guid, {String? title, String? audio, DateTime? at}) =>
      Episode(
        guid: guid,
        title: title ?? 'Episode $guid',
        enclosure: Enclosure(
          url: Uri.parse(audio ?? 'https://cdn.example.com/$guid.mp3'),
        ),
        publishedAt: at,
      );

  group('isAbandoned (S1: más de 6 meses sin episodios)', () {
    final now = DateTime.utc(2026, 12, 13, 10);

    test('a newest episode more than 6 months old is abandoned', () {
      expect(isAbandoned(DateTime.utc(2026, 6, 12), now), isTrue);
    });

    test('exactly 6 months, or newer, is not abandoned', () {
      expect(isAbandoned(DateTime.utc(2026, 6, 13, 10), now), isFalse);
      expect(isAbandoned(DateTime.utc(2026, 11, 1), now), isFalse);
    });

    test('six calendar months clamps to the last day of the target month', () {
      final now = DateTime.utc(2026, 8, 31, 10);
      expect(isAbandoned(DateTime.utc(2026, 2, 28, 10), now), isFalse);
      expect(isAbandoned(DateTime.utc(2026, 3, 1), now), isFalse);
      expect(isAbandoned(DateTime.utc(2026, 2, 28, 9, 59, 59), now), isTrue);
    });

    test('a feed without dated episodes is not abandoned', () {
      expect(isAbandoned(null, now), isFalse);
    });
  });

  group('sameShow', () {
    test('same title and author, ignoring case, accents and spaces', () {
      expect(
        sameShow(
          'Memorias de un Tambor',
          'Ana Peña',
          ' memorias de un tambor ',
          'ana pena',
        ),
        isTrue,
      );
    });

    test('a different title is another show', () {
      expect(
        sameShow('Memorias', 'Ana', 'Memorias de un tambor', 'Ana'),
        isFalse,
      );
    });

    test('a different author is another show', () {
      expect(sameShow('Tambor', 'Ana', 'Tambor', 'Luis'), isFalse);
    });

    test('a missing author does not tell the shows apart', () {
      expect(sameShow('Tambor', null, 'Tambor', 'Luis'), isTrue);
      expect(sameShow('Tambor', 'Ana', 'Tambor', '  '), isTrue);
    });
  });

  group(
    'matchEpisodes (S4: guid, luego URL del audio, luego título + fecha)',
    () {
      test('the same guid is the same episode', () {
        expect(
          matchEpisodes(
            [episode('a')],
            [episode('b'), episode('a', audio: 'https://x/other.mp3')],
          ),
          {'a': 'a'},
        );
      });

      test('an audio match wins over an earlier title/day match', () {
        final day = DateTime.utc(2026, 1, 1);
        const audio = 'https://cdn.example.com/interview.mp3';
        expect(
          matchEpisodes(
            [
              episode('title-only', title: 'Interview', at: day),
              episode('audio', audio: audio),
            ],
            [episode('new', title: 'Interview', at: day, audio: audio)],
          ),
          {'audio': 'new'},
        );
      });

      test('without the guid, the same audio URL', () {
        expect(
          matchEpisodes(
            [episode('old-1', audio: 'https://cdn.example.com/ep1.mp3')],
            [episode('new-1', audio: 'https://cdn.example.com/ep1.mp3')],
          ),
          {'old-1': 'new-1'},
        );
      });

      test(
        'without guid nor audio URL, the same folded title on the same day',
        () {
          expect(
            matchEpisodes(
              [
                episode(
                  'old-1',
                  title: 'Capítulo 1: El Río',
                  at: DateTime.utc(2022, 3, 4, 8),
                ),
              ],
              [
                episode(
                  'new-1',
                  title: 'capitulo 1: el rio ',
                  at: DateTime.utc(2022, 3, 4, 21),
                ),
              ],
            ),
            {'old-1': 'new-1'},
          );
        },
      );

      test('the same title on another day is not matched', () {
        expect(
          matchEpisodes(
            [episode('old-1', title: 'Intro', at: DateTime.utc(2022, 3, 4))],
            [episode('new-1', title: 'Intro', at: DateTime.utc(2022, 3, 5))],
          ),
          isEmpty,
        );
      });

      test('a title without a date is not matched', () {
        expect(
          matchEpisodes(
            [episode('old-1', title: 'Intro')],
            [episode('new-1', title: 'Intro')],
          ),
          isEmpty,
        );
      });

      test(
        'an audio URL or title + day shared by two new episodes is skipped',
        () {
          final day = DateTime.utc(2022, 3, 4);
          expect(
            matchEpisodes(
              [
                episode('old-1', audio: 'https://cdn.example.com/same.mp3'),
                episode('old-2', title: 'Twice', at: day),
              ],
              [
                episode('new-1', audio: 'https://cdn.example.com/same.mp3'),
                episode('new-2', audio: 'https://cdn.example.com/same.mp3'),
                episode('new-3', title: 'Twice', at: day),
                episode('new-4', title: 'Twice', at: day),
              ],
            ),
            isEmpty,
          );
        },
      );

      test('guid and audio reserve new episodes before weaker matches, in '
          'any order', () {
        final day = DateTime.utc(2022, 4, 3);
        final old = [
          episode('audio-claim', audio: 'https://cdn.example.com/guid.mp3'),
          episode('same-guid'),
          episode('title-claim', title: 'Interview', at: day),
          episode(
            'audio-winner',
            audio: 'https://cdn.example.com/interview.mp3',
          ),
          episode('title-winner', title: 'Recáp', at: day),
        ];
        final fresh = [
          episode('same-guid', audio: 'https://cdn.example.com/guid.mp3'),
          episode(
            'new-interview',
            title: 'Interview',
            at: day,
            audio: 'https://cdn.example.com/interview.mp3',
          ),
          episode('new-recap', title: 'recap', at: day),
        ];
        for (final from in [old, old.reversed.toList()]) {
          for (final to in [fresh, fresh.reversed.toList()]) {
            expect(matchEpisodes(from, to), {
              'same-guid': 'same-guid',
              'audio-winner': 'new-interview',
              'title-winner': 'new-recap',
            });
          }
        }
      });

      test('an audio URL that two old episodes share matches nothing', () {
        expect(
          matchEpisodes(
            [
              episode('a', audio: 'https://cdn.example.com/x.mp3'),
              episode('b', audio: 'https://cdn.example.com/x.mp3'),
            ],
            [episode('n', audio: 'https://cdn.example.com/x.mp3')],
          ),
          isEmpty,
        );
      });

      test('a title and day that two old episodes share matches nothing, '
          'in either order', () {
        final day = DateTime.utc(2026, 3, 4);
        final morning = episode('morning', title: 'Daily update', at: day);
        final evening = episode(
          'evening',
          title: 'Daily update',
          at: day.add(const Duration(hours: 10)),
        );
        final moved = episode(
          'new-evening',
          title: 'Daily update',
          at: day.add(const Duration(hours: 10)),
          audio: 'https://new-cdn.example.com/evening.mp3',
        );
        expect(matchEpisodes([morning, evening], [moved]), isEmpty);
        expect(matchEpisodes([evening, morning], [moved]), isEmpty);
      });

      test(
        'a guid match wins over an earlier audio match of the same episode',
        () {
          expect(
            matchEpisodes(
              [
                episode('x', audio: 'https://cdn.example.com/n.mp3'),
                episode('n'),
              ],
              [episode('n', audio: 'https://cdn.example.com/n.mp3')],
            ),
            {'n': 'n'},
          );
        },
      );
    },
  );
}
