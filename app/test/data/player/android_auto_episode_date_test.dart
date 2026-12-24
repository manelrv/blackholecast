import 'package:audio_service/audio_service.dart' as audio;
import 'package:blackholecast/data/player/browse_media_items.dart';
import 'package:blackholecast/data/player/episode_audio_handler.dart';
import 'package:blackholecast/domain/browse_tree.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/queue_advancer.dart';
import 'package:blackholecast/domain/queue_repository.dart';
import 'package:blackholecast/domain/sleep_timer.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_playback_settings_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_queue_repository.dart';
import 'episode_audio_handler_browse_test.dart' show FakeBrowseSource, ep, idOf;

/// I53 (S4): an Android Auto episode row shows the release date where the
/// podcast name was; no date keeps the podcast name. CarPlay (displaySubtitle),
/// the session queue and the playing item (lock screen, notification) keep it.
const dated = BrowseStrings(
  upNext: 'Up Next',
  continueListening: 'Continue listening',
  library: 'Library',
  lists: 'Lists',
  episodeCount: _count,
  episodeDate: _date,
);

String _count(int n) => '$n episodes';
String _date(DateTime d) => 'date ${d.year}-${d.month}-${d.day}';

final show = Podcast(
  feedUrl: Uri.parse('https://show.test/feed'),
  title: 'Show',
  episodes: [
    ep('1', at: DateTime.utc(2026, 1, 1)),
    ep('2', at: DateTime.utc(2026, 1, 2)),
    ep('nodate', title: 'Undated'),
  ],
);

void main() {
  late FakeEpisodePlayer player;
  late FakeBrowseSource source;
  late QueueAdvancer advancer;
  late EpisodeAudioHandler handler;

  setUp(() async {
    player = FakeEpisodePlayer();
    final queued = [(show, show.episodes[1])];
    advancer = QueueAdvancer(
      player: player,
      queue: FakeQueueRepository(queued),
      settings: FakePlaybackSettingsRepository(),
      sleepTimer: SleepTimer(player, flush: () async {}),
      podcasts: FakePodcastRepository.new,
      states: FakeEpisodeStateRepository.new,
    );
    source = FakeBrowseSource(
      BrowseData(
        subscriptions: [show],
        queue: [QueueEntry(podcast: show, episode: show.episodes[1])],
      ),
    );
    handler = EpisodeAudioHandler(
      player,
      flush: () async {},
      queue: advancer,
      queueInSession: true,
      browse: source,
      browseStrings: () => dated,
      browseDebounce: Duration.zero,
    );
    await player.play(show, show.episodes[0]);
    handler.subscribeToChildren(audio.AudioService.browsableRootId);
    await pumpEventQueue();
  });

  tearDown(() async {
    await handler.dispose();
    await advancer.dispose();
  });

  Future<Map<String, audio.MediaItem>> episodes() async {
    final items = await handler.getChildren(browsePodcastId(show.feedUrl));
    return {for (final i in items) i.title: i};
  }

  test('the Android Auto row subtitle is the release date', () async {
    final items = await episodes();
    expect(items['Title 2']!.artist, 'date 2026-1-2');
    expect(items['Title 1']!.artist, 'date 2026-1-1');
  });

  test('an episode without a date keeps the podcast name', () async {
    expect((await episodes())['Undated']!.artist, 'Show');
  });

  test('a single item and the search results show the date too', () async {
    final one = await handler.getMediaItem(idOf(show, '2'));
    expect(one!.artist, 'date 2026-1-2');
    final found = await handler.search('Title 1');
    expect(found.single.artist, 'date 2026-1-1');
  });

  test('CarPlay and the album line keep the podcast name', () async {
    final item = (await episodes())['Title 2']!;
    expect(item.displaySubtitle, 'Show');
    expect(item.album, 'Show');
  });

  test('the session queue keeps the podcast name', () async {
    expect(handler.queue.value, isNotEmpty);
    expect({for (final i in handler.queue.value) i.artist}, {'Show'});
  });

  test('the playing item (lock screen, notification) keeps the podcast '
      'name', () {
    final playing = handler.mediaItem.value!;
    expect(playing.title, 'Title 1');
    expect(playing.artist, 'Show');
  });

  test('without a date formatter the row is as before', () {
    const item = BrowseItem(
      id: 'x',
      title: 'T',
      podcastTitle: 'Show',
      subtitle: 'Show',
      playable: true,
    );
    expect(browseMediaItem(item, dateSubtitle: true).artist, 'Show');
  });

  test('the date uses the app locale formatting of episode dates', () {
    final date = DateTime.utc(2026, 1, 3);
    expect(
      browseStringsFor(const Locale('en')).episodeDate!(date),
      'Jan 3, 2026',
    );
    expect(
      browseStringsFor(const Locale('es')).episodeDate!(date),
      '3 ene 2026',
    );
  });

  test('a date-only feed correction reloads an open browse node', () async {
    final id = browsePodcastId(show.feedUrl);
    final events = <Map<String, dynamic>>[];
    handler.subscribeToChildren(id).listen(events.add);
    await handler.getChildren(id);
    final corrected = Podcast(
      feedUrl: show.feedUrl,
      title: show.title,
      episodes: [
        show.episodes[0],
        ep('2', at: DateTime.utc(2026, 1, 3)),
        show.episodes[2],
      ],
    );
    source.change(BrowseData(subscriptions: [corrected]));
    await pumpEventQueue();
    expect(events, hasLength(1));
  });
}
