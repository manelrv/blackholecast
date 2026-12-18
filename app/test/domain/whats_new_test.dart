import 'package:blackholecast/domain/whats_new.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('decideWhatsNew', () {
    test('first install records without showing', () {
      expect(
        decideWhatsNew(
          lastBuild: null,
          build: 17,
          hasNotes: true,
          existingInstall: false,
        ),
        WhatsNewDecision.record,
      );
    });

    test('an existing install with no recorded build shows the notes', () {
      expect(
        decideWhatsNew(
          lastBuild: null,
          build: 18,
          hasNotes: true,
          existingInstall: true,
        ),
        WhatsNewDecision.show,
      );
    });

    test('an existing install with no recorded build and no notes records', () {
      expect(
        decideWhatsNew(
          lastBuild: null,
          build: 18,
          hasNotes: false,
          existingInstall: true,
        ),
        WhatsNewDecision.record,
      );
    });

    test('an update to a build with notes shows', () {
      expect(
        decideWhatsNew(
          lastBuild: 17,
          build: 18,
          hasNotes: true,
          existingInstall: true,
        ),
        WhatsNewDecision.show,
      );
    });

    test(
      'an update by several builds shows too (every build, not a version)',
      () {
        expect(
          decideWhatsNew(
            lastBuild: 16,
            build: 18,
            hasNotes: true,
            existingInstall: true,
          ),
          WhatsNewDecision.show,
        );
      },
    );

    test('an update to a build without notes records silently', () {
      expect(
        decideWhatsNew(
          lastBuild: 17,
          build: 18,
          hasNotes: false,
          existingInstall: true,
        ),
        WhatsNewDecision.record,
      );
    });

    test('the same build or a downgrade does nothing', () {
      expect(
        decideWhatsNew(
          lastBuild: 18,
          build: 18,
          hasNotes: true,
          existingInstall: true,
        ),
        WhatsNewDecision.nothing,
      );
      expect(
        decideWhatsNew(
          lastBuild: 19,
          build: 18,
          hasNotes: true,
          existingInstall: true,
        ),
        WhatsNewDecision.nothing,
      );
    });
  });

  group('WhatsNewNotes', () {
    const json =
        '{"en":["One","Two"],"es":["Uno","Dos"],"ca":["Un","Dos (ca)"]}';

    test('picks the language, English for any other', () {
      final notes = WhatsNewNotes.parse(json)!;
      expect(notes.linesFor('es'), ['Uno', 'Dos']);
      expect(notes.linesFor('ca'), ['Un', 'Dos (ca)']);
      expect(notes.linesFor('en'), ['One', 'Two']);
      expect(notes.linesFor('fr'), ['One', 'Two']);
    });

    test('a language with no lines falls back to English', () {
      final notes = WhatsNewNotes.parse('{"en":["One"],"es":[]}')!;
      expect(notes.linesFor('es'), ['One']);
      expect(notes.linesFor('ca'), ['One']);
    });

    test('no English lines, bad JSON or a wrong shape is no notes', () {
      expect(WhatsNewNotes.parse('{"es":["Uno"]}'), isNull);
      expect(WhatsNewNotes.parse('{"en":[]}'), isNull);
      expect(WhatsNewNotes.parse('not json'), isNull);
      expect(WhatsNewNotes.parse('[1]'), isNull);
      expect(WhatsNewNotes.parse('{"en":[1]}'), isNull);
    });
  });
}
