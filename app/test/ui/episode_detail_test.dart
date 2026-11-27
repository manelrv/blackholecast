import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/smart_list.dart';
import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/ui/episode/episode_detail_screen.dart';
import 'package:blackholecast/ui/player/player_screen.dart';
import 'package:blackholecast/ui/podcast/podcast_screen.dart';
import 'package:blackholecast/ui/widgets/episode_parts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_download_manager.dart';
import '../support/fake_episode_player.dart';
import '../support/fake_episode_state_repository.dart';
import '../support/fake_podcast_repository.dart';
import '../support/fake_queue_repository.dart';
import '../support/fake_smart_list_repository.dart';
import '../support/pump_app.dart';

final l10n = lookupAppLocalizations(const Locale('en'));

const _listId = '11111111-1111-4111-8111-111111111111';

Episode _episode(String guid) => Episode(
  guid: guid,
  title: guid,
  enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid.mp3')),
  description: 'Notes of $guid',
  duration: const Duration(hours: 1),
  publishedAt: DateTime.utc(2026, 11, 24),
);

final _alpha = podcastOf(
  'Alpha',
  episodes: [_episode('Pilot'), _episode('Two')],
);
final _pilot = _alpha.episodes.first;

class _Env {
  _Env(this.player, this.states, this.queue, this.downloads);
  final FakeEpisodePlayer player;
  final FakeEpisodeStateRepository states;
  final FakeQueueRepository queue;
  final FakeDownloadManager downloads;
}

Future<_Env> _pump(
  WidgetTester tester, {
  List<(Podcast, Episode)> queued = const [],
  List<EpisodeDownload> downloaded = const [],
  void Function(_Env)? seed,
}) async {
  final env = _Env(
    FakeEpisodePlayer(),
    FakeEpisodeStateRepository(),
    FakeQueueRepository(queued),
    FakeDownloadManager(downloaded),
  );
  seed?.call(env);
  await pumpApp(
    tester,
    FakePodcastRepository([_alpha]),
    player: env.player,
    episodeStates: env.states,
    queue: env.queue,
    downloads: env.downloads,
    smartLists: FakeSmartListRepository([
      const SmartList(
        id: _listId,
        name: 'Morning',
        colour: SmartListColour.sky,
        definition: SmartListDefinition(states: [SmartListState.unplayed]),
      ),
    ]),
  );
  return env;
}

Future<void> _openPodcast(WidgetTester tester) async {
  await tester.tap(libraryPodcast('Alpha'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const ValueKey('tab-all')));
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('tab-all')));
  await tester.pumpAndSettle();
}

Future<void> _openDetail(WidgetTester tester) async {
  await _openPodcast(tester);
  await tester.tap(find.widgetWithText(ListTile, 'Pilot'));
  await tester.pumpAndSettle();
}

Finder get _detail => find.byType(EpisodeDetailScreen);
Finder get _primary => find.byKey(const ValueKey('episode-detail-play'));
Finder _inDetail(Finder f) => find.descendant(of: _detail, matching: f);

PlaybackState _loaded({required bool playing, Duration? position}) =>
    PlaybackState(
      podcast: _alpha,
      episode: _pilot,
      playing: playing,
      position: position ?? Duration.zero,
      duration: _pilot.duration,
    );

