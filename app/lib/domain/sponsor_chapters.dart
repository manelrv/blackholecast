/// Sponsor chapters (D23, S2): which chapters of an episode are ads, by their
/// title, and the time spans the player jumps over.
///
/// Pure Dart. The word list is built in; nothing is sent anywhere.
library;

import 'chapter.dart';

/// The words that make a chapter title a sponsor chapter (S2): English,
/// Spanish and Catalan, compared case- and accent-insensitively as whole
/// words.
const sponsorWords = <String>[
  'ad',
  'ads',
  'advert',
  'advertisement',
  'sponsor',
  'sponsors',
  'sponsored',
  'sponsorship',
  'promo',
  'publicidad',
  'anuncio',
  'anuncios',
  'patrocinio',
  'patrocinado',
  'patrocinador',
  'publicitat',
  'anunci',
  'anuncis',
  'patrocini',
  'patrocinat',
];

final _words = sponsorWords.toSet();

const _accents = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a', 'å': 'a', //
  'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', //
  'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i', //
  'ò': 'o', 'ó': 'o', 'ô': 'o', 'ö': 'o', 'õ': 'o', //
  'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', //
  'ñ': 'n', 'ç': 'c',
};

/// A word: a run of letters, combining marks and digits of any script, so a
/// letter of another alphabet next to a sponsor word makes it a different
/// word ("Sponsorż" is not "Sponsor").
final _wordRun = RegExp(r'[\p{L}\p{M}\p{N}]+', unicode: true);

/// Combining marks (what a decomposed accent is made of).
final _marks = RegExp(r'\p{M}', unicode: true);

/// [title] cut into words, lower-cased and without accents. The precomposed
/// (NFC) and the decomposed (NFD) spelling of an accent give the same word:
/// precomposed letters are mapped to their base and combining marks dropped.
List<String> _tokens(String title) {
  return [
    for (final run in _wordRun.allMatches(title)) _fold(run[0]!.toLowerCase()),
  ];
}

String _fold(String word) {
  final out = StringBuffer();
  for (final rune in word.runes) {
    final c = String.fromCharCode(rune);
    out.write(_accents[c] ?? c);
  }
  return out.toString().replaceAll(_marks, '');
}

/// Whether [title] contains one of [sponsorWords] as a whole word, ignoring
/// case and accents: "Ad break" and "Publicidad" do, "Adventure" and
/// "Bad news" do not.
bool isSponsorTitle(String title) => _tokens(title).any(_words.contains);

/// A stretch of the episode to jump over: [start] inclusive, [end] exclusive.
class SponsorSpan {
  const SponsorSpan(this.start, this.end);

  final Duration start;
  final Duration end;

  bool contains(Duration position) => position >= start && position < end;

  @override
  bool operator ==(Object other) =>
      other is SponsorSpan && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'SponsorSpan($start, $end)';
}

/// The spans of the sponsor chapters of [chapters] (any order), consecutive
/// ones merged. A chapter ends where the next one starts; the last one ends
/// with its own end, else [duration] (the episode end). Spans are cut at
/// [duration] when known; an empty span, or one without a known end, is left
/// out.
List<SponsorSpan> sponsorSpans(List<Chapter> chapters, Duration? duration) {
  final sorted = [...chapters]..sort((a, b) => a.start.compareTo(b.start));
  final spans = <SponsorSpan>[];
  for (var i = 0; i < sorted.length; i++) {
    final chapter = sorted[i];
    if (!isSponsorTitle(chapter.title)) continue;
    Duration? end;
    for (var j = i + 1; j < sorted.length; j++) {
      if (sorted[j].start > chapter.start) {
        end = sorted[j].start;
        break;
      }
    }
    if (end == null) {
      final own = chapter.end;
      end = own != null && (duration == null || own < duration)
          ? own
          : duration;
    }
    if (end == null) continue;
    if (duration != null && end > duration) end = duration;
    if (end <= chapter.start) continue;
    if (spans.isNotEmpty && spans.last.end == chapter.start) {
      spans[spans.length - 1] = SponsorSpan(spans.last.start, end);
    } else {
      spans.add(SponsorSpan(chapter.start, end));
    }
  }
  return spans;
}
