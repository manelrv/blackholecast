import 'dart:convert';

import 'package:blackholecast/domain/opml_files.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/app/opml_open_automation.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_state_repository.dart';
import '../support/fake_incoming_opml_source.dart';
import '../support/fake_opml_files.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

const _opml = '''<?xml version="1.0"?>
<opml version="2.0"><body>
  <outline type="rss" text="Orbit Notes" xmlUrl="https://orbit.example.com/feed.xml"/>
  <outline type="rss" text="Night Garden" xmlUrl="https://garden.example.org/rss"/>
</body></opml>''';

OpenedOpmlFile _file(String text) =>
    OpenedOpmlFile(fileName: 'podcasts.opml', bytes: utf8.encode(text));

Future<void> _pump(
  WidgetTester tester,
  FakeIncomingOpmlSource source, {
  FakeOpmlFilePicker? picker,
}) => pumpApp(
  tester,
  FakePodcastRepository(),
  overrides: [
    incomingOpmlSourceProvider.overrideWithValue(source),
    opmlFilePickerProvider.overrideWithValue(picker ?? FakeOpmlFilePicker()),
  ],
);

void main() {
  testWidgets('a file opened while running shows the import preview', (
    tester,
  ) async {
    final source = FakeIncomingOpmlSource();
    final picker = FakeOpmlFilePicker();
    await _pump(tester, source, picker: picker);
    expect(find.text(l10n.opmlImportTitle), findsNothing);

    source.open(_file(_opml));
    await tester.pumpAndSettle();

    expect(find.text(l10n.opmlImportTitle), findsOneWidget);
    expect(find.text('Orbit Notes'), findsOneWidget);
    expect(find.text('Night Garden'), findsOneWidget);
    expect(find.text(l10n.opmlFoundCount(2)), findsOneWidget);
    expect(picker.calls, 0);
  });

  testWidgets('a cold-start pending file opens the preview once', (
    tester,
  ) async {
    // Not through pumpApp: the file is there from the first frame.
    final source = FakeIncomingOpmlSource(pending: [_file(_opml)]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          incomingOpmlSourceProvider.overrideWithValue(source),
          podcastRepositoryProvider.overrideWithValue(FakePodcastRepository()),
          episodeStateRepositoryProvider.overrideWithValue(
            FakeEpisodeStateRepository(),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: OpmlOpenAutomation(
            // The app's screens watch the subscriptions from the start.
            child: Scaffold(
              body: Consumer(
                builder: (context, ref, _) {
                  ref.watch(subscriptionsProvider);
                  return const Text('home');
                },
              ),
            ),
          ),
        ),
      ),
    );
    // The flow awaits the subscriptions stream before it navigates.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();

    expect(source.listenCalls, 1);
    expect(find.text(l10n.opmlImportTitle), findsOneWidget);

    // Back home: the file does not come again.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
    expect(find.text(l10n.opmlImportTitle), findsNothing);
    expect(source.pending, isEmpty);
  });

  testWidgets('a malformed file shows the not-OPML error, no preview', (
    tester,
  ) async {
    final source = FakeIncomingOpmlSource();
    await _pump(tester, source);

    source.open(_file('just text'));
    await tester.pumpAndSettle();

    expect(find.text(l10n.opmlErrorNotOpml), findsOneWidget);
    expect(find.text(l10n.opmlImportTitle), findsNothing);
  });

  testWidgets('an OPML without podcasts shows the existing message', (
    tester,
  ) async {
    final source = FakeIncomingOpmlSource();
    await _pump(tester, source);

    source.open(_file('<opml version="2.0"><body/></opml>'));
    await tester.pumpAndSettle();

    expect(find.text(l10n.opmlNoPodcastsFound), findsOneWidget);
    expect(find.text(l10n.opmlImportTitle), findsNothing);
  });

  for (final (failure, message) in [
    (OpenedOpmlFailure.tooLarge, l10n.opmlErrorTooLarge),
    (OpenedOpmlFailure.unreadable, l10n.opmlErrorRead),
  ]) {
    testWidgets('a file the system could not read: $failure', (tester) async {
      final source = FakeIncomingOpmlSource();
      await _pump(tester, source);

      source.open(OpenedOpmlFile(fileName: 'x.opml', failure: failure));
      await tester.pumpAndSettle();

      expect(find.text(message), findsOneWidget);
      expect(find.text(l10n.opmlImportTitle), findsNothing);
    });
  }
}
