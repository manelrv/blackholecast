import 'package:blackholecast/ui/settings/settings_screen.dart'
    show SettingsSection;

import 'dart:async';
import 'dart:convert';

import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/data/opml/opml_parser.dart';
import 'package:blackholecast/domain/opml_feed.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_repository.dart'
    show normalizeFeedUrl;
import 'package:blackholecast/state/opml_import_controller.dart';
import 'package:blackholecast/ui/opml/opml_import_screen.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_episode_state_repository.dart';
import '../support/fake_opml_files.dart';
import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

/// Fails the subscribes of [failing] with [failure].
class FlakyRepository extends FakePodcastRepository {
  FlakyRepository({
    this.failing = const {},
    this.failure = const FeedFetchException(FeedFetchErrorKind.network, 'x'),
  });

  Set<String> failing;
  final FeedFetchException failure;

  @override
  Future<Podcast> subscribe(
    Uri feedUrl, {
    FeedCredentials? credentials,
    FeedUpdated? previewFeed,
  }) async {
    if (failing.contains(feedUrl.toString())) {
      subscribeCalls.add(SubscribeCall(feedUrl, credentials));
      await gate;
      throw failure;
    }
    return await super.subscribe(
      feedUrl,
      credentials: credentials,
      previewFeed: previewFeed,
    );
  }
}

const _opml = '''<?xml version="1.0"?>
<opml version="2.0"><body>
  <outline type="rss" text="Orbit Notes" xmlUrl="https://orbit.example.com/feed.xml"/>
  <outline type="rss" text="Night Garden" xmlUrl="https://garden.example.org/rss"/>
  <outline type="rss" text="Slow Tide" xmlUrl="https://slowtide.example.net/p.rss"/>
</body></opml>''';

Future<void> pump(
  WidgetTester tester, {
  FakePodcastRepository? repository,
  FakeOpmlFilePicker? picker,
  FakeFileSharer? sharer,
  FakeEpisodeStateRepository? states,
  String locale = 'en',
}) => pumpApp(
  tester,
  repository ?? FakePodcastRepository(),
  locale: locale,
  episodeStates: states,
  overrides: [
    opmlFilePickerProvider.overrideWithValue(picker ?? FakeOpmlFilePicker()),
    fileSharerProvider.overrideWithValue(sharer ?? FakeFileSharer()),
  ],
);

/// Opens Settings, whose Subscriptions group holds the OPML import and export
/// (the You tab no longer has an OPML entry).
Future<void> openSettings(WidgetTester tester) async {
  await openSettingsSection(tester, l10n.settingsTitle, SettingsSection.data);
}

Future<void> tapSettingsImport(WidgetTester tester) async {
  await openSettings(tester);
  await tapSettingsItem(tester, l10n.opmlImportAction);
}

Future<void> tapSettingsItem(WidgetTester tester, String title) async {
  // The Subscriptions group sits below the fold of a Settings screen.
  await tester.scrollUntilVisible(find.text(title), 200);
  await tester.tap(find.text(title));
  // The flows await the picker and the repository before they navigate.
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pumpAndSettle();
}

