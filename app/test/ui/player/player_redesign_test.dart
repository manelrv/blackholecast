import 'package:blackholecast/domain/chapter.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:blackholecast/ui/player/player_cover.dart';
import 'package:blackholecast/ui/player/player_scrubber.dart';
import 'package:blackholecast/ui/theme/bhc_theme.dart';
import 'package:blackholecast/ui/widgets/orbit_ring.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

Duration s(int seconds) => Duration(seconds: seconds);

Podcast podcastWith({bool transcript = false}) => podcastOf(
  'Alpha',
  episodes: [
    Episode(
      guid: 'Pilot',
      title: 'Pilot',
      enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/p.mp3')),
      duration: const Duration(minutes: 10),
      transcripts: [
        if (transcript)
          TranscriptRef(
            url: Uri.parse('https://example.com/t.vtt'),
            mimeType: 'text/vtt',
          ),
      ],
    ),
  ],
);

final chapters = [
  Chapter(start: s(0), title: 'Intro'),
  Chapter(start: s(60), title: 'The news'),
  Chapter(start: s(300), title: 'Deep'),
  Chapter(start: s(500), title: 'Bye'),
];

Future<void> openPlayer(
  WidgetTester tester, {
  Duration position = Duration.zero,
  List<Chapter> list = const [],
  bool transcript = false,
}) async {
  final podcast = podcastWith(transcript: transcript);
  final player = FakeEpisodePlayer();
  await pumpApp(tester, FakePodcastRepository([podcast]), player: player);
  await tester.tap(find.widgetWithText(ListTile, 'Alpha'));
  await tester.pumpAndSettle();
  player.emit(
    PlaybackState(
      podcast: podcast,
      episode: podcast.episodes.single,
      playing: true,
      position: position,
      duration: const Duration(minutes: 10),
      chapters: list,
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byType(MiniPlayer));
  await tester.pumpAndSettle();
}

OrbitRing ring(WidgetTester tester) =>
    tester.widget<OrbitRing>(find.byKey(const ValueKey('player-ring')));

Widget host(Widget child, {bool disableAnimations = false}) => MaterialApp(
  theme: BhcTheme.dark(),
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: disableAnimations),
    child: Scaffold(body: Center(child: child)),
  ),
);

void main() {
  group('player ring', () {
    testWidgets('value follows position over duration', (tester) async {
      await openPlayer(tester, position: s(300));
      expect(ring(tester).value, closeTo(0.5, 1e-9));
    });

    testWidgets('is empty at the start', (tester) async {
      await openPlayer(tester);
      expect(ring(tester).value, 0);
    });

    testWidgets('the cover is a circle inside the ring', (tester) async {
      await openPlayer(tester, position: s(150));
      expect(ring(tester).value, closeTo(0.25, 1e-9));
      expect(find.byType(PlayerCover), findsOneWidget);
      expect(find.byKey(const ValueKey('player-glow')), findsOneWidget);
      expect(find.byType(ClipOval), findsOneWidget);
    });
  });

  group('chapter scrubber', () {
    testWidgets('has one tick per chapter after the first', (tester) async {
      await openPlayer(tester, position: s(70), list: chapters);
      final ticks = tester.widget<ChapterTicks>(
        find.byKey(const ValueKey('chapter-ticks')),
      );
      expect(ticks.fractions, hasLength(3));
      expect(ticks.fractions[0], closeTo(0.1, 1e-9));
      expect(find.byType(Slider), findsOneWidget);
    });

    testWidgets('numbers the chapters and marks the current one', (
      tester,
    ) async {
      await openPlayer(tester, position: s(70), list: chapters);
      for (final n in ['1', '2', '3', '4']) {
        expect(find.text(n), findsOneWidget);
      }
      final current = find.byKey(const ValueKey('chapter-number-current'));
      expect(current, findsOneWidget);
      expect(
        find.descendant(of: current, matching: find.text('2')),
        findsOneWidget,
      );
    });

    testWidgets('no ticks or numbers without chapters', (tester) async {
      await openPlayer(tester);
      expect(find.byKey(const ValueKey('chapter-ticks')), findsNothing);
      expect(
        find.byKey(const ValueKey('chapter-number-current')),
        findsNothing,
      );
    });
  });

  group('controls', () {
    testWidgets('play/pause is the amber FilledButton', (tester) async {
      await openPlayer(tester);
      final play = find.descendant(
        of: find.byTooltip(l10n.playerPause),
        matching: find.byType(FilledButton),
      );
      expect(play, findsOneWidget);
      expect(find.byType(FilledButton), findsOneWidget);
      final context = tester.element(play);
      final style = tester.widget<FilledButton>(play).style!;
      expect(style.shape!.resolve({}), isA<CircleBorder>());
      expect(
        FilledButtonTheme.of(context).style?.backgroundColor?.resolve({}),
        Theme.of(context).colorScheme.primary,
      );
    });

    testWidgets('the mini player keeps its quiet icon button', (tester) async {
      await openPlayer(tester);
      final mini = find.descendant(
        of: find.byType(MiniPlayer),
        matching: find.byType(FilledButton),
      );
      expect(mini, findsNothing);
    });
  });

  group('transcript card', () {
    testWidgets('is not shown without a transcript', (tester) async {
      await openPlayer(tester);
      expect(find.byKey(const ValueKey('transcript-card')), findsNothing);
    });

    testWidgets('is shown with a transcript and opens the sheet', (
      tester,
    ) async {
      await openPlayer(tester, transcript: true);
      expect(find.byKey(const ValueKey('transcript-card')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('transcript-card')));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
    });
  });

  group('drift', () {
    PlayerSatellite satellite(WidgetTester tester) =>
        tester.widget<PlayerSatellite>(
          find.byKey(const ValueKey('player-satellite')),
        );

    testWidgets('moves with playback', (tester) async {
      await tester.pumpWidget(
        host(PlayerCover(url: null, progress: 0.5, position: s(30))),
      );
      expect(satellite(tester).turn, closeTo(0.5, 1e-9));
      expect(satellite(tester).animate, isTrue);
    });

    testWidgets('stops under disableAnimations', (tester) async {
      await tester.pumpWidget(
        host(
          PlayerCover(url: null, progress: 0.5, position: s(30)),
          disableAnimations: true,
        ),
      );
      expect(satellite(tester).turn, 0);
      expect(satellite(tester).animate, isFalse);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('never keeps the tree animating at rest', (tester) async {
      await tester.pumpWidget(
        host(PlayerCover(url: null, progress: 0.5, position: s(30))),
      );
      await tester.pumpAndSettle();
      expect(tester.hasRunningAnimations, isFalse);
    });
  });
}
