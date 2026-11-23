import 'dart:async';

import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/state/chapter_downloads.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_download_manager.dart';
import '../support/fake_episode_chapters.dart';
import '../support/fake_podcast_repository.dart';

final _feed = Uri.parse('https://feed.example.com/rss');
final _chapters = ChaptersRef(
  url: Uri.parse('https://feed.example.com/c.json'),
  mimeType: 'application/json',
);

Episode _ep(String guid, {bool withChapters = true}) => Episode(
  guid: guid,
  title: guid,
  enclosure: Enclosure(url: Uri.parse('https://cdn.example.com/$guid.mp3')),
  chapters: withChapters ? _chapters : null,
);

EpisodeDownload _download(
  String guid,
  DownloadStatus status, {
  String attempt = 'a1',
}) => EpisodeDownload(
  feedUrl: _feed,
  guid: guid,
  status: status,
  createdAt: DateTime.utc(2026, 1, 1),
  attemptId: attempt,
);

void main() {
  late FakeDownloadManager downloads;
  late FakeEpisodeChapters chapters;
  late FakePodcastRepository podcasts;
  late ChapterDownloads watcher;

  setUp(() {
    downloads = FakeDownloadManager();
    chapters = FakeEpisodeChapters();
    podcasts = FakePodcastRepository([
      Podcast(
        feedUrl: _feed,
        title: 'P',
        episodes: [_ep('g1'), _ep('g2'), _ep('plain', withChapters: false)],
      ),
    ]);
    watcher = ChapterDownloads(
      downloads: downloads,
      podcasts: podcasts,
      chapters: chapters,
    )..start();
  });
  tearDown(() => watcher.dispose());

  Future<void> settle() async {
    await pumpEventQueue();
    await watcher.idle;
  }

  test('a download that completes gets its chapters saved', () async {
    downloads.seed(_download('g1', DownloadStatus.queued));
    await settle();
    expect(chapters.saveCalls, isEmpty);
    downloads.seed(_download('g1', DownloadStatus.downloading));
    downloads.seed(_download('g1', DownloadStatus.downloaded));
    await settle();
    expect(chapters.saveCalls, hasLength(1));
    expect(chapters.saveCalls.single.$1, _feed);
    expect(chapters.saveCalls.single.$2.guid, 'g1');
    expect(chapters.saveCalls.single.$2.chapters, isNotNull);
  });

  test('failed and unfinished downloads save nothing', () async {
    downloads.seed(_download('g1', DownloadStatus.failed));
    downloads.seed(_download('g2', DownloadStatus.paused));
    await settle();
    expect(chapters.saveCalls, isEmpty);
  });

  test('downloads that are already complete at start are handled', () async {
    await watcher.dispose();
    downloads.seed(_download('g1', DownloadStatus.downloaded));
    watcher = ChapterDownloads(
      downloads: downloads,
      podcasts: podcasts,
      chapters: chapters,
    )..start();
    await settle();
    expect(chapters.saveCalls.map((c) => c.$2.guid), ['g1']);
  });

  test('an attempt is handled once, a new attempt again', () async {
    downloads.seed(_download('g1', DownloadStatus.downloaded));
    await settle();
    downloads.seed(
      _download('g2', DownloadStatus.downloaded),
    ); // other emission
    await settle();
    expect(chapters.saveCalls.map((c) => c.$2.guid), ['g1', 'g2']);
    // The download is deleted and requested again: a new attempt.
    await downloads.delete(_feed, 'g1');
    downloads.seed(_download('g1', DownloadStatus.downloaded, attempt: 'a2'));
    await settle();
    expect(chapters.saveCalls.map((c) => c.$2.guid), ['g1', 'g2', 'g1']);
  });

  test(
    'episodes without podcast:chapters, or unknown ones, are skipped',
    () async {
      downloads.seed(_download('plain', DownloadStatus.downloaded));
      downloads.seed(_download('unknown', DownloadStatus.downloaded));
      await settle();
      expect(chapters.saveCalls, isEmpty);
    },
  );

  test('a failing save does not stop the next ones', () async {
    chapters.saveError = StateError('disk');
    downloads.seed(_download('g1', DownloadStatus.downloaded));
    await settle();
    downloads.seed(_download('g2', DownloadStatus.downloaded));
    await settle();
    expect(chapters.saveCalls.map((c) => c.$2.guid), ['g1', 'g2']);
  });

  test('a failing subscriptions read is survived', () async {
    final broken = ChapterDownloads(
      downloads: downloads,
      podcasts: _BrokenPodcasts(),
      chapters: chapters,
    )..start();
    downloads.seed(_download('g1', DownloadStatus.downloaded));
    await pumpEventQueue();
    await broken.idle;
    await broken.dispose();
  });

  test('nothing happens after dispose', () async {
    await watcher.dispose();
    downloads.seed(_download('g1', DownloadStatus.downloaded));
    await settle();
    expect(chapters.saveCalls, isEmpty);
  });
}

class _BrokenPodcasts extends FakePodcastRepository {
  @override
  Stream<List<Podcast>> watchSubscriptions() =>
      Stream.error(StateError('db closed'));
}
