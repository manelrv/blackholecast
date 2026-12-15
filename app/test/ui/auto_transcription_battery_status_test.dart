import 'package:blackholecast/domain/auto_transcription.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/transcripts/auto_transcription_status.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';

/// S4 of D50: the queue's status line while the battery is low.
void main() {
  String? textIn(String code, {bool enabled = true}) =>
      autoTranscriptionStatusText(
        lookupAppLocalizations(Locale(code)),
        enabled: enabled,
        state: const AutoTranscriptionPaused(
          AutoTranscriptionPauseReason.lowBattery,
        ),
        pending: const [],
      );

  test('says it is waiting for the battery in en, es and ca', () {
    expect(textIn('en'), 'Waiting for battery');
    expect(textIn('es'), 'Esperando batería');
    expect(textIn('ca'), 'Esperant bateria');
  });

  test('says nothing when the queue is not wanted', () {
    expect(textIn('en', enabled: false), isNull);
  });
}
