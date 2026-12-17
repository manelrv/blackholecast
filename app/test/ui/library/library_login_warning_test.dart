import 'package:blackholecast/domain/feed_refresh.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

void main() {
  testWidgets('a saved-login warning is visible on the default Library view', (
    tester,
  ) async {
    final podcast = podcastOf('Private feed');
    final repo = FakePodcastRepository([podcast])
      ..setProblem(podcast.feedUrl, RefreshProblem.loginUnreadable);
    await pumpApp(
      tester,
      repo,
      overrides: [
        libraryPreferencesRepositoryProvider.overrideWithValue(
          InMemoryLibraryPreferences(),
        ),
      ],
    );
    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(find.byTooltip(l10n.libraryLoginUnreadable), findsOneWidget);
  });

  testWidgets('Library rows share one query for the saved-login warning', (
    tester,
  ) async {
    final private = podcastOf('Private feed');
    final others = [for (var i = 0; i < 6; i++) podcastOf('Show $i')];
    final repo = FakePodcastRepository([private, ...others])
      ..setProblem(private.feedUrl, RefreshProblem.loginUnreadable)
      ..setProblem(others.first.feedUrl, RefreshProblem.failed);
    await pumpApp(
      tester,
      repo,
      overrides: [
        libraryPreferencesRepositoryProvider.overrideWithValue(
          InMemoryLibraryPreferences(),
        ),
      ],
    );
    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(find.byTooltip(l10n.libraryLoginUnreadable), findsOneWidget);
    expect(repo.watchRefreshProblemCalls, 0);

    repo.setProblem(private.feedUrl, null);
    await tester.pumpAndSettle();
    expect(find.byTooltip(l10n.libraryLoginUnreadable), findsNothing);
  });
}
