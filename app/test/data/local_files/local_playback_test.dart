import 'dart:async';
import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/data/local_files/drift_local_file_library.dart';
import 'package:blackholecast/data/local_files/local_files_episode_files.dart';
import 'package:blackholecast/data/player/episode_audio_handler.dart'
    show mediaItemFor;
import 'package:blackholecast/data/player/just_audio_episode_player.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/data/player/listening_progress_tracker.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_local_episode_files.dart';
import '../player/just_audio_episode_player_test.dart' show ControlledAudio;

/// S1, S7 (progress): a file of My files plays through the normal player,
/// from its copy, and its position is saved and restored like an episode's,
/// without a row in `podcasts` or `episodes`.
/// Resolving a file of My files checks the copy on disk (real I/O), which can
/// take longer than [pumpEventQueue]'s turns on a slow CI runner: poll.
Future<void> untilFilePlayed(ControlledAudio audio) async {
  final stop = DateTime.now().add(const Duration(seconds: 10));
  while (audio.setFilePathCalls.isEmpty && DateTime.now().isBefore(stop)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  late Directory scratch;
  late AppDatabase db;
  late DriftLocalFileLibrary library;
  late DriftEpisodeStateRepository states;
  late ControlledAudio audio;
  late JustAudioEpisodePlayer player;
  late FakeLocalEpisodeFiles downloads;
  late LocalFile file;

  setUp(() async {
    scratch = Directory.systemTemp.createTempSync('local_playback_test');
    db = AppDatabase(NativeDatabase.memory());
    library = DriftLocalFileLibrary(
      db,
      directory: () async => Directory('${scratch.path}/my_files'),
    );
    states = DriftEpisodeStateRepository(db);
    final src = File('${scratch.path}/talk.mp3')
      ..writeAsBytesSync([
        for (var i = 0; i < 8; i++) ...[
          0xff,
          0xfb,
          0x90,
          0x00,
          ...List.filled(413, 0),
        ],
      ]);
    file = await library.import(src.path);
    audio = ControlledAudio();
    downloads = FakeLocalEpisodeFiles({
      (Uri.parse('https://x.test/f'), 'A'): '/private/dl/a.mp3',
    });
    player = JustAudioEpisodePlayer(
      audio: audio,
      states: states,
      localFiles: LocalFilesEpisodeFiles(library, downloads),
    );
  });

  tearDown(() async {
    await player.dispose();
    await db.close();
    scratch.deleteSync(recursive: true);
  });

  test('the reserved feed URL is its own normalization and is not a feed', () {
    expect(
      normalizeFeedUrl(localFilesFeedUrl).toString(),
      localFilesFeedUrlText,
    );
    expect(localFilesFeedUrl.scheme, isNot(anyOf('http', 'https')));
    expect(isLocalFeedUrl(localFilesFeedUrl), isTrue);
    expect(isLocalFeedUrl(Uri.parse('https://x.test/f')), isFalse);
  });

  test('plays the copy with setFilePath, never the network', () async {
    unawaited(player.play(file.podcast, file.episode));
    await untilFilePlayed(audio);

    expect(audio.setFilePathCalls, [file.path]);
    expect(audio.setUrlCalls, isEmpty);
    audio.setFilePathCompleters.single.complete(const Duration(minutes: 3));
    await pumpEventQueue();
    expect(audio.playCalls, 1);
    expect(player.state.error, isNull);
    expect(player.state.episode?.title, 'talk');
    expect(await db.select(db.podcasts).get(), isEmpty);
    expect(await db.select(db.episodes).get(), isEmpty);
    expect(downloads.pinCalls, isEmpty, reason: 'a local file is never pinned');
    expect(downloads.lookups, isEmpty);
  });

  test('its position is saved by the tracker and the next play resumes '
      'there', () async {
    // The tracker follows any player; a fake one drives it, the stored state
    // is the real table.
    final fake = FakeEpisodePlayer();
    final tracker = ListeningProgressTracker(fake, states);
    addTearDown(tracker.dispose);
    await fake.play(file.podcast, file.episode);
    await fake.seek(const Duration(seconds: 65));
    await pumpEventQueue();
    await tracker.flush();

    final saved = await states.get(localFilesFeedUrl, file.id);
    expect(saved.position, const Duration(seconds: 65));
    final rows = await db.select(db.episodeStates).get();
    expect(rows.single.feedUrl, localFilesFeedUrlText);
    expect(rows.single.guid, file.id);

    unawaited(player.play(file.podcast, file.episode));
    await untilFilePlayed(audio);
    expect(audio.setFilePathCalls, [file.path]);
    expect(audio.filePositions.single, const Duration(seconds: 65));
  });

  test('a downloaded episode still plays from its download', () async {
    final feed = Uri.parse('https://x.test/f');
    unawaited(
      player.play(
        Podcast(feedUrl: feed, title: 'P'),
        Episode(
          guid: 'A',
          title: 'A',
          enclosure: Enclosure(url: Uri.parse('https://cdn.test/a.mp3')),
        ),
      ),
    );
    await untilFilePlayed(audio);
    expect(audio.setFilePathCalls, ['/private/dl/a.mp3']);
    expect(downloads.pinCalls.map((c) => c.$1), ['pin']);
  });

  test('the now-playing item shows the stored cover and the tags, and drops '
      'the art of a normal episode that is a file URL', () async {
    final tagged = LocalFile(
      id: 'abc',
      title: 'Song',
      artist: 'Ana',
      album: 'Disc',
      path: '/s/abc.mp3',
      coverPath: '/s/abc.cover.png',
      originalName: 'song.mp3',
      sizeBytes: 1,
      mimeType: 'audio/mpeg',
      addedAt: DateTime.utc(2026),
    );
    final item = mediaItemFor(
      PlaybackState(podcast: tagged.podcast, episode: tagged.episode),
    )!;
    expect(item.title, 'Song');
    expect(item.artist, 'Ana');
    expect(item.album, 'Disc');
    expect(item.artUri, Uri.file('/s/abc.cover.png'));
    expect(item.id, isNot(contains('http')));

    final other = mediaItemFor(
      PlaybackState(
        podcast: Podcast(feedUrl: Uri.parse('https://x.test/f'), title: 'P'),
        episode: Episode(
          guid: 'g',
          title: 'E',
          enclosure: Enclosure(url: Uri.parse('https://cdn.test/e.mp3')),
          imageUrl: Uri.file('/etc/passwd'),
        ),
      ),
    )!;
    expect(other.artUri, isNull);
  });

  test('a file whose copy is gone does not resolve', () async {
    final files = LocalFilesEpisodeFiles(library, downloads);
    expect(await files.localPath(localFilesFeedUrl, file.id), file.path);
    File(file.path).deleteSync();
    expect(await files.localPath(localFilesFeedUrl, file.id), isNull);
    expect(await files.localPath(localFilesFeedUrl, 'unknown'), isNull);
  });
}
