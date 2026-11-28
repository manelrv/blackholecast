import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:flutter_test/flutter_test.dart';

TranscriptRef ref(
  String mime, {
  String? language,
  String name = 't',
  String? rel,
}) => TranscriptRef(
  url: Uri.parse('https://example.com/$name'),
  mimeType: mime,
  language: language,
  rel: rel,
);

List<String> urls(List<TranscriptRef> refs) => [
  for (final r in refs) r.url.path.substring(1),
];

void main() {
  group('transcriptFormatOf', () {
    test('reads the MIME type, ignoring case and parameters', () {
      expect(transcriptFormatOf(ref('text/vtt')), TranscriptFormat.vtt);
      expect(
        transcriptFormatOf(ref('Text/VTT; charset=utf-8')),
        TranscriptFormat.vtt,
      );
      expect(
        transcriptFormatOf(ref('application/json')),
        TranscriptFormat.json,
      );
      for (final srt in [
        'application/x-subrip',
        'application/srt',
        'text/srt',
      ]) {
        expect(transcriptFormatOf(ref(srt)), TranscriptFormat.srt);
      }
      expect(transcriptFormatOf(ref('text/html')), TranscriptFormat.html);
      expect(transcriptFormatOf(ref('text/plain')), TranscriptFormat.text);
    });

    test('falls back to the file extension when the type is unknown', () {
      expect(
        transcriptFormatOf(ref('application/octet-stream', name: 'a.vtt')),
        TranscriptFormat.vtt,
      );
      expect(transcriptFormatOf(ref('', name: 'a.SRT')), TranscriptFormat.srt);
    });

    test('is null for a format that cannot be read', () {
      expect(transcriptFormatOf(ref('application/pdf', name: 'a.pdf')), isNull);
      expect(transcriptFormatOf(ref('audio/mpeg')), isNull);
    });
  });

  group('rankTranscripts', () {
    test('prefers VTT > JSON > SRT > HTML > text in the same language', () {
      final ranked = rankTranscripts([
        ref('text/plain', name: 'text'),
        ref('text/html', name: 'html'),
        ref('application/x-subrip', name: 'srt'),
        ref('application/json', name: 'json'),
        ref('text/vtt', name: 'vtt'),
      ], deviceLanguage: 'en');
      expect(urls(ranked), ['vtt', 'json', 'srt', 'html', 'text']);
    });

    test('the device language beats the type', () {
      final ranked = rankTranscripts([
        ref('text/vtt', language: 'en', name: 'en-vtt'),
        ref('text/plain', language: 'es', name: 'es-text'),
      ], deviceLanguage: 'es');
      expect(urls(ranked), ['es-text', 'en-vtt']);
    });

    test('a full tag match beats the same primary language', () {
      final ranked = rankTranscripts([
        ref('text/vtt', language: 'pt-BR', name: 'br'),
        ref('text/vtt', language: 'pt-PT', name: 'pt'),
        ref('text/vtt', language: 'en', name: 'en'),
      ], deviceLanguage: 'pt_PT');
      expect(urls(ranked), ['pt', 'br', 'en']);
    });

    test('a primary subtag match beats other languages', () {
      final ranked = rankTranscripts([
        ref('text/vtt', language: 'fr', name: 'fr'),
        ref('text/srt', language: 'es-MX', name: 'mx'),
      ], deviceLanguage: 'es-ES');
      expect(urls(ranked), ['mx', 'fr']);
    });

    test('no declared language ranks between a match and another language', () {
      final ranked = rankTranscripts([
        ref('text/vtt', language: 'fr', name: 'fr'),
        ref('text/vtt', name: 'none'),
        ref('text/plain', language: 'en', name: 'en'),
      ], deviceLanguage: 'en-GB');
      expect(urls(ranked), ['en', 'none', 'fr']);
    });

    test('keeps feed order among equals and drops unreadable formats', () {
      final ranked = rankTranscripts([
        ref('text/vtt', name: 'b'),
        ref('application/pdf', name: 'x.pdf'),
        ref('text/vtt', name: 'a'),
      ], deviceLanguage: 'en');
      expect(urls(ranked), ['b', 'a']);
      expect(rankTranscripts(const [], deviceLanguage: 'en'), isEmpty);
    });
  });

  group('rankTranscripts: rel', () {
    test('captions come after a plain transcript of the same type', () {
      final ranked = rankTranscripts([
        ref('text/vtt', name: 'cap', rel: 'captions'),
        ref('text/vtt', name: 'full'),
      ], deviceLanguage: 'en');
      expect(urls(ranked), ['full', 'cap']);
    });

    test('rel is case-insensitive and trimmed; captions stay usable', () {
      final ranked = rankTranscripts([
        ref('text/vtt', name: 'cap', rel: ' Captions '),
        ref('text/vtt', name: 'full'),
      ], deviceLanguage: 'en');
      expect(urls(ranked), ['full', 'cap']);
      expect(
        urls(
          rankTranscripts([
            ref('text/vtt', name: 'cap', rel: 'captions'),
          ], deviceLanguage: 'en'),
        ),
        ['cap'],
      );
    });

    test('language and type still beat rel', () {
      final ranked = rankTranscripts([
        ref('text/html', language: 'en', name: 'html'),
        ref('text/vtt', language: 'en', name: 'cap', rel: 'captions'),
        ref('text/plain', language: 'es', name: 'es'),
      ], deviceLanguage: 'es');
      expect(urls(ranked), ['es', 'cap', 'html']);
    });

    test('an unknown rel is ignored', () {
      final ranked = rankTranscripts([
        ref('text/vtt', name: 'b', rel: 'something-else'),
        ref('text/vtt', name: 'a'),
      ], deviceLanguage: 'en');
      expect(urls(ranked), ['b', 'a']);
    });
  });

  group('rankTranscripts: preferred language', () {
    final refs = [
      ref('text/vtt', language: 'en', name: 'en'),
      ref('text/vtt', language: 'es', name: 'es'),
      ref('text/vtt', language: 'pt-BR', name: 'br'),
    ];

    test('beats the device language when the feed lists it', () {
      expect(
        urls(
          rankTranscripts(refs, deviceLanguage: 'en', preferredLanguage: 'es'),
        ),
        ['es', 'en', 'br'],
      );
    });

    test('matches by primary subtag and ignores case and underscores', () {
      expect(
        urls(
          rankTranscripts(
            refs,
            deviceLanguage: 'en',
            preferredLanguage: 'PT_pt',
          ),
        ),
        ['br', 'en', 'es'],
      );
    });

    test('is ignored when the feed does not list it', () {
      expect(
        urls(
          rankTranscripts(refs, deviceLanguage: 'es', preferredLanguage: 'fr'),
        ),
        ['es', 'en', 'br'],
      );
    });

    test('null or empty means the device rule', () {
      for (final p in [null, '']) {
        expect(
          urls(
            rankTranscripts(refs, deviceLanguage: 'es', preferredLanguage: p),
          ),
          ['es', 'en', 'br'],
        );
      }
    });
  });

  group('transcriptSegmentIndexAt', () {
    final segments = [
      for (final s in [2, 5, 9])
        TranscriptSegment(
          start: Duration(seconds: s),
          text: 'at $s',
        ),
    ];

    test('is the last segment that has started', () {
      int at(int ms) =>
          transcriptSegmentIndexAt(segments, Duration(milliseconds: ms));
      expect(at(0), -1);
      expect(at(1999), -1);
      expect(at(2000), 0);
      expect(at(4999), 0);
      expect(at(5000), 1);
      expect(at(100000), 2);
      expect(transcriptSegmentIndexAt(const [], Duration.zero), -1);
    });
  });
}
