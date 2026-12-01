import 'dart:async';

import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/state/chapter_downloads.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_download_manager.dart';
import '../support/fake_episode_chapters.dart';
import '../support/fake_episode_transcripts.dart';
import '../support/fake_podcast_repository.dart';

final _feed = Uri.parse('https://feed.example.com/rss');
final _transcript = TranscriptRef(
  url: Uri.parse('https://feed.example.com/t.vtt'),
  mimeType: 'text/vtt',
);
final _chapters = ChaptersRef(
  url: Uri.parse('https://feed.example.com/c.json'),
  mimeType: 'application/json',
);

Episode _ep(String guid, {bool transcript = true, bool chapters = false}) =>
    Episode(
      guid: guid,
      title: guid,
      enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid.mp3')),
      transcripts: transcript ? [_transcript] : const [],
      chapters: chapters ? _chapters : null,
    );

EpisodeDownload _download(String guid, DownloadStatus status) =>
    EpisodeDownload(
      feedUrl: _feed,
      guid: guid,
      status: status,
      createdAt: DateTime.utc(2026, 1, 1),
      attemptId: 'a1',
    );

void main() {
  late FakeDownloadManager downloads;
  late FakeEpisodeChapters chapters;
  late FakeEpisodeTranscripts transcripts;
  late ChapterDownloads watcher;

  setUp(() {
    downloads = FakeDownloadManager();
    chapters = FakeEpisodeChapters();
    transcripts = FakeEpisodeTranscripts();
    final podcasts = FakePodcastRepository([
      Podcast(
        feedUrl: _feed,
        title: 'P',
        episodes: [
          _ep('both', chapters: true),
          _ep('t'),
          _ep('plain', transcript: false),
        ],
      ),
    ]);
    watcher = ChapterDownloads(
      downloads: downloads,
      podcasts: podcasts,
      chapters: chapters,
      transcripts: transcripts,
    )..start();
  });
  tearDown(() => watcher.dispose());

  Future<void> settle() async {
    await pumpEventQueue();
    await watcher.idle;
  }

  test('start-up runs the generated transcripts pass once, before the saves '
      '(transcripts-more S4)', () async {
    await settle();
    expect(transcripts.syncCalls, 1);
    downloads.seed(_download('t', DownloadStatus.downloaded));
    await settle();
    expect(transcripts.syncCalls, 1);
  });

  test('a finished download gets its transcript saved', () async {
    downloads.seed(_download('t', DownloadStatus.downloading));
    await settle();
    expect(transcripts.saveCalls, isEmpty);
    downloads.seed(_download('t', DownloadStatus.downloaded));
    await settle();
    expect(transcripts.saveCalls.map((c) => c.$2.guid), ['t']);
    expect(transcripts.saveCalls.single.$1, _feed);
    // No chapters on that episode: none requested.
    expect(chapters.saveCalls, isEmpty);
  });

  test(
    'chapters and transcript are both saved when the episode has both',
    () async {
      downloads.seed(_download('both', DownloadStatus.downloaded));
      await settle();
      expect(chapters.saveCalls.map((c) => c.$2.guid), ['both']);
      expect(transcripts.saveCalls.map((c) => c.$2.guid), ['both']);
    },
  );

  test(
    'no transcript, unknown episode or unfinished download: nothing',
    () async {
      downloads.seed(_download('plain', DownloadStatus.downloaded));
      downloads.seed(_download('unknown', DownloadStatus.downloaded));
      downloads.seed(_download('t', DownloadStatus.failed));
      await settle();
      expect(transcripts.saveCalls, isEmpty);
    },
  );

  test(
    'a failing transcript save does not stop the chapters or the next one',
    () async {
      transcripts.saveError = StateError('disk');
      downloads.seed(_download('both', DownloadStatus.downloaded));
      downloads.seed(_download('t', DownloadStatus.downloaded));
      await settle();
      expect(chapters.saveCalls.map((c) => c.$2.guid), ['both']);
      expect(transcripts.saveCalls.map((c) => c.$2.guid), ['both', 't']);
    },
  );

  test(
    'a slow transcript save never delays the chapters of the next ones',
    () async {
      final gate = Completer<void>();
      transcripts.saveGate = gate.future;
      downloads.seed(_download('t', DownloadStatus.downloaded));
      await pumpEventQueue();
      expect(transcripts.saveCalls.map((c) => c.$2.guid), ['t']);
      // The transcript save of "t" is stuck; the next download's chapters are
      // saved all the same.
      downloads.seed(_download('both', DownloadStatus.downloaded));
      await pumpEventQueue();
      expect(chapters.saveCalls.map((c) => c.$2.guid), ['both']);
      expect(transcripts.saveCalls.map((c) => c.$2.guid), ['t']);
      gate.complete();
      await settle();
      expect(transcripts.saveCalls.map((c) => c.$2.guid), ['t', 'both']);
    },
  );

  test(
    'idle waits for the transcripts too, and dispose finishes them',
    () async {
      final gate = Completer<void>();
      transcripts.saveGate = gate.future;
      downloads.seed(_download('t', DownloadStatus.downloaded));
      await pumpEventQueue();
      var idle = false;
      unawaited(watcher.idle.then((_) => idle = true));
      await pumpEventQueue();
      expect(idle, isFalse);
      gate.complete();
      await settle();
      expect(idle, isTrue);
    },
  );
}