/// Taps the preview's Import button and answers the start-point question.
Future<void> tapImport(WidgetTester tester, int count, {String? choice}) async {
  await tester.tap(
    find.widgetWithText(FilledButton, l10n.opmlImportButton(count)),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(choice ?? l10n.opmlStartAllUnplayed));
  // Past the dialog's exit animation.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  group('entry points', () {
    testWidgets('the empty library offers Import OPML, then the preview', (
      tester,
    ) async {
      final picker = FakeOpmlFilePicker(bytes: utf8.encode(_opml));
      await pump(tester, picker: picker);

      await tester.tap(
        find.widgetWithText(OutlinedButton, l10n.opmlImportAction),
      );
      await tester.pumpAndSettle();

      expect(picker.calls, 1);
      expect(find.text(l10n.opmlImportTitle), findsOneWidget);
      expect(find.text('Orbit Notes'), findsOneWidget);
      expect(find.text('orbit.example.com'), findsOneWidget);
      expect(find.text(l10n.opmlFoundCount(3)), findsOneWidget);
    });

    testWidgets('a library with podcasts has no Import OPML button', (
      tester,
    ) async {
      await pump(tester, repository: FakePodcastRepository([podcastOf('A')]));
      expect(find.text(l10n.opmlImportAction), findsNothing);
    });

    testWidgets('settings has import and export with a privacy note', (
      tester,
    ) async {
      await pump(tester);
      await openSettings(tester);
      await tester.scrollUntilVisible(
        find.text(l10n.settingsExportOpmlHint),
        200,
      );
      expect(find.text(l10n.opmlImportAction), findsOneWidget);
      expect(find.text(l10n.settingsExportOpml), findsOneWidget);
      expect(find.text(l10n.settingsExportOpmlHint), findsOneWidget);
    });

    testWidgets('the empty library and Settings use the same import label', (
      tester,
    ) async {
      await pump(tester);
      expect(l10n.opmlImportAction, 'Import OPML');
      expect(
        find.widgetWithText(OutlinedButton, 'Import OPML'),
        findsOneWidget,
      );
      await openSettings(tester);
      await tester.scrollUntilVisible(find.text('Import OPML'), 200);
      expect(find.text('Import OPML'), findsOneWidget);
      expect(find.text('Export OPML'), findsOneWidget);
      expect(find.textContaining('(OPML)'), findsNothing);
    });

    testWidgets('settings import opens the preview', (tester) async {
      await pump(tester, picker: FakeOpmlFilePicker(bytes: utf8.encode(_opml)));
      await tapSettingsImport(tester);
      expect(find.text('Night Garden'), findsOneWidget);
    });

    testWidgets('cancelling the picker stays where it was', (tester) async {
      await pump(tester, picker: FakeOpmlFilePicker());
      await tapSettingsImport(tester);
      // Back on Settings.
      expect(find.text(l10n.opmlImportAction), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
    });
  });

  group('file errors', () {
    Future<void> expectError(
      WidgetTester tester,
      FakeOpmlFilePicker picker,
      String message,
    ) async {
      await pump(tester, picker: picker);
      await tapSettingsImport(tester);
      expect(find.text(message), findsOneWidget);
      expect(find.text(l10n.opmlImportTitle), findsNothing);
    }

    testWidgets('not OPML', (tester) async {
      await expectError(
        tester,
        FakeOpmlFilePicker(bytes: utf8.encode('just text')),
        l10n.opmlErrorNotOpml,
      );
    });

    testWidgets('too large', (tester) async {
      await expectError(
        tester,
        FakeOpmlFilePicker(
          error: const OpmlParseException(OpmlParseErrorKind.tooLarge),
        ),
        l10n.opmlErrorTooLarge,
      );
    });

    testWidgets('unreadable', (tester) async {
      await expectError(
        tester,
        FakeOpmlFilePicker(error: StateError('io')),
        l10n.opmlErrorRead,
      );
    });

    testWidgets('no podcasts in it', (tester) async {
      await expectError(
        tester,
        FakeOpmlFilePicker(
          bytes: utf8.encode('<opml><body><outline text="x"/></body></opml>'),
        ),
        l10n.opmlNoPodcastsFound,
      );
    });
  });

  group('preview', () {
    testWidgets('subscribed podcasts are marked and unselected', (
      tester,
    ) async {
      final repository = FakePodcastRepository([
        Podcast(
          feedUrl: Uri.parse('https://garden.example.org/rss'),
          title: 'Night Garden',
        ),
      ]);
      await pump(
        tester,
        repository: repository,
        picker: FakeOpmlFilePicker(bytes: utf8.encode(_opml)),
      );
      await tapSettingsImport(tester);

      expect(find.textContaining(l10n.opmlAlreadySubscribed), findsOneWidget);
      expect(
        find.widgetWithText(FilledButton, l10n.opmlImportButton(2)),
        findsOneWidget,
      );
      final garden = tester.widget<CheckboxListTile>(
        find.widgetWithText(CheckboxListTile, 'Night Garden'),
      );
      expect(garden.value, isFalse);
      expect(garden.onChanged, isNull);
    });

    testWidgets('select none and select all update the button', (tester) async {
      await pump(tester, picker: FakeOpmlFilePicker(bytes: utf8.encode(_opml)));
      await tapSettingsImport(tester);

      await tester.tap(find.text(l10n.opmlSelectNone));
      await tester.pump();
      var button = tester.widget<FilledButton>(find.byType(FilledButton));
      expect(button.onPressed, isNull);

      await tester.tap(find.text('Slow Tide'));
      await tester.pump();
      expect(
        find.widgetWithText(FilledButton, l10n.opmlImportButton(1)),
        findsOneWidget,
      );

      await tester.tap(find.text(l10n.opmlSelectAll));
      await tester.pump();
      button = tester.widget<FilledButton>(find.byType(FilledButton));
      expect(button.onPressed, isNotNull);
      expect(find.text(l10n.opmlImportButton(3)), findsOneWidget);
    });
  });

  group('start point (S3)', () {
    final oneFeed = utf8.encode(
      '<opml><body><outline type="rss" text="Orbit" '
      'xmlUrl="https://orbit.example.com/feed.xml"/></body></opml>',
    );

    Podcast orbit() => Podcast(
      feedUrl: Uri.parse('https://orbit.example.com/feed.xml'),
      title: 'Orbit',
      episodes: [
        episodeOf('old', publishedAt: DateTime.utc(2020)),
        episodeOf('future', publishedAt: DateTime.utc(2999)),
      ],
    );

    Future<void> openPreview(
      WidgetTester tester, {
      FakePodcastRepository? repository,
      FakeEpisodeStateRepository? states,
    }) async {
      await pump(
        tester,
        repository: repository,
        states: states,
        picker: FakeOpmlFilePicker(bytes: oneFeed),
      );
      await tapSettingsImport(tester);
    }

    testWidgets('asks once, with both options and the explanation', (
      tester,
    ) async {
      final repository = FakePodcastRepository()..result = orbit();
      await openPreview(tester, repository: repository);
      await tester.tap(
        find.widgetWithText(FilledButton, l10n.opmlImportButton(1)),
      );
      await tester.pumpAndSettle();

      expect(find.text(l10n.opmlStartTitle), findsOneWidget);
      expect(find.text(l10n.opmlStartOnlyNew), findsOneWidget);
      expect(find.text(l10n.opmlStartOnlyNewHint), findsOneWidget);
      expect(find.text(l10n.opmlStartAllUnplayed), findsOneWidget);
      expect(repository.subscribeCalls, isEmpty);

      await tester.tap(find.text(l10n.opmlStartAllUnplayed));
      await tester.pumpAndSettle();
      expect(repository.subscribeCalls, hasLength(1));
      expect(find.text(l10n.opmlStartTitle), findsNothing);
    });

    testWidgets('the Spanish texts are the ones the user wrote', (
      tester,
    ) async {
      final es = lookupAppLocalizations(const Locale('es'));
      expect(es.opmlStartTitle, '¿Desde dónde quieres empezar?');
      expect(es.opmlStartOnlyNew, 'Solo lo nuevo');
      expect(
        es.opmlStartOnlyNewHint,
        'Lo anterior queda como escuchado; lo tienes siempre en «Todos» y '
        'puedes recuperarlo cuando quieras.',
      );
      expect(es.opmlStartAllUnplayed, 'Todo sin escuchar');
    });

    testWidgets('no question when the import adds no new podcast', (
      tester,
    ) async {
      final repository = FakePodcastRepository();
      final feedUrl = Uri.parse('https://orbit.example.com/feed.xml');
      final controller = OpmlImportController(
        repository: repository,
        feeds: [OpmlFeed(feedUrl: feedUrl, title: 'Orbit')],
        subscribed: {normalizeFeedUrl(feedUrl)},
      );
      // The preview never selects a followed podcast; force it to reach the
      // button with nothing new.
      controller.entries.single.selected = true;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: OpmlImportScreen(controller: controller),
        ),
      );
      await tester.tap(
        find.widgetWithText(FilledButton, l10n.opmlImportButton(1)),
      );
      await tester.pumpAndSettle();

      expect(find.text(l10n.opmlStartTitle), findsNothing);
      expect(repository.subscribeCalls, hasLength(1));
    });

    testWidgets('dismissing the question cancels the import', (tester) async {
      final repository = FakePodcastRepository()..result = orbit();
      final states = FakeEpisodeStateRepository();
      await openPreview(tester, repository: repository, states: states);
      await tester.tap(
        find.widgetWithText(FilledButton, l10n.opmlImportButton(1)),
      );
      await tester.pumpAndSettle();

      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      expect(find.text(l10n.opmlStartTitle), findsNothing);
      expect(
        find.widgetWithText(FilledButton, l10n.opmlImportButton(1)),
        findsOneWidget,
      );
      expect(repository.subscribeCalls, isEmpty);
      expect(states.markPlayedCalls, isEmpty);
    });

    testWidgets('everything unplayed imports as before, no episode state', (
      tester,
    ) async {
      final repository = FakePodcastRepository()..result = orbit();
      final states = FakeEpisodeStateRepository();
      await openPreview(tester, repository: repository, states: states);
      await tapImport(tester, 1);
      await tester.pumpAndSettle();

      expect(find.text(l10n.opmlSummaryAdded(1)), findsOneWidget);
      expect(states.markPlayedCalls, isEmpty);
    });

    testWidgets('only the new marks the earlier episodes played', (
      tester,
    ) async {
      final repository = FakePodcastRepository()..result = orbit();
      final states = FakeEpisodeStateRepository();
      await openPreview(tester, repository: repository, states: states);
      await tapImport(tester, 1, choice: l10n.opmlStartOnlyNew);
      await tester.pumpAndSettle();

      expect(find.text(l10n.opmlSummaryAdded(1)), findsOneWidget);
      expect(states.markPlayedCalls.map((c) => c.$2), ['old']);
    });
  });

  group('import', () {
    testWidgets('shows progress, then the summary with failures', (
      tester,
    ) async {
      final repository = FlakyRepository(
        failing: {'https://slowtide.example.net/p.rss'},
      );
      final gate = Completer<void>();
      repository.gate = gate.future;
      await pump(
        tester,
        repository: repository,
        picker: FakeOpmlFilePicker(bytes: utf8.encode(_opml)),
      );
      await tapSettingsImport(tester);

      await tapImport(tester, 3);
      await tester.pump();
      await tester.pump();
      expect(find.text(l10n.opmlImporting), findsOneWidget);
      expect(find.text(l10n.opmlProgress(0, 3)), findsOneWidget);
      expect(find.text(l10n.opmlCancelImport), findsOneWidget);

      gate.complete();
      await tester.pumpAndSettle();

      expect(find.text(l10n.opmlSummaryAdded(2)), findsOneWidget);
      expect(find.text(l10n.opmlSummaryFailed(1)), findsOneWidget);
      expect(find.text('Slow Tide'), findsOneWidget);
      expect(find.text(l10n.feedErrorNetwork), findsOneWidget);
      expect(find.text(l10n.opmlRetryFailed), findsOneWidget);
    });

    for (final status in [404, 410]) {
      testWidgets('a $status failure says the podcast no longer exists, '
          'with no retry (S1, S2)', (tester) async {
        final repository = FlakyRepository(
          failing: {'https://slowtide.example.net/p.rss'},
          failure: FeedFetchException(
            FeedFetchErrorKind.notFound,
            'x',
            statusCode: status,
          ),
        );
        await pump(
          tester,
          repository: repository,
          picker: FakeOpmlFilePicker(bytes: utf8.encode(_opml)),
        );
        await tapSettingsImport(tester);
        await tapImport(tester, 3);
        await tester.pumpAndSettle();

        expect(find.text(l10n.opmlSummaryFailed(1)), findsOneWidget);
        expect(
          find.text('This podcast no longer exists on its server.'),
          findsOneWidget,
        );
        expect(find.text(l10n.opmlRetryFailed), findsNothing);
      });
    }

    testWidgets('a too large failure offers no retry (S2)', (tester) async {
      final repository = FlakyRepository(
        failing: {'https://slowtide.example.net/p.rss'},
        failure: const FeedFetchException(FeedFetchErrorKind.tooLarge, 'x'),
      );
      await pump(
        tester,
        repository: repository,
        picker: FakeOpmlFilePicker(bytes: utf8.encode(_opml)),
      );
      await tapSettingsImport(tester);
      await tapImport(tester, 3);
      await tester.pumpAndSettle();

      expect(find.text(l10n.feedErrorTooLarge), findsOneWidget);
      expect(find.text(l10n.opmlRetryFailed), findsNothing);
    });

    testWidgets('retry imports the failed podcast', (tester) async {
      final repository = FlakyRepository(
        failing: {'https://slowtide.example.net/p.rss'},
      );
      await pump(
        tester,
        repository: repository,
        picker: FakeOpmlFilePicker(bytes: utf8.encode(_opml)),
      );
      await tapSettingsImport(tester);
      await tapImport(tester, 3);
      await tester.pumpAndSettle();

      repository.failing = {};
      repository.subscribeCalls.clear();
      await tester.tap(find.text(l10n.opmlRetryFailed));
      await tester.pumpAndSettle();

      expect(repository.subscribeCalls.map((c) => c.feedUrl.host), [
        'slowtide.example.net',
      ]);
      expect(find.text(l10n.opmlSummaryAdded(3)), findsOneWidget);
      expect(find.text(l10n.opmlRetryFailed), findsNothing);
    });

    testWidgets('summary counts podcasts that were already subscribed', (
      tester,
    ) async {
      final repository = FakePodcastRepository([
        Podcast(
          feedUrl: Uri.parse('https://garden.example.org/rss'),
          title: 'Night Garden',
        ),
      ]);
      await pump(
        tester,
        repository: repository,
        picker: FakeOpmlFilePicker(bytes: utf8.encode(_opml)),
      );
      await tapSettingsImport(tester);
      await tapImport(tester, 2);
      await tester.pumpAndSettle();

      expect(find.text(l10n.opmlSummaryAdded(2)), findsOneWidget);
      expect(find.text(l10n.opmlSummaryAlreadySubscribed(1)), findsOneWidget);
      await tester.tap(find.text(l10n.opmlDone));
      await tester.pumpAndSettle();
      // Back on Settings.
      expect(find.text(l10n.opmlImportAction), findsOneWidget);
    });

    testWidgets('cancel keeps what was imported and says what was not', (
      tester,
    ) async {
      final repository = FakePodcastRepository();
      final gate = Completer<void>();
      repository.gate = gate.future;
      final six = [
        for (var i = 1; i <= 6; i++)
          '<outline type="rss" text="Show $i" xmlUrl="https://s$i.example.com/f"/>',
      ].join();
      await pump(
        tester,
        repository: repository,
        picker: FakeOpmlFilePicker(
          bytes: utf8.encode('<opml><body>$six</body></opml>'),
        ),
      );
      await tapSettingsImport(tester);
      await tapImport(tester, 6);
      await tester.pump();
      await tester.pump();
      expect(repository.subscribeCalls, hasLength(4));
      await tester.tap(find.text(l10n.opmlCancelImport));
      await tester.pump();
      gate.complete();
      await tester.pumpAndSettle();

      expect(repository.subscribeCalls, hasLength(4));
      expect(find.text(l10n.opmlSummaryAdded(4)), findsOneWidget);
      expect(find.text(l10n.opmlSummaryCancelled(2)), findsOneWidget);
    });
  });

  group('export', () {
    testWidgets('shares the OPML file named by date', (tester) async {
      final sharer = FakeFileSharer();
      await pump(
        tester,
        repository: FakePodcastRepository([
          podcastOf('Zeta'),
          podcastOf('Alpha'),
        ]),
        sharer: sharer,
      );
      await openSettings(tester);
      await tapSettingsItem(tester, l10n.settingsExportOpml);

      final file = sharer.shared.single;
      expect(
        file.fileName,
        matches(
          RegExp(r'^blackholecast-subscriptions-\d{4}-\d{2}-\d{2}\.opml$'),
        ),
      );
      expect(file.mimeType, 'text/x-opml');
      expect(file.origin, isNotNull);
      final feeds = parseOpml(file.bytes);
      expect(feeds.map((f) => f.title), ['Alpha', 'Zeta']);
    });

    testWidgets('says so when there is nothing to export', (tester) async {
      final sharer = FakeFileSharer();
      await pump(tester, sharer: sharer);
      await openSettings(tester);
      await tapSettingsItem(tester, l10n.settingsExportOpml);
      expect(sharer.shared, isEmpty);
      expect(find.text(l10n.opmlExportEmpty), findsOneWidget);
    });

    testWidgets('says so when the share sheet fails', (tester) async {
      final sharer = FakeFileSharer()..error = StateError('no');
      await pump(
        tester,
        repository: FakePodcastRepository([podcastOf('Alpha')]),
        sharer: sharer,
      );
      await openSettings(tester);
      await tapSettingsItem(tester, l10n.settingsExportOpml);
      expect(find.text(l10n.opmlExportFailed), findsOneWidget);
    });
  });

  testWidgets('strings are translated', (tester) async {
    await pump(tester, locale: 'es');
    final es = lookupAppLocalizations(const Locale('es'));
    expect(find.text(es.opmlImportAction), findsOneWidget);
    expect(es.opmlSummaryAdded(1), '1 podcast añadido');
    final ca = lookupAppLocalizations(const Locale('ca'));
    expect(ca.opmlImportButton(2), 'Importar 2 pòdcasts');
    expect(ca.opmlSummaryFailed(1), '1 ha fallat');
  });
}
