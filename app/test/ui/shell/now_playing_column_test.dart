import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryButton;
import 'package:flutter/rendering.dart' show RendererBinding;
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/player/mini_player.dart';
import 'package:blackholecast/ui/player/player_screen.dart';
import 'package:blackholecast/ui/shell/now_playing_column.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_queue_repository.dart';
import '../../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

final alpha = podcastOf('Alpha', episodes: [episodeOf('Pilot')]);
final bravo = podcastOf(
  'Bravo',
  episodes: [episodeOf('Opener'), episodeOf('Second')],
);

final column = find.byType(NowPlayingColumn);
final mini = find.byType(MiniPlayer);

Future<FakeEpisodePlayer> pump(
  WidgetTester tester,
  double width, {
  bool loaded = true,
  FakeQueueRepository? queue,
  double height = 900,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  addTearDown(tester.view.reset);
  final player = FakeEpisodePlayer();
  await pumpApp(
    tester,
    FakePodcastRepository([alpha, bravo]),
    tab: ShellTab.home,
    player: player,
    queue:
        queue ??
        FakeQueueRepository([
          (bravo, bravo.episodes[0]),
          (bravo, bravo.episodes[1]),
        ]),
  );
  if (loaded) await load(tester, player);
  return player;
}

Future<void> load(WidgetTester tester, FakeEpisodePlayer player) async {
  player.emit(
    PlaybackState(
      podcast: alpha,
      episode: alpha.episodes.single,
      playing: true,
      duration: const Duration(minutes: 60),
      position: const Duration(minutes: 10),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('large + loaded: the column shows title, controls and Up Next, '
      'and the mini player is gone', (tester) async {
    await pump(tester, 1300);
    expect(column, findsOneWidget);
    expect(mini, findsNothing);
    expect(tester.getSize(column).width, 300);
    expect(
      find.descendant(of: column, matching: find.text('Pilot')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: column, matching: find.text(l10n.playerNowPlaying)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: column, matching: find.byType(Slider)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: column, matching: find.byTooltip(l10n.playerPause)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: column, matching: find.text(l10n.queueTitle)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: column, matching: find.text('Opener')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: column, matching: find.text('Second')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('now-playing-queue-meta')),
      findsOneWidget,
    );
  });

  testWidgets('a start timeout says the audio server could not be reached, '
      'other errors keep the generic text', (tester) async {
    final player = await pump(tester, 1300);
    player.emit(
      PlaybackState(
        podcast: alpha,
        episode: alpha.episodes.single,
        duration: const Duration(minutes: 60),
        error: const AudioStartTimeout(),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: column, matching: find.text(l10n.playerConnectError)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: column, matching: find.text(l10n.playerError)),
      findsNothing,
    );

    player.emit(
      PlaybackState(
        podcast: alpha,
        episode: alpha.episodes.single,
        duration: const Duration(minutes: 60),
        error: Exception('boom'),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: column, matching: find.text(l10n.playerError)),
      findsOneWidget,
    );
  });

  testWidgets('play/pause and skips in the column drive the player', (
    tester,
  ) async {
    final player = await pump(tester, 1300);
    await tester.tap(
      find.descendant(of: column, matching: find.byTooltip(l10n.playerPause)),
    );
    await tester.pumpAndSettle();
    expect(player.pauseCalls, 1);
    await tester.tap(
      find.descendant(of: column, matching: find.byTooltip(l10n.playerPlay)),
    );
    await tester.pumpAndSettle();
    expect(player.resumeCalls, 1);
    final before = player.seekCalls.length;
    await tester.tap(
      find.descendant(
        of: column,
        matching: find.byTooltip(l10n.playerForward(30)),
      ),
    );
    await tester.pumpAndSettle();
    expect(player.seekCalls.length, before + 1);
    expect(player.seekCalls.last, const Duration(minutes: 10, seconds: 30));
    await tester.tap(
      find.descendant(
        of: column,
        matching: find.byTooltip(l10n.playerBack(15)),
      ),
    );
    await tester.pumpAndSettle();
    expect(player.seekCalls.last, const Duration(minutes: 10, seconds: 15));
  });

  testWidgets('a header button opens the full player; the cover shows a '
      'hand cursor', (tester) async {
    await pump(tester, 1300);
    final button = find.byKey(const ValueKey('now-playing-open-button'));
    expect(button, findsOneWidget);
    expect(find.byTooltip(l10n.playerOpen), findsOneWidget);
    // Not the player-only icon.
    final icon = tester.widget<Icon>(
      find.descendant(of: button, matching: find.byType(Icon)),
    );
    expect(icon.icon, isNot(Icons.close_fullscreen));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(
      location: tester.getCenter(
        find.byKey(const ValueKey('now-playing-open')),
      ),
    );
    await tester.pump();
    expect(
      RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
      SystemMouseCursors.click,
    );
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.byType(PlayerScreen), findsOneWidget);
  });

  testWidgets('tapping the ring opens the full player', (tester) async {
    await pump(tester, 1300);
    await tester.tap(find.byKey(const ValueKey('now-playing-open')));
    await tester.pumpAndSettle();
    expect(find.byType(PlayerScreen), findsOneWidget);
  });

  testWidgets('a long press and a right-click on the ring open the episode '
      'actions', (tester) async {
    await pump(tester, 1300);
    final ring = find.byKey(const ValueKey('now-playing-open'));
    for (final secondary in [false, true]) {
      if (secondary) {
        await tester.tap(ring, buttons: kSecondaryButton);
      } else {
        await tester.longPress(ring);
      }
      await tester.pumpAndSettle();
      for (final label in [
        l10n.episodeDownload,
        l10n.episodeMenuMarkPlayed,
        l10n.episodeMenuDetails,
      ]) {
        expect(find.text(label), findsOneWidget, reason: '$secondary $label');
      }
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
    }
    expect(find.byType(PlayerScreen), findsNothing);
  });

  testWidgets('expanded: no column, the mini player shows', (tester) async {
    await pump(tester, 1000);
    expect(column, findsNothing);
    expect(mini, findsOneWidget);
  });

  testWidgets('a short window (phone landscape) shows no column', (
    tester,
  ) async {
    await pump(tester, 1300, height: 400);
    expect(column, findsNothing);
    expect(mini, findsOneWidget);
  });

  testWidgets('large with nothing loaded: no column, no mini player', (
    tester,
  ) async {
    await pump(tester, 1300, loaded: false);
    expect(column, findsNothing);
    // The mini player draws nothing while nothing is loaded.
    expect(
      find.descendant(of: mini, matching: find.byType(InkWell)),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('home-title')), findsOneWidget);
  });

  testWidgets('an empty queue says so', (tester) async {
    await pump(tester, 1300, queue: FakeQueueRepository());
    expect(
      find.descendant(of: column, matching: find.text(l10n.queueEmpty)),
      findsOneWidget,
    );
  });

  testWidgets('large → expanded → large keeps working', (tester) async {
    final player = await pump(tester, 1300);
    tester.view.physicalSize = const Size(1000, 900);
    await tester.pumpAndSettle();
    expect(column, findsNothing);
    expect(mini, findsOneWidget);
    tester.view.physicalSize = const Size(1300, 900);
    await tester.pumpAndSettle();
    expect(column, findsOneWidget);
    expect(mini, findsNothing);
    await tester.tap(
      find.descendant(of: column, matching: find.byTooltip(l10n.playerPause)),
    );
    await tester.pumpAndSettle();
    expect(player.pauseCalls, 1);
  });

  testWidgets('the column header opens the transcript when the episode has '
      'one, and hides the button otherwise', (tester) async {
    final player = await pump(tester, 1300);
    final button = find.byKey(const ValueKey('now-playing-transcript'));
    expect(button, findsNothing);
    player.emit(
      PlaybackState(
        podcast: alpha,
        episode: Episode(
          guid: 'T',
          title: 'With transcript',
          enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/t.mp3')),
          transcripts: [
            TranscriptRef(
              url: Uri.parse('https://example.com/t.vtt'),
              mimeType: 'text/vtt',
            ),
          ],
        ),
        playing: true,
        duration: const Duration(minutes: 60),
        position: const Duration(minutes: 10),
      ),
    );
    await tester.pumpAndSettle();
    expect(button, findsOneWidget);
    expect(
      find.descendant(
        of: column,
        matching: find.byTooltip(l10n.playerTranscript),
      ),
      findsOneWidget,
    );
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
  });
}
