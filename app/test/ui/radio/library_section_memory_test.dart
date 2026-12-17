import 'package:blackholecast/data/radio/library_section_store.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_podcast_repository.dart';
import '../../support/fake_radio.dart';
import '../../support/pump_app.dart';

final _en = lookupAppLocalizations(const Locale('en'));

void main() {
  const featured = ValueKey('radio-featured-header');

  testWidgets('opens on Podcasts when nothing is stored', (tester) async {
    await pumpApp(tester, FakePodcastRepository());
    expect(find.text(_en.homeEmptyLibrary), findsOneWidget);
    expect(find.byKey(featured), findsNothing);
  });

  testWidgets('opens on Radio when Radio is stored', (tester) async {
    await pumpApp(
      tester,
      FakePodcastRepository(),
      librarySectionStore: MemoryLibrarySectionStore('radio'),
    );
    expect(find.byKey(featured), findsOneWidget);
    expect(find.text(_en.homeEmptyLibrary), findsNothing);
  });

  testWidgets('an unknown stored value opens on Podcasts', (tester) async {
    await pumpApp(
      tester,
      FakePodcastRepository(),
      librarySectionStore: MemoryLibrarySectionStore('jazz'),
    );
    expect(find.text(_en.homeEmptyLibrary), findsOneWidget);
    expect(find.byKey(featured), findsNothing);
  });

  testWidgets('the switch writes, and a reopened Library shows it', (
    tester,
  ) async {
    final store = MemoryLibrarySectionStore();
    await pumpApp(tester, FakePodcastRepository(), librarySectionStore: store);
    await tester.tap(find.text(_en.librarySectionRadio));
    await tester.pumpAndSettle();
    expect(store.writes, [LibrarySection.radio]);

    // A new ProviderScope with the same store: radio chosen, reopened, radio.
    await tester.pumpWidget(const SizedBox());
    await pumpApp(tester, FakePodcastRepository(), librarySectionStore: store);
    expect(find.byKey(featured), findsOneWidget);

    await tester.tap(find.text(_en.librarySectionPodcasts));
    await tester.pumpAndSettle();
    expect(store.writes, [LibrarySection.radio, LibrarySection.podcasts]);
    expect(find.text(_en.homeEmptyLibrary), findsOneWidget);
  });
}
