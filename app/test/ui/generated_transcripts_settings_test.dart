import 'package:blackholecast/ui/settings/settings_screen.dart'
    show SettingsSection;

import 'dart:async';

import 'package:blackholecast/app/platform_services.dart';
import 'package:blackholecast/domain/transcript.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_transcripts.dart';
import '../support/fake_model_manager.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

AppLocalizations l(String locale) => lookupAppLocalizations(Locale(locale));

Finder byKey(String id) => find.byKey(ValueKey(id));

const _line = TranscriptSegment(start: Duration.zero, text: 'Hola');

Future<void> open(
  WidgetTester tester,
  FakeEpisodeTranscripts transcripts, {
  String locale = 'en',
  TargetPlatform platform = TargetPlatform.iOS,
}) async {
  await pumpApp(
    tester,
    FakePodcastRepository(),
    locale: locale,
    transcripts: transcripts,
    modelManager: FakeModelManager(),
    overrides: [
      platformServicesProvider.overrideWithValue(platformServicesFor(platform)),
    ],
  );
  await openSettingsSection(
    tester,
    l(locale).settingsTitle,
    SettingsSection.transcription,
  );
  await tester.scrollUntilVisible(
    byKey('generated-transcripts-row'),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  // The rows above (the data import and export entries) decide where the
  // scroll stops: bring the action the tests tap clear of the app bar.
  final deleteAll = byKey('generated-transcripts-delete-all');
  if (deleteAll.evaluate().isNotEmpty) {
    await tester.ensureVisible(deleteAll);
    await tester.pumpAndSettle();
  }
}

/// Holds "Delete all" until the test releases it.
class _SlowDeleteTranscripts extends FakeEpisodeTranscripts {
  final gate = Completer<void>();

  @override
  Future<void> deleteAllGenerated() async {
    await gate.future;
    await super.deleteAllGenerated();
  }
}

class _FailingDeleteAll extends FakeEpisodeTranscripts {
  @override
  Future<void> deleteAllGenerated() async {
    await super.deleteAllGenerated();
    throw StateError('tombstone failed');
  }
}

void main() {
  final en = l('en');

  testWidgets('Storage lists the generated transcripts with count and size', (
    tester,
  ) async {
    final transcripts = FakeEpisodeTranscripts()
      ..generated['a'] = [_line]
      ..generated['b'] = [_line];
    await open(tester, transcripts);
    expect(find.text(en.settingsGeneratedTranscripts), findsOneWidget);
    expect(find.text('2 transcripts · 2 KB'), findsOneWidget);
    expect(byKey('generated-transcripts-delete-all'), findsOneWidget);
  });

  testWidgets('none yet: the row says so and has no delete action', (
    tester,
  ) async {
    await open(tester, FakeEpisodeTranscripts());
    expect(find.text('None · 0 B'), findsOneWidget);
    expect(byKey('generated-transcripts-delete-all'), findsNothing);
  });

  testWidgets('a platform without the feature but with transcripts: still '
      'listed', (tester) async {
    final transcripts = FakeEpisodeTranscripts()..generated['a'] = [_line];
    await open(tester, transcripts, platform: TargetPlatform.windows);
    expect(find.text(en.settingsGeneratedTranscripts), findsOneWidget);
  });

  testWidgets('Delete all asks first; cancelling keeps them', (tester) async {
    final transcripts = FakeEpisodeTranscripts()..generated['a'] = [_line];
    await open(tester, transcripts);
    await tester.tap(byKey('generated-transcripts-delete-all'));
    await tester.pumpAndSettle();
    expect(find.text(en.generatedDeleteAllTitle), findsOneWidget);
    await tester.tap(find.text(en.dialogCancel));
    await tester.pumpAndSettle();
    expect(transcripts.deleteAllCalls, 0);
    expect(find.text('1 transcript · 1 KB'), findsOneWidget);
  });

  testWidgets('confirming deletes them all and the row updates', (
    tester,
  ) async {
    final transcripts = FakeEpisodeTranscripts()
      ..generated['a'] = [_line]
      ..generated['b'] = [_line];
    await open(tester, transcripts);
    await tester.tap(byKey('generated-transcripts-delete-all'));
    await tester.pumpAndSettle();
    await tester.tap(byKey('generated-delete-confirm'));
    await tester.pumpAndSettle();
    expect(transcripts.deleteAllCalls, 1);
    expect(find.text('None · 0 B'), findsOneWidget);
    expect(byKey('generated-transcripts-delete-all'), findsNothing);
  });

  testWidgets('leaving the screen while Delete all runs does not throw', (
    tester,
  ) async {
    final transcripts = _SlowDeleteTranscripts()..generated['a'] = [_line];
    await open(tester, transcripts);
    await tester.tap(byKey('generated-transcripts-delete-all'));
    await tester.pumpAndSettle();
    await tester.tap(byKey('generated-delete-confirm'));
    await tester.pump();
    // Back out of Settings while the delete is still running.
    Navigator.of(tester.element(byKey('generated-transcripts-row'))).pop();
    await tester.pumpAndSettle();
    expect(byKey('generated-transcripts-row'), findsNothing);
    transcripts.gate.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(transcripts.deleteAllCalls, 1);
  });

  testWidgets('the dialog says they are deleted on all your devices', (
    tester,
  ) async {
    await open(tester, FakeEpisodeTranscripts()..generated['a'] = [_line]);
    await tester.tap(byKey('generated-transcripts-delete-all'));
    await tester.pumpAndSettle();
    expect(find.textContaining('all your devices'), findsOneWidget);
  });

  testWidgets('a failed sync tombstone shows an error and the row updates', (
    tester,
  ) async {
    final transcripts = _FailingDeleteAll()..generated['a'] = [_line];
    await open(tester, transcripts);
    await tester.tap(byKey('generated-transcripts-delete-all'));
    await tester.pumpAndSettle();
    await tester.tap(byKey('generated-delete-confirm'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text(en.transcriptsDeleteFailed), findsOneWidget);
    expect(find.text('None · 0 B'), findsOneWidget);
  });

  for (final locale in ['es', 'ca']) {
    testWidgets('is translated in $locale', (tester) async {
      final transcripts = FakeEpisodeTranscripts()..generated['a'] = [_line];
      await open(tester, transcripts, locale: locale);
      final t = l(locale);
      expect(
        t.settingsGeneratedTranscripts,
        isNot(en.settingsGeneratedTranscripts),
      );
      expect(t.generatedDeleteAllTitle, isNot(en.generatedDeleteAllTitle));
      expect(find.text(t.settingsGeneratedTranscripts), findsOneWidget);
    });
  }
}
