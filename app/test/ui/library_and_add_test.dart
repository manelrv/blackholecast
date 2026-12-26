import 'dart:async';

import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/feed_refresh.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_podcast_repository.dart';
import '../support/fake_search_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

Future<void> openAdd(WidgetTester tester) async {
  await openTab(tester, ShellTab.search);
}

Future<void> typeUrl(WidgetTester tester, String url) async {
  await tester.enterText(find.byKey(const ValueKey('search-field')), url);
  await tester.pump();
}

Future<void> submit(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(FilledButton, l10n.searchAddButton));
  await tester.pumpAndSettle();
}

void main() {
  group('library', () {
    testWidgets('empty state explains how to add a podcast', (tester) async {
      await pumpApp(tester, FakePodcastRepository());

      expect(find.byKey(const ValueKey("library-title")), findsOneWidget);
      expect(find.text('BlackholeCast'), findsNothing);
      expect(find.text(l10n.homeEmptyLibrary), findsOneWidget);
      expect(find.text(l10n.homeEmptyLibraryHint), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);
    });

    testWidgets('marks a feed whose saved login cannot be read', (
      tester,
    ) async {
      final repo = FakePodcastRepository([
        podcastOf('Alpha'),
        podcastOf('Beta'),
      ]);
      repo.setProblem(
        podcastOf('Alpha').feedUrl,
        RefreshProblem.loginUnreadable,
      );
      await pumpApp(tester, repo);

      expect(find.byTooltip(l10n.libraryLoginUnreadable), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(ValueKey(podcastOf('Alpha').feedUrl)),
          matching: find.byTooltip(l10n.libraryLoginUnreadable),
        ),
        findsOneWidget,
      );
    });

    testWidgets('lists subscriptions as a grid of titles, by title', (
      tester,
    ) async {
      final repo = FakePodcastRepository([
        podcastOf('beta', author: 'Bea', episodes: [episodeOf('a')]),
        podcastOf(
          'Alpha',
          author: 'Al',
          episodes: [episodeOf('a'), episodeOf('b')],
        ),
      ]);
      await pumpApp(tester, repo);

      expect(find.text(l10n.homeEmptyLibrary), findsNothing);
      final titles = [
        for (final title in ['Alpha', 'beta'])
          tester
              .widget<Text>(
                find.descendant(
                  of: libraryPodcast(title),
                  matching: find.byType(Text),
                ),
              )
              .data,
      ];
      expect(titles, ['Alpha', 'beta']);
      // Grid order: Alpha first, then beta, left to right.
      expect(
        tester.getTopLeft(libraryPodcast('Alpha')).dx,
        lessThan(tester.getTopLeft(libraryPodcast('beta')).dx),
      );
    });

    testWidgets('tapping a podcast opens it', (tester) async {
      await pumpApp(
        tester,
        FakePodcastRepository([
          podcastOf('Alpha', episodes: [episodeOf('Pilot')]),
        ]),
      );
      await tester.tap(find.text('Alpha'));
      await tester.pumpAndSettle();

      expect(find.text('Pilot'), findsOneWidget);
    });

    testWidgets('cover falls back to a placeholder when the image fails', (
      tester,
    ) async {
      await pumpApp(
        tester,
        FakePodcastRepository([
          podcastOf('Alpha', imageUrl: Uri.parse('https://example.com/c.jpg')),
        ]),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.podcasts), findsOneWidget);
    });
  });

  group('add podcast', () {
    testWidgets('has an autofocused URL field and hides credentials', (
      tester,
    ) async {
      await pumpApp(tester, FakePodcastRepository());
      await openAdd(tester);

      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('search-field')),
      );
      expect(field.autofocus, isTrue);
      // Mostly used to type podcast names: a text keyboard with a Search key
      // (URLs can still be pasted or typed).
      expect(field.keyboardType, TextInputType.text);
      expect(field.textInputAction, TextInputAction.search);
      expect(field.textCapitalization, TextCapitalization.none);
      expect(field.autocorrect, isFalse);
      expect(find.byKey(const ValueKey('discover-explore')), findsOneWidget);
      expect(find.text(l10n.privateFeedLabel), findsNothing);
      expect(
        find.widgetWithText(FilledButton, l10n.searchAddButton),
        findsNothing,
      );

      await typeUrl(tester, 'example.com/feed.xml');
      await tester.pump();
      expect(find.byKey(const ValueKey('discover-explore')), findsNothing);
      expect(find.text(l10n.privateFeedLabel), findsOneWidget);
      expect(find.widgetWithText(TextField, l10n.usernameLabel), findsNothing);
      expect(find.widgetWithText(TextField, l10n.passwordLabel), findsNothing);
    });

    testWidgets(
      'success opens the podcast on top of the Search tab and subscribes',
      (tester) async {
        final repo = FakePodcastRepository()
          ..result = podcastOf('Alpha', episodes: [episodeOf('Pilot')]);
        await pumpApp(tester, repo);
        await openAdd(tester);
        await typeUrl(tester, 'https://example.com/alpha.xml');
        await submit(tester);

        // Podcast screen on top of the search screen, inside the Search tab.
        expect(find.text('Pilot'), findsOneWidget);
        expect(find.text(l10n.searchAddButton), findsNothing);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('search-field')), findsOneWidget);
        await openTab(tester, ShellTab.library);
        expect(find.text(l10n.homeEmptyLibraryHint), findsNothing);
        expect(libraryPodcast('Alpha'), findsOneWidget);
      },
    );

    testWidgets('a URL without scheme gets https://', (tester) async {
      final repo = FakePodcastRepository();
      await pumpApp(tester, repo);
      await openAdd(tester);
      await typeUrl(tester, '  example.com/feed.xml ');
      await submit(tester);

      expect(
        repo.subscribeCalls.single.feedUrl.toString(),
        'https://example.com/feed.xml',
      );
      expect(repo.subscribeCalls.single.credentials, isNull);
    });

    testWidgets('an explicit http:// scheme is kept', (tester) async {
      final repo = FakePodcastRepository();
      await pumpApp(tester, repo);
      await openAdd(tester);
      await typeUrl(tester, 'http://example.com/feed.xml');
      await submit(tester);

      expect(repo.subscribeCalls.single.feedUrl.scheme, 'http');
    });

    for (final input in ['', '   ']) {
      testWidgets(
        'Enter on blank input "$input" shows validation, no request',
        (tester) async {
          final repo = FakePodcastRepository();
          await pumpApp(tester, repo);
          await openAdd(tester);
          await typeUrl(tester, input);
          await tester.testTextInput.receiveAction(TextInputAction.done);
          await tester.pumpAndSettle();

          expect(find.text(l10n.feedUrlInvalid), findsOneWidget);
          expect(repo.subscribeCalls, isEmpty);
        },
      );
    }

    testWidgets('plain text searches and hides the URL controls', (
      tester,
    ) async {
      final repo = FakePodcastRepository();
      final search = FakeSearchRepository();
      await pumpApp(
        tester,
        repo,
        overrides: [searchRepositoryProvider.overrideWithValue(search)],
      );
      await openAdd(tester);
      await typeUrl(tester, 'not a url');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(search.queries, ['not a url']);
      expect(find.text(l10n.privateFeedLabel), findsNothing);
      expect(
        find.widgetWithText(FilledButton, l10n.searchAddButton),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('discover-explore')), findsNothing);
      expect(repo.subscribeCalls, isEmpty);
    });

    testWidgets('private feed toggle passes credentials', (tester) async {
      final repo = FakePodcastRepository();
      await pumpApp(tester, repo);
      await openAdd(tester);
      await typeUrl(tester, 'https://example.com/p.xml');
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, l10n.usernameLabel),
        'user',
      );
      await tester.enterText(
        find.widgetWithText(TextField, l10n.passwordLabel),
        'secret',
      );
      final password = tester.widget<TextField>(
        find.widgetWithText(TextField, l10n.passwordLabel),
      );
      expect(password.obscureText, isTrue);
      await submit(tester);

      final credentials = repo.subscribeCalls.single.credentials!;
      expect(credentials.username, 'user');
      expect(credentials.password, 'secret');
    });

    testWidgets('turning the toggle off drops the credentials', (tester) async {
      final repo = FakePodcastRepository();
      await pumpApp(tester, repo);
      await openAdd(tester);
      await typeUrl(tester, 'https://example.com/p.xml');
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, l10n.usernameLabel),
        'user',
      );
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      await submit(tester);

      expect(repo.subscribeCalls.single.credentials, isNull);
    });

    testWidgets('shows progress while subscribing and disables the button', (
      tester,
    ) async {
      final gate = Completer<void>();
      final repo = FakePodcastRepository()..gate = gate.future;
      await pumpApp(tester, repo);
      await openAdd(tester);
      await typeUrl(tester, 'https://example.com/p.xml');
      await tester.tap(find.widgetWithText(FilledButton, l10n.searchAddButton));
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    final messages = <FeedFetchErrorKind, String Function(AppLocalizations)>{
      FeedFetchErrorKind.invalidUrl: (l) => l.feedErrorInvalidUrl,
      FeedFetchErrorKind.network: (l) => l.feedErrorNetwork,
      FeedFetchErrorKind.timeout: (l) => l.feedErrorTimeout,
      FeedFetchErrorKind.unauthorized: (l) => l.feedErrorUnauthorized,
      FeedFetchErrorKind.notFound: (l) => l.feedErrorNotFound,
      FeedFetchErrorKind.httpStatus: (l) => l.feedErrorHttpStatus,
      FeedFetchErrorKind.tooManyRedirects: (l) => l.feedErrorTooManyRedirects,
      FeedFetchErrorKind.tooLarge: (l) => l.feedErrorTooLarge,
      FeedFetchErrorKind.notAFeed: (l) => l.feedErrorNotAFeed,
    };
    test('every error kind has a message', () {
      expect(messages.keys.toSet(), FeedFetchErrorKind.values.toSet());
      expect(messages.values.map((m) => m(l10n)).toSet(), hasLength(9));
    });
    for (final MapEntry(key: kind, value: message) in messages.entries) {
      // notAFeed makes the screen look for a feed in the page: web_links_test.
      if (kind == FeedFetchErrorKind.notAFeed) continue;
      testWidgets('${kind.name} shows its message and stays on the form', (
        tester,
      ) async {
        final repo = FakePodcastRepository()
          ..error = FeedFetchException(kind, 'boom');
        await pumpApp(tester, repo);
        await openAdd(tester);
        await typeUrl(tester, 'https://example.com/p.xml');
        await submit(tester);

        expect(find.text(message(l10n)), findsOneWidget);
        expect(find.text(l10n.searchAddButton), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
      });
    }
  });
}
