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
}
