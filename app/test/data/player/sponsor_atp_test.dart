import 'dart:io';

import 'package:blackholecast/data/chapters/id3_chapters_parser.dart';
import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/domain/chapter.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:blackholecast/domain/episode_state_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import '../../support/fake_episode_chapters.dart';
import '../../support/fake_episode_state_repository.dart';
import '../../support/fake_podcast_playback_settings_repository.dart';
import 'just_audio_episode_player_test.dart' show ControlledAudio;

void main() {
  late ControlledAudio audio;
  late FakePodcastPlaybackSettingsRepository settings;
  late FakeEpisodeStateRepository states;
  late FakeEpisodeChapters finder;
  late JustAudioEpisodePlayer player;
  late List<Chapter> atp;

  final feed = Uri.parse('https://atp.fm/rss');
  final podcast = Podcast(feedUrl: feed, title: 'Accidental Tech Podcast');
  final ep = Episode(
    guid: 'atp719',
    title: '719',
    enclosure: Enclosure(
      url: Uri.parse('https://atp.fm/audio/mmm5dhdlceh1qwyt/atp719.mp3'),
    ),
  );
  const on = PodcastPlaybackSettings(skipSponsorChapters: true);
  const duration = Duration(milliseconds: 8741851);
  const uncommon = Duration(milliseconds: 1559068);
  const uncommonEnd = Duration(milliseconds: 1667190);

  setUp(() {
    atp = parseId3Chapters(
      File('test/fixtures/atp719_id3_tag.bin').readAsBytesSync(),
    );
    audio = ControlledAudio()..dataOnLoad = true;
    settings = FakePodcastPlaybackSettingsRepository();
    states = FakeEpisodeStateRepository();
    finder = FakeEpisodeChapters()..set(feed, 'atp719', atp);
    player = JustAudioEpisodePlayer(
      audio: audio,
      states: states,
      podcastSettings: settings,
      chapters: finder,
    );
    addTearDown(player.dispose);
  });

  Future<void> start() async {
    final f = player.play(podcast, ep);
    await pumpEventQueue();
    audio.setUrlCompleters.last.complete(duration);
    await f;
    audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
    audio.durationCtl.add(duration);
    await pumpEventQueue();
  }

  Future<void> tick(Duration from, Duration to) async {
    for (var p = from; p <= to; p += const Duration(milliseconds: 200)) {
      audio.positionCtl.add(p);
      await pumpEventQueue();
    }
  }

  test('fixture is the real ATP 719 chapters', () {
    expect(atp.where((c) => c.title.startsWith('Sponsor')), hasLength(3));
  });

  test('from zero, playing through the first sponsor', () async {
    settings.seed(feed, on);
    await start();
    await tick(
      uncommon - const Duration(seconds: 2),
      uncommon + const Duration(seconds: 2),
    );
    expect(audio.seekCalls, [uncommonEnd]);
  });

  test('resumed at a saved position before it', () async {
    settings.seed(feed, on);
    states.seed(
      feed,
      'atp719',
      const EpisodeState(position: Duration(minutes: 20)),
    );
    await start();
    await tick(
      const Duration(minutes: 20),
      uncommon + const Duration(seconds: 2),
    );
    expect(audio.seekCalls, [uncommonEnd]);
  });

  test('buffering at the crossing', () async {
    settings.seed(feed, on);
    await start();
    await tick(
      uncommon - const Duration(seconds: 2),
      uncommon - const Duration(milliseconds: 200),
    );
    audio.stateCtl.add(PlayerState(true, ProcessingState.buffering));
    await pumpEventQueue();
    audio.positionCtl.add(uncommon + const Duration(milliseconds: 100));
    await pumpEventQueue();
    audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
    await pumpEventQueue();
    await tick(
      uncommon + const Duration(milliseconds: 300),
      uncommon + const Duration(seconds: 2),
    );
    expect(audio.seekCalls, [uncommonEnd]);
  });

  test('resumed, buffering at the crossing', () async {
    settings.seed(feed, on);
    states.seed(
      feed,
      'atp719',
      const EpisodeState(position: Duration(minutes: 20)),
    );
    await start();
    await tick(
      const Duration(minutes: 20),
      uncommon - const Duration(milliseconds: 200),
    );
    audio.stateCtl.add(PlayerState(true, ProcessingState.buffering));
    await pumpEventQueue();
    audio.positionCtl.add(uncommon + const Duration(milliseconds: 100));
    await pumpEventQueue();
    audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
    await pumpEventQueue();
    await tick(
      uncommon + const Duration(milliseconds: 300),
      uncommon + const Duration(seconds: 2),
    );
    expect(audio.seekCalls, [uncommonEnd]);
  });

  test('seek before it, buffering at the crossing', () async {
    settings.seed(feed, on);
    await start();
    await player.seek(uncommon - const Duration(seconds: 5));
    audio.seekCalls.clear();
    await tick(
      uncommon - const Duration(seconds: 5),
      uncommon - const Duration(milliseconds: 200),
    );
    audio.stateCtl.add(PlayerState(true, ProcessingState.buffering));
    await pumpEventQueue();
    audio.positionCtl.add(uncommon + const Duration(milliseconds: 100));
    await pumpEventQueue();
    audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
    await pumpEventQueue();
    expect(audio.seekCalls, [uncommonEnd]);
    expect(player.state.sponsorSkip!.start, uncommon);
  });

  test('a chapter tap on the sponsor chapter stays in it', () async {
    settings.seed(feed, on);
    await start();
    await player.seek(uncommon);
    audio.seekCalls.clear();
    await tick(uncommon, uncommon + const Duration(seconds: 5));
    expect(audio.seekCalls, isEmpty);
  });

  test(
    'turned on while playing before it, buffering at the crossing',
    () async {
      await start();
      await player.seek(const Duration(minutes: 20));
      settings.seed(feed, on);
      await pumpEventQueue();
      await tick(
        const Duration(minutes: 20),
        uncommon - const Duration(milliseconds: 200),
      );
      audio.stateCtl.add(PlayerState(true, ProcessingState.buffering));
      await pumpEventQueue();
      audio.positionCtl.add(uncommon + const Duration(milliseconds: 100));
      await pumpEventQueue();
      audio.stateCtl.add(PlayerState(true, ProcessingState.ready));
      await pumpEventQueue();
      expect(audio.seekCalls.last, uncommonEnd);
    },
  );

  test('all three sponsors are skipped, once each', () async {
    settings.seed(feed, on);
    await start();
    for (final c in atp.where((c) => c.title.startsWith('Sponsor'))) {
      await tick(
        c.start - const Duration(seconds: 1),
        c.start + const Duration(seconds: 1),
      );
    }
    expect(audio.seekCalls, [
      uncommonEnd,
      const Duration(milliseconds: 2680981),
      const Duration(milliseconds: 4814163),
    ]);
  });
}
