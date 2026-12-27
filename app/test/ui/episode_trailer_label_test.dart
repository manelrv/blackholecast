import 'package:blackholecast/domain/podcast.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

Episode _episode(String title, EpisodeType type) => Episode(
  guid: title,
  title: title,
  type: type,
  enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$title.mp3')),
  duration: const Duration(minutes: 10),
);

Future<void> _open(WidgetTester tester, {String locale = 'en'}) async {
  final base = podcastOf(
    'Alpha',
    episodes: [
      _episode('Teaser', EpisodeType.trailer),
      _episode('Whole', EpisodeType.full),
      _episode('Extra', EpisodeType.bonus),
    ],
  );
  await pumpApp(tester, FakePodcastRepository([base]), locale: locale);
  await tester.tap(libraryPodcast('Alpha'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const ValueKey('tab-all')));
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('tab-all')));
  await tester.pumpAndSettle();
}

Finder _label(String text, String guid) => find.descendant(
  of: find.ancestor(
    of: find.byKey(ValueKey('play-$guid')),
    matching: find.byType(ListTile),
  ),
  matching: find.text(text),
);

void main() {
  const labels = {'en': 'Trailer', 'es': 'Tráiler', 'ca': 'Tràiler'};
  for (final lang in labels.keys) {
    testWidgets('trailer row is labelled, full and bonus are not ($lang)', (
      tester,
    ) async {
      await _open(tester, locale: lang);
      final text = labels[lang]!;

      expect(_label(text, 'Teaser'), findsOneWidget);
      expect(_label(text, 'Whole'), findsNothing);
      expect(_label(text, 'Extra'), findsNothing);
    });
  }
}
