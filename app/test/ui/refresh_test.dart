import 'dart:async';

import 'package:blackholecast/data/feed/feed_fetcher.dart';
import 'package:blackholecast/domain/feed_refresh.dart';
import 'package:blackholecast/domain/podcast_repository.dart'
    show PodcastNotSubscribedException;
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/feed_refresh_controller.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

Future<void> pull(WidgetTester tester) async {
  await tester.fling(find.byType(Scrollable).first, const Offset(0, 400), 1000);
  await tester.pumpAndSettle();
}

Future<void> openPodcast(WidgetTester tester, String title) async {
  await tester.tap(libraryPodcast(title));
  await tester.pumpAndSettle();
}

void backgroundAndBack(WidgetTester tester) {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

const unauthorized = FeedFetchException(
  FeedFetchErrorKind.unauthorized,
  'refused',
  statusCode: 401,
);

void main() {
  group('library', () {
    testWidgets('refreshes every feed when the app starts', (tester) async {
      final repo = FakePodcastRepository([podcastOf('Alpha')]);
      await pumpApp(tester, repo);
      expect(repo.refreshAllCalls, 1);
    });

    testWidgets('pull-to-refresh forces a refresh of every feed', (
      tester,
    ) async {
      final repo = FakePodcastRepository([podcastOf('Alpha')]);
      await pumpApp(tester, repo);
      await pull(tester);
      expect(repo.refreshAllCalls, 2);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('pull-to-refresh tells how many feeds failed', (tester) async {
      final repo = FakePodcastRepository([podcastOf('Alpha')]);
      await pumpApp(tester, repo);
      repo.refreshAllResult = const RefreshSummary(newEpisodes: [], failed: 2);
      await pull(tester);
      expect(find.text(l10n.refreshFailedFeeds(2)), findsOneWidget);
      expect(l10n.refreshFailedFeeds(1), isNot(l10n.refreshFailedFeeds(2)));
    });

    testWidgets('pull-to-refresh releases the indicator while feeds are '
        'pending and shows the progress until the end', (tester) async {
      final repo = FakePodcastRepository([podcastOf('Alpha')]);
      await pumpApp(tester, repo);
      final gate = Completer<void>();
      repo.refreshGate = gate.future;
      expect(find.byKey(const ValueKey('refresh-progress')), findsNothing);

      await pull(tester);

      expect(repo.refreshAllCalls, 2);
      expect(find.byType(RefreshProgressIndicator), findsNothing);
      repo.lastOnProgress!(const RefreshProgress(0, 3));
      await tester.pump();
      expect(find.text('Updating 0 of 3'), findsOneWidget);
      repo.lastOnProgress!(const RefreshProgress(1, 3));
      await tester.pump();
      expect(find.text('Updating 1 of 3'), findsOneWidget);
      repo.lastOnProgress!(const RefreshProgress(3, 3));
      await tester.pump();
      expect(find.text('Updating 3 of 3'), findsOneWidget);

      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('refresh-progress')), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('a feed that failed counts as done and the failure is told '
        'when the refresh ends', (tester) async {
      final repo = FakePodcastRepository([podcastOf('Alpha')]);
      await pumpApp(tester, repo);
      final gate = Completer<void>();
      repo.refreshGate = gate.future;
      repo.refreshAllResult = const RefreshSummary(
        newEpisodes: [],
        failed: 1,
        attempted: 2,
      );
      await pull(tester);
      repo.lastOnProgress!(const RefreshProgress(0, 2));
      repo.lastOnProgress!(const RefreshProgress(1, 2)); // the one that failed
      await tester.pump();
      expect(find.text('Updating 1 of 2'), findsOneWidget);

      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('refresh-progress')), findsNothing);
      expect(find.text(l10n.refreshFailedFeeds(1)), findsOneWidget);
    });

    testWidgets('pulling again during a refresh does not start another', (
      tester,
    ) async {
      final repo = FakePodcastRepository([podcastOf('Alpha')]);
      await pumpApp(tester, repo);
      final gate = Completer<void>();
      repo.refreshGate = gate.future;
      await pull(tester);
      repo.lastOnProgress!(const RefreshProgress(1, 3));
      await tester.pump();

      await pull(tester);

      expect(repo.refreshAllCalls, 2);
      expect(find.byType(RefreshProgressIndicator), findsNothing);
      expect(find.text('Updating 1 of 3'), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('the progress line is in Spanish and Catalan', (tester) async {
      final repo = FakePodcastRepository([podcastOf('Alpha')]);
      await pumpApp(tester, repo, locale: 'es');
      repo.refreshGate = Completer<void>().future;
      await pull(tester);
      repo.lastOnProgress!(const RefreshProgress(120, 247));
      await tester.pump();
      expect(find.text('Actualizando 120 de 247'), findsOneWidget);
      expect(
        lookupAppLocalizations(const Locale('ca')).refreshProgress(120, 1247),
        'Actualitzant 120 de 1.247',
      );
    });

    testWidgets('resume refreshes only when the last refresh is stale', (
      tester,
    ) async {
      final repo = FakePodcastRepository([podcastOf('Alpha')]);
      var now = DateTime.utc(2026, 3, 1, 12);
      await pumpApp(
        tester,
        repo,
        overrides: [
          feedRefreshControllerProvider.overrideWithValue(
            FeedRefreshController(repo, clock: () => now),
          ),
        ],
      );
      expect(repo.refreshAllCalls, 1);

      backgroundAndBack(tester);
      await tester.pumpAndSettle();
      expect(repo.refreshAllCalls, 1);

      now = now.add(const Duration(minutes: 16));
      backgroundAndBack(tester);
      await tester.pumpAndSettle();
      expect(repo.refreshAllCalls, 2);
    });
  });

  group('home', () {
    Future<FakePodcastRepository> pumpHome(WidgetTester tester) async {
      final repo = FakePodcastRepository([podcastOf('Alpha')]);
      await pumpApp(tester, repo, tab: ShellTab.home);
      return repo;
    }

    testWidgets('pull releases the indicator at once and shows the progress '
        'until the end', (tester) async {
      final repo = await pumpHome(tester);
      final gate = Completer<void>();
      repo.refreshGate = gate.future;

      await pull(tester);

      expect(repo.refreshAllCalls, 2);
      expect(find.byType(RefreshProgressIndicator), findsNothing);
      repo.lastOnProgress!(const RefreshProgress(0, 3));
      await tester.pump();
      expect(find.text('Updating 0 of 3'), findsOneWidget);
      repo.lastOnProgress!(const RefreshProgress(2, 3));
      await tester.pump();
      expect(find.text('Updating 2 of 3'), findsOneWidget);

      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('refresh-progress')), findsNothing);
    });

    testWidgets('pulling again during a refresh does not start another', (
      tester,
    ) async {
      final repo = await pumpHome(tester);
      final gate = Completer<void>();
      repo.refreshGate = gate.future;
      await pull(tester);
      repo.lastOnProgress!(const RefreshProgress(1, 3));
      await tester.pump();

      await pull(tester);

      expect(repo.refreshAllCalls, 2);
      expect(find.byType(RefreshProgressIndicator), findsNothing);
      expect(find.text('Updating 1 of 3'), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('tells how many feeds failed when the refresh ends', (
      tester,
    ) async {
      final repo = await pumpHome(tester);
      repo.refreshAllResult = const RefreshSummary(newEpisodes: [], failed: 2);
      await pull(tester);
      expect(find.text(l10n.refreshFailedFeeds(2)), findsOneWidget);
    });

    testWidgets('a refresh started in the library shows its line on Home', (
      tester,
    ) async {
      final repo = FakePodcastRepository([podcastOf('Alpha')]);
      await pumpApp(tester, repo);
      final gate = Completer<void>();
      repo.refreshGate = gate.future;
      await pull(tester);
      repo.lastOnProgress!(const RefreshProgress(5, 9));
      await tester.pump();

      await tester.tap(find.text(l10n.navHome).last);
      await tester.pumpAndSettle();

      expect(find.text('Updating 5 of 9'), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('refresh-progress')), findsNothing);
    });
  });

  group('podcast screen', () {
    final alpha = podcastOf('Alpha', episodes: [episodeOf('one')]);

    testWidgets('pull-to-refresh refreshes this feed and shows new episodes', (
      tester,
    ) async {
      final repo = FakePodcastRepository([alpha]);
      repo.refreshedPodcast = podcastOf(
        'Alpha',
        episodes: [episodeOf('one'), episodeOf('two')],
      );
      await pumpApp(tester, repo);
      await openPodcast(tester, 'Alpha');
      expect(find.text('two'), findsNothing);

      await pull(tester);

      expect(repo.refreshCalls.single.feedUrl, alpha.feedUrl);
      expect(repo.refreshCalls.single.credentials, isNull);
      expect(find.text('two'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('a failed refresh shows the error in a snackbar', (
      tester,
    ) async {
      final repo = FakePodcastRepository([alpha]);
      repo.refreshFailure = (_) =>
          const FeedFetchException(FeedFetchErrorKind.timeout, 'slow');
      await pumpApp(tester, repo);
      await openPodcast(tester, 'Alpha');

      await pull(tester);

      expect(find.text(l10n.feedErrorTimeout), findsOneWidget);
    });

    testWidgets('no notice without a refresh problem', (tester) async {
      await pumpApp(tester, FakePodcastRepository([alpha]));
      await openPodcast(tester, 'Alpha');
      expect(find.text(l10n.refreshUnauthorizedNotice), findsNothing);
      expect(find.text(l10n.refreshFailedNotice), findsNothing);
    });

    testWidgets('a failed problem shows the retry hint, no sign-in', (
      tester,
    ) async {
      final repo = FakePodcastRepository([alpha]);
      repo.setProblem(alpha.feedUrl, RefreshProblem.failed);
      await pumpApp(tester, repo);
      await openPodcast(tester, 'Alpha');
      expect(find.text(l10n.refreshFailedNotice), findsOneWidget);
      expect(find.text(l10n.refreshSignIn), findsNothing);
    });

    testWidgets('loginUnreadable shows its notice with the Sign in action', (
      tester,
    ) async {
      final repo = FakePodcastRepository([alpha]);
      repo.setProblem(alpha.feedUrl, RefreshProblem.loginUnreadable);
      await pumpApp(tester, repo);
      await openPodcast(tester, 'Alpha');

      expect(
        find.text("Can't read the saved login for this feed. Sign in again."),
        findsOneWidget,
      );
      expect(find.text(l10n.refreshUnauthorizedNotice), findsNothing);
      await tester.tap(find.widgetWithText(TextButton, l10n.refreshSignIn));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
    });

    testWidgets('unauthorized shows the notice; sign-in success closes', (
      tester,
    ) async {
      final repo = FakePodcastRepository([alpha]);
      repo.setProblem(alpha.feedUrl, RefreshProblem.unauthorized);
      await pumpApp(tester, repo);
      await openPodcast(tester, 'Alpha');
      expect(find.text(l10n.refreshUnauthorizedNotice), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, l10n.refreshSignIn));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, l10n.usernameLabel),
        'ann',
      );
      await tester.enterText(
        find.widgetWithText(TextField, l10n.passwordLabel),
        'secret',
      );
      await tester.tap(find.widgetWithText(FilledButton, l10n.refreshSignIn));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      final call = repo.refreshCalls.single;
      expect(call.feedUrl, alpha.feedUrl);
      expect(call.credentials!.username, 'ann');
      expect(call.credentials!.password, 'secret');
      expect(find.text(l10n.refreshUnauthorizedNotice), findsNothing);
    });

    testWidgets('sign-in failure keeps the dialog open with the error', (
      tester,
    ) async {
      final repo = FakePodcastRepository([alpha]);
      repo.setProblem(alpha.feedUrl, RefreshProblem.unauthorized);
      repo.refreshFailure = (_) => unauthorized;
      await pumpApp(tester, repo);
      await openPodcast(tester, 'Alpha');

      await tester.tap(find.widgetWithText(TextButton, l10n.refreshSignIn));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, l10n.usernameLabel),
        'ann',
      );
      await tester.tap(find.widgetWithText(FilledButton, l10n.refreshSignIn));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text(l10n.feedErrorUnauthorized), findsOneWidget);
      expect(repo.refreshCalls, hasLength(1));

      // Try again with a working login.
      repo.refreshFailure = null;
      await tester.tap(find.widgetWithText(FilledButton, l10n.refreshSignIn));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(repo.refreshCalls, hasLength(2));
    });

    testWidgets('a podcast removed elsewhere shows only the removed state', (
      tester,
    ) async {
      final repo = FakePodcastRepository([alpha]);
      await pumpApp(tester, repo);
      await openPodcast(tester, 'Alpha');
      expect(find.text('one'), findsOneWidget);

      await repo.unsubscribe(alpha.feedUrl);
      await tester.pumpAndSettle();

      expect(find.text(l10n.podcastRemoved), findsOneWidget);
      expect(find.text('one'), findsNothing);
      expect(find.byType(RefreshIndicator), findsNothing);
      expect(find.byType(PopupMenuButton), findsNothing);
      expect(find.byType(BackButton), findsOneWidget);
      // Own unsubscribe from the menu still returns to the library.
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text(l10n.homeEmptyLibrary), findsOneWidget);
    });

    testWidgets('sign-in stays open when the podcast is gone', (tester) async {
      final repo = FakePodcastRepository([alpha]);
      repo.setProblem(alpha.feedUrl, RefreshProblem.unauthorized);
      repo.refreshFailure = (_) => const PodcastNotSubscribedException();
      await pumpApp(tester, repo);
      await openPodcast(tester, 'Alpha');
      await tester.tap(find.widgetWithText(TextButton, l10n.refreshSignIn));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, l10n.refreshSignIn));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text(l10n.podcastRemoved), findsOneWidget);
    });

    testWidgets('the sign-in dialog can be cancelled', (tester) async {
      final repo = FakePodcastRepository([alpha]);
      repo.setProblem(alpha.feedUrl, RefreshProblem.unauthorized);
      await pumpApp(tester, repo);
      await openPodcast(tester, 'Alpha');
      await tester.tap(find.widgetWithText(TextButton, l10n.refreshSignIn));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, l10n.dialogCancel));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(repo.refreshCalls, isEmpty);
    });
  });

  group('strings', () {
    test('es and ca translate every refresh string', () {
      final en = lookupAppLocalizations(const Locale('en'));
      for (final code in ['es', 'ca']) {
        final t = lookupAppLocalizations(Locale(code));
        for (final (a, b) in [
          (en.refreshFailedNotice, t.refreshFailedNotice),
          (en.refreshUnauthorizedNotice, t.refreshUnauthorizedNotice),
          (en.refreshSignIn, t.refreshSignIn),
          (en.refreshSignInTitle, t.refreshSignInTitle),
          (en.podcastRemoved, t.podcastRemoved),
          (en.refreshFailedFeeds(1), t.refreshFailedFeeds(1)),
          (en.refreshFailedFeeds(3), t.refreshFailedFeeds(3)),
        ]) {
          expect(b, isNotEmpty);
          expect(b, isNot(a), reason: '$code is translated: $a');
        }
        expect(t.refreshFailedFeeds(1), isNot(t.refreshFailedFeeds(3)));
        expect(t.refreshFailedFeeds(3), contains('3'));
      }
    });
  });
}