void main() {
  group('routing', () {
    testWidgets('a podcast screen row tap opens the detail, plays nothing', (
      tester,
    ) async {
      final env = await _pump(tester);
      await _openDetail(tester);
      expect(_detail, findsOneWidget);
      expect(env.player.playCalls, isEmpty);
      expect(find.byType(PlayerScreen), findsNothing);
    });

    testWidgets('the round play button plays without navigating', (
      tester,
    ) async {
      final env = await _pump(tester);
      await _openPodcast(tester);
      await tester.tap(find.byKey(const ValueKey('play-Pilot')));
      await tester.pumpAndSettle();
      expect(env.player.playCalls.single.$2.guid, 'Pilot');
      expect(_detail, findsNothing);
      expect(find.byType(PlayerScreen), findsNothing);
      expect(find.byType(PodcastScreen), findsOneWidget);
    });

    testWidgets('selection mode: a tap toggles, no detail', (tester) async {
      await _pump(tester);
      await _openPodcast(tester);
      await tester.longPress(find.widgetWithText(ListTile, 'Pilot'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.episodeSelect));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Two'));
      await tester.pumpAndSettle();
      expect(_detail, findsNothing);
      expect(find.text(l10n.selectionCount(2)), findsOneWidget);
    });

    testWidgets('a smart list row tap opens the detail', (tester) async {
      final env = await _pump(tester);
      await openTab(tester, ShellTab.home);
      await tester.tap(find.byKey(const ValueKey('smart-list-$_listId')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Pilot'));
      await tester.pumpAndSettle();
      expect(_detail, findsOneWidget);
      expect(env.player.playCalls, isEmpty);
    });

    testWidgets('an Up Next row tap opens the detail', (tester) async {
      final env = await _pump(tester, queued: [(_alpha, _pilot)]);
      await openTab(tester, ShellTab.upNext);
      await tester.tap(find.widgetWithText(ListTile, 'Pilot'));
      await tester.pumpAndSettle();
      expect(_detail, findsOneWidget);
      expect(env.player.playCalls, isEmpty);
    });
  });

  group('buttons by state', () {
    testWidgets('Play for an unstarted episode', (tester) async {
      await _pump(tester);
      await _openDetail(tester);
      expect(_inDetail(find.text(l10n.playerPlay)), findsOneWidget);
    });

    testWidgets('Resume for a started episode', (tester) async {
      await _pump(
        tester,
        seed: (e) => e.states.seed(
          _alpha.feedUrl,
          'Pilot',
          const EpisodeState(position: Duration(minutes: 5)),
        ),
      );
      await _openDetail(tester);
      expect(_inDetail(find.text(l10n.episodeNotesResume)), findsOneWidget);
    });

    testWidgets('Pause while it plays', (tester) async {
      final env = await _pump(tester);
      await _openPodcast(tester);
      env.player.emit(_loaded(playing: true));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Pilot'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: _primary, matching: find.text(l10n.playerPause)),
        findsOneWidget,
      );
    });

    testWidgets('Play opens the full player after starting playback', (
      tester,
    ) async {
      final env = await _pump(tester);
      await _openDetail(tester);
      await tester.tap(_primary);
      await tester.pumpAndSettle();
      expect(env.player.playCalls.single.$2.guid, 'Pilot');
      expect(find.byType(PlayerScreen), findsOneWidget);
    });

    testWidgets('Resume of the loaded paused episode opens the player', (
      tester,
    ) async {
      final env = await _pump(tester);
      await _openPodcast(tester);
      env.player.emit(
        _loaded(playing: false, position: const Duration(minutes: 3)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Pilot'));
      await tester.pumpAndSettle();
      await tester.tap(_primary);
      await tester.pumpAndSettle();
      expect(env.player.resumeCalls, 1);
      expect(find.byType(PlayerScreen), findsOneWidget);
    });

    testWidgets('Pause only pauses and stays on the detail', (tester) async {
      final env = await _pump(tester);
      await _openPodcast(tester);
      env.player.emit(_loaded(playing: true));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Pilot'));
      await tester.pumpAndSettle();
      await tester.tap(_primary);
      await tester.pumpAndSettle();
      expect(env.player.pauseCalls, 1);
      expect(find.byType(PlayerScreen), findsNothing);
      expect(_detail, findsOneWidget);
    });
  });

  group('live progress', () {
    String left(Duration position) =>
        timeLeftText(l10n, _pilot.duration, position)!;

    testWidgets('the loaded episode follows the player position', (
      tester,
    ) async {
      final env = await _pump(
        tester,
        seed: (e) => e.states.seed(
          _alpha.feedUrl,
          'Pilot',
          const EpisodeState(position: Duration(minutes: 5)),
        ),
      );
      await _openPodcast(tester);
      env.player.emit(
        _loaded(playing: true, position: const Duration(minutes: 5)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Pilot'));
      await tester.pumpAndSettle();
      expect(
        _inDetail(find.text(left(const Duration(minutes: 5)))),
        findsOneWidget,
      );
      env.player.emit(
        _loaded(playing: true, position: const Duration(minutes: 30)),
      );
      await tester.pumpAndSettle();
      expect(
        _inDetail(find.text(left(const Duration(minutes: 30)))),
        findsOneWidget,
      );
      expect(
        tester
            .widget<EpisodeProgressBar>(
              _inDetail(find.byType(EpisodeProgressBar)),
            )
            .value,
        closeTo(0.5, 0.001),
      );
    });

    testWidgets('another episode keeps its saved progress', (tester) async {
      final env = await _pump(
        tester,
        seed: (e) => e.states.seed(
          _alpha.feedUrl,
          'Two',
          const EpisodeState(position: Duration(minutes: 5)),
        ),
      );
      await _openPodcast(tester);
      env.player.emit(
        _loaded(playing: true, position: const Duration(minutes: 30)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Two'));
      await tester.pumpAndSettle();
      expect(
        _inDetail(find.text(left(const Duration(minutes: 5)))),
        findsOneWidget,
      );
    });
  });

  group('actions', () {
    testWidgets('Play next and Add to end queue the episode', (tester) async {
      final env = await _pump(tester);
      await _openDetail(tester);
      await tester.tap(find.text(l10n.episodeMenuPlayNext));
      await tester.pumpAndSettle();
      expect(env.queue.writes, ['playNext']);
      expect(env.queue.current.single.episode.guid, 'Pilot');
    });

    testWidgets('Add to end queues the episode', (tester) async {
      final env = await _pump(tester);
      await _openDetail(tester);
      await tester.tap(find.text(l10n.episodeMenuAddLast));
      await tester.pumpAndSettle();
      expect(env.queue.writes, ['addLast']);
    });

    testWidgets('a queued episode offers Remove from Up Next', (tester) async {
      final env = await _pump(tester, queued: [(_alpha, _pilot)]);
      await _openPodcast(tester);
      await tester.tap(find.widgetWithText(ListTile, 'Pilot'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.episodeMenuPlayNext), findsNothing);
      expect(find.text('Remove from Up Next'), findsOneWidget);
      await tester.tap(find.text(l10n.queueMenuRemove));
      await tester.pumpAndSettle();
      expect(env.queue.current, isEmpty);
    });

    testWidgets('Download enqueues the episode', (tester) async {
      final env = await _pump(tester);
      await _openDetail(tester);
      await tester.tap(find.text(l10n.episodeDownload));
      // The progress ring that follows animates for ever.
      await tester.pump(const Duration(milliseconds: 100));
      expect(env.downloads.enqueueCalls.single.$2.guid, 'Pilot');
    });

    testWidgets('a downloaded episode offers Delete download', (tester) async {
      final env = await _pump(
        tester,
        downloaded: [
          EpisodeDownload(
            feedUrl: _alpha.feedUrl,
            guid: 'Pilot',
            status: DownloadStatus.downloaded,
            bytes: 1000,
            createdAt: DateTime.utc(2026, 11, 1),
          ),
        ],
      );
      await _openDetail(tester);
      await tester.tap(find.text(l10n.episodeMenuDeleteDownload));
      await tester.pumpAndSettle();
      expect(env.downloads.deleteCalls.single.$2, 'Pilot');
    });

    testWidgets('a running download shows its progress', (tester) async {
      await _pump(
        tester,
        downloaded: [
          EpisodeDownload(
            feedUrl: _alpha.feedUrl,
            guid: 'Pilot',
            status: DownloadStatus.downloading,
            bytes: 400,
            totalBytes: 1000,
            createdAt: DateTime.utc(2026, 11, 1),
          ),
        ],
      );
      await _openDetail(tester);
      expect(
        _inDetail(find.text(l10n.episodeDownloadProgress(40))),
        findsOneWidget,
      );
    });

    testWidgets('Mark played, then Mark unplayed', (tester) async {
      final env = await _pump(tester);
      await _openDetail(tester);
      await tester.tap(find.text(l10n.episodeMenuMarkPlayed));
      await tester.pumpAndSettle();
      expect(env.states.markPlayedCalls.single.$2, 'Pilot');
      await tester.tap(find.text(l10n.episodeMenuMarkUnplayed));
      await tester.pumpAndSettle();
      expect(env.states.markUnplayedCalls.single.$2, 'Pilot');
    });

    testWidgets('Archive, then Unarchive', (tester) async {
      final env = await _pump(tester);
      await _openDetail(tester);
      await tester.tap(find.text(l10n.episodeMenuArchive));
      await tester.pumpAndSettle();
      expect(env.states.archiveCalls.single.$2, 'Pilot');
      await tester.tap(find.text(l10n.episodeMenuUnarchive));
      await tester.pumpAndSettle();
      expect(env.states.unarchiveCalls.single.$2, 'Pilot');
    });

    testWidgets('the podcast title opens the podcast screen', (tester) async {
      await _pump(tester);
      await _openDetail(tester);
      await tester.tap(
        find.bySemanticsLabel(l10n.episodeDetailOpenPodcast('Alpha')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PodcastScreen), findsOneWidget);
      expect(_detail, findsNothing);
    });

    testWidgets('notes text is present', (tester) async {
      await _pump(tester);
      await _openDetail(tester);
      expect(find.byKey(const ValueKey('episode-notes-text')), findsOneWidget);
    });
  });
}
