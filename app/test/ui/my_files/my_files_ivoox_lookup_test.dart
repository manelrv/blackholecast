import 'dart:async';
import 'dart:io';

import 'package:blackholecast/data/feed/feed_fetcher.dart'
    show FeedFetchErrorKind, FeedFetchException;
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_ivoox.dart';
import '../../support/fake_local_files.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/local_file_samples.dart';
import 'my_files_helpers.dart';
import 'my_files_menu_test.dart' show openMenu;

/// S16 of `odd/tasks/i42-local-audio.md` (also S4, S15): "Look up on iVoox"
/// per file, only when the name carries an iVoox id and nothing matched
/// locally; it asks iVoox only when tapped, fills the row and offers Follow.
final _name = 'doctordoom-ivoox$ivooxFixtureAudioId.mp3';

LocalFile _file({
  String id = 'a',
  String? originalName,
  bool titleFinal = false,
}) => localFileOf(
  id,
  title: 'doctordoom-ivoox$ivooxFixtureAudioId',
  originalName: originalName ?? _name,
  titleFinal: titleFinal,
);

void main() {
  late FakeIvoox ivoox;
  late FakeLocalFileLibrary library;
  late FakePodcastRepository podcasts;

  Future<void> open(WidgetTester tester, [LocalFile? file]) async {
    ivoox = FakeIvoox();
    library = FakeLocalFileLibrary([file ?? _file()]);
    podcasts = FakePodcastRepository();
    await openMyFiles(
      tester,
      library: library,
      repository: podcasts,
      overrides: [httpClientProvider.overrideWithValue(ivoox.client)],
    );
  }

  Future<void> lookUp(WidgetTester tester) async {
    await openMenu(tester, 'a');
    await tester.tap(find.text(l10n.myFilesLookUpIvoox));
    await tester.pumpAndSettle();
  }

  group('the action', () {
    testWidgets('is offered for a file named with an iVoox id whose title is '
        'still the file name', (tester) async {
      await open(tester);
      await openMenu(tester, 'a');
      expect(find.text(l10n.myFilesLookUpIvoox), findsOneWidget);
    });

    testWidgets('is not offered without an iVoox id in the name', (
      tester,
    ) async {
      await open(tester, _file(originalName: 'lecture.mp3'));
      await openMenu(tester, 'a');
      expect(find.text(l10n.myFilesLookUpIvoox), findsNothing);
    });

    testWidgets('is not offered once the title is settled (a tag or a local '
        'match gave it)', (tester) async {
      await open(tester, _file(titleFinal: true));
      await openMenu(tester, 'a');
      expect(find.text(l10n.myFilesLookUpIvoox), findsNothing);
    });

    testWidgets('never asks iVoox before it is tapped', (tester) async {
      await open(tester);
      await openMenu(tester, 'a');
      expect(ivoox.requests, isEmpty);
    });
  });

  group('a lookup', () {
    testWidgets('shows progress, fills the row and offers to follow', (
      tester,
    ) async {
      await open(tester);
      ivoox.hold = Completer<void>();
      await openMenu(tester, 'a');
      await tester.tap(find.text(l10n.myFilesLookUpIvoox));
      await tester.pump();
      await tester.pump();
      expect(find.text(l10n.myFilesLookupProgress), findsOneWidget);

      ivoox.hold!.complete();
      await tester.pumpAndSettle();
      expect(find.text(l10n.myFilesLookupProgress), findsNothing);
      expect(find.text(l10n.myFilesLookupFoundTitle), findsOneWidget);
      expect(
        find.widgetWithText(
          TextButton,
          l10n.myFilesLookupFollow('Fixture podcast'),
        ),
        findsOneWidget,
      );
      final stored = (await library.get('a'))!;
      expect(stored.title, 'Fixture episode title');
      expect(stored.titleFinal, isTrue);
      expect(stored.album, 'Fixture podcast');
      expect(stored.coverUrl, Uri.parse('https://img.example.com/episode.jpg'));
      // Nothing is followed until the user says so.
      expect(podcasts.subscribeCalls, isEmpty);

      await tester.tap(find.text(l10n.myFilesLookupClose));
      await tester.pumpAndSettle();
      expect(find.text('Fixture episode title'), findsOneWidget);
      // The title is settled now: the action is gone.
      await openMenu(tester, 'a');
      expect(find.text(l10n.myFilesLookUpIvoox), findsNothing);
    });

    testWidgets('only iVoox is asked, with the id and not the file name', (
      tester,
    ) async {
      await open(tester);
      await lookUp(tester);
      expect(ivoox.requests, isNotEmpty);
      for (final request in ivoox.requests) {
        expect({
          'www.ivoox.com',
          'feeds.ivoox.com',
        }, contains(request.url.host));
        expect(request.url.toString(), isNot(contains('doctordoom')));
        expect(request.url.toString(), isNot(contains('.mp3')));
      }
      // Never the audio.
      expect(ivoox.urls.where((u) => u.path.endsWith('.mp3')), isEmpty);
    });

    testWidgets('Follow subscribes to the podcast through the normal flow', (
      tester,
    ) async {
      await open(tester);
      await lookUp(tester);
      await tester.tap(
        find.widgetWithText(
          TextButton,
          l10n.myFilesLookupFollow('Fixture podcast'),
        ),
      );
      await tester.pumpAndSettle();
      expect(podcasts.subscribeCalls.map((c) => c.feedUrl), [ivooxFixtureFeed]);
      expect(
        find.text(l10n.myFilesLookupFollowing('Fixture podcast')),
        findsOneWidget,
      );
    });

    testWidgets('a podcast that is already followed is not offered', (
      tester,
    ) async {
      ivoox = FakeIvoox();
      library = FakeLocalFileLibrary([_file()]);
      podcasts = FakePodcastRepository([
        Podcast(feedUrl: ivooxFixtureFeed, title: 'Fixture podcast'),
      ]);
      await openMyFiles(
        tester,
        library: library,
        repository: podcasts,
        overrides: [httpClientProvider.overrideWithValue(ivoox.client)],
      );
      await lookUp(tester);
      expect(find.text(l10n.myFilesLookupFoundTitle), findsOneWidget);
      expect(find.textContaining('Follow'), findsNothing);
      expect((await library.get('a'))!.title, 'Fixture episode title');
    });

    testWidgets('a follow that fails says so and keeps the filled row', (
      tester,
    ) async {
      await open(tester);
      podcasts.error = const FeedFetchException(
        FeedFetchErrorKind.network,
        'offline',
      );
      await lookUp(tester);
      await tester.tap(
        find.widgetWithText(
          TextButton,
          l10n.myFilesLookupFollow('Fixture podcast'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(l10n.feedErrorNetwork), findsOneWidget);
      expect((await library.get('a'))!.title, 'Fixture episode title');
    });
  });

  group('a lookup that fails leaves the row unchanged and says why', () {
    Future<void> expectUnchanged(WidgetTester tester, String message) async {
      await lookUp(tester);
      expect(find.text(message), findsOneWidget);
      expect(find.text(l10n.myFilesLookupProgress), findsNothing);
      final stored = (await library.get('a'))!;
      expect(stored.title, 'doctordoom-ivoox$ivooxFixtureAudioId');
      expect(stored.titleFinal, isFalse);
      expect(stored.artist, isNull);
      expect(stored.album, isNull);
      expect(stored.coverUrl, isNull);
      expect(podcasts.subscribeCalls, isEmpty);
      // No retry loop: nothing is asked after the answer.
      final asked = ivoox.requests.length;
      await tester.pump(const Duration(minutes: 1));
      expect(ivoox.requests.length, asked);
      // And it can be asked again by hand.
      await openMenu(tester, 'a');
      expect(find.text(l10n.myFilesLookUpIvoox), findsOneWidget);
    }

    testWidgets('page not found', (tester) async {
      await open(tester);
      ivoox.pageStatus = 404;
      await expectUnchanged(tester, l10n.myFilesLookupNotFound);
    });

    testWidgets('no podcast on the page', (tester) async {
      await open(tester);
      ivoox.page = ivooxEpisodePage(partOfSeries: false);
      await expectUnchanged(tester, l10n.myFilesLookupNotFound);
    });

    testWidgets('episode missing from the feed', (tester) async {
      await open(tester);
      ivoox.feed = ivooxFeed(withItem: false);
      await expectUnchanged(tester, l10n.myFilesLookupNotFound);
    });

    testWidgets('network error', (tester) async {
      await open(tester);
      ivoox.failure = const SocketException('offline');
      await expectUnchanged(tester, l10n.myFilesLookupNetworkError);
    });

    testWidgets('parse error', (tester) async {
      await open(tester);
      ivoox.feed = '<html>not a feed</html>';
      await expectUnchanged(tester, l10n.myFilesLookupParseError);
    });
  });
}
