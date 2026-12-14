import 'package:blackholecast/domain/continue_listening.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:blackholecast/ui/theme/bhc_theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_player.dart';

final _podcast = Podcast(feedUrl: Uri.parse('https://x.test/f'), title: 'P');

Episode _episode(String title) => Episode(
  guid: title,
  title: title,
  enclosure: Enclosure(url: Uri.parse('https://cdn.test/$title.mp3')),
  duration: const Duration(minutes: 40),
);

/// I40: when the app opens with nothing loaded, the mini player offers the
/// first Continue listening episode; Play resumes it. No audio is loaded until
/// then.
void main() {
  late FakeEpisodePlayer player;
  late List<(Podcast, Episode)> taps;

  setUp(() {
    player = FakeEpisodePlayer();
    taps = [];
  });

  Future<void> pump(WidgetTester tester, List<ContinueItem> items) =>
      tester.pumpWidget(
        ProviderScope(
          overrides: [
            episodePlayerProvider.overrideWithValue(player),
            playbackStateProvider.overrideWith((ref) => player.states),
            continueListeningProvider.overrideWithValue(items),
            episodeTapProvider.overrideWithValue(
              (podcast, episode) => taps.add((podcast, episode)),
            ),
          ],
          child: MaterialApp(
            theme: BhcTheme.dark(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: const Scaffold(body: MiniPlayer()),
          ),
        ),
      );

  testWidgets('with nothing loaded it offers the last episode to continue', (
    tester,
  ) async {
    final last = _episode('Last');
    await pump(tester, [
      ContinueItem(_podcast, last, const Duration(minutes: 10)),
      ContinueItem(_podcast, _episode('Older'), Duration.zero),
    ]);
    await tester.pump();

    expect(find.textContaining('Last'), findsOneWidget);
    expect(find.textContaining('Older'), findsNothing);
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, 0.25);
    expect(player.playCalls, isEmpty, reason: 'nothing loads on open');

    await tester.tap(find.byTooltip('Play'));
    expect(taps, [(_podcast, last)]);

    await tester.tap(find.textContaining('Last'));
    expect(taps, hasLength(2), reason: 'tapping the bar resumes it too');
  });

  testWidgets('with nothing to continue it stays empty', (tester) async {
    await pump(tester, const []);
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byTooltip('Play'), findsNothing);
  });

  testWidgets('a loaded episode is shown instead of the last one', (
    tester,
  ) async {
    await pump(tester, [
      ContinueItem(_podcast, _episode('Last'), Duration.zero),
    ]);
    await player.play(_podcast, _episode('Now'));
    await tester.pump();
    expect(find.textContaining('Now'), findsOneWidget);
    expect(find.textContaining('Last'), findsNothing);
    await tester.tap(find.byTooltip('Pause'));
    expect(taps, isEmpty);
  });
}
