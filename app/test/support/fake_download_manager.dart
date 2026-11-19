import 'dart:async';

import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/download_manager.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_repository.dart';

/// In-memory [DownloadManager] for widget tests: no files, no engine.
///
/// [enqueue] and [retry] make the download `queued`; [cancel] and [delete]
/// remove it; the tests move it on with [seed]. Every command is recorded.
class FakeDownloadManager implements DownloadManager {
  FakeDownloadManager([Iterable<EpisodeDownload> initial = const []]) {
    for (final d in initial) {
      _items[(normalizeFeedUrl(d.feedUrl), d.guid)] = d;
    }
  }

  final _items = <(Uri, String), EpisodeDownload>{};
  final _changes = StreamController<void>.broadcast();
  final enqueueCalls = <(Podcast, Episode)>[];
  final cancelCalls = <(Uri, String)>[];
  final retryCalls = <(Uri, String)>[];
  final downloadOverMobileCalls = <(Uri, String)>[];
  final deleteCalls = <(Uri, String)>[];
  final deletePodcastCalls = <Uri>[];
  var deleteAllCalls = 0;
  var startCalls = 0;
  var now = DateTime.utc(2026, 5, 1);

  /// The network policy [enqueue] and [retry] give new attempts (Wi-Fi only is
  /// the app's default).
  var requestWifiOnly = true;

  /// Sets a download without recording a call.
  void seed(EpisodeDownload download) {
    _items[(normalizeFeedUrl(download.feedUrl), download.guid)] = download;
    _changes.add(null);
  }

  List<EpisodeDownload> get all => _sorted();

  List<EpisodeDownload> _sorted() => [..._items.values]
    ..sort((a, b) {
      final byDate = b.createdAt.compareTo(a.createdAt);
      return byDate != 0 ? byDate : a.guid.compareTo(b.guid);
    });

  Stream<T> _watch<T>(T Function() read) {
    late final StreamController<T> controller;
    StreamSubscription<void>? sub;
    controller = StreamController<T>(
      onListen: () {
        controller.add(read());
        sub = _changes.stream.listen((_) => controller.add(read()));
      },
      onCancel: () => sub?.cancel(),
    );
    return controller.stream;
  }

  @override
  Future<void> start() async => startCalls++;

  @override
  Stream<List<EpisodeDownload>> watchAll() => _watch(_sorted);

  @override
  Stream<Map<String, EpisodeDownload>> watchPodcast(Uri feedUrl) {
    final key = normalizeFeedUrl(feedUrl);
    return _watch(
      () => {
        for (final e in _items.entries)
          if (e.key.$1 == key) e.key.$2: e.value,
      },
    );
  }

  @override
  Stream<int> watchTotalBytes() => _watch(
    () => _items.values
        .where((d) => d.status == DownloadStatus.downloaded)
        .fold(0, (sum, d) => sum + d.bytes),
  );

  @override
  Future<EpisodeDownload?> get(Uri feedUrl, String guid) async =>
      _items[(normalizeFeedUrl(feedUrl), guid)];

  @override
  Future<String?> localPath(Uri feedUrl, String guid) async => null;

  @override
  Future<void> enqueue(Podcast podcast, Episode episode) async {
    enqueueCalls.add((podcast, episode));
    final key = (normalizeFeedUrl(podcast.feedUrl), episode.guid);
    final old = _items[key];
    if (old != null && old.status != DownloadStatus.failed) return;
    seed(
      EpisodeDownload(
        feedUrl: key.$1,
        guid: episode.guid,
        status: DownloadStatus.queued,
        createdAt: now,
        wifiOnly: requestWifiOnly,
      ),
    );
  }

  @override
  Future<void> cancel(Uri feedUrl, String guid) async {
    cancelCalls.add((feedUrl, guid));
    final key = (normalizeFeedUrl(feedUrl), guid);
    if (_items[key]?.isActive ?? false) {
      _items.remove(key);
      _changes.add(null);
    }
  }

  @override
  Future<void> retry(Uri feedUrl, String guid) async {
    retryCalls.add((feedUrl, guid));
    final key = (normalizeFeedUrl(feedUrl), guid);
    final old = _items[key];
    if (old == null || old.status != DownloadStatus.failed) return;
    seed(
      EpisodeDownload(
        feedUrl: old.feedUrl,
        guid: guid,
        status: DownloadStatus.queued,
        totalBytes: old.totalBytes,
        createdAt: old.createdAt,
        wifiOnly: requestWifiOnly,
      ),
    );
  }

  @override
  Future<void> downloadOverMobile(Uri feedUrl, String guid) async {
    downloadOverMobileCalls.add((feedUrl, guid));
    final old = _items[(normalizeFeedUrl(feedUrl), guid)];
    if (old == null ||
        (old.status != DownloadStatus.queued &&
            old.status != DownloadStatus.paused)) {
      return;
    }
    seed(
      EpisodeDownload(
        feedUrl: old.feedUrl,
        guid: guid,
        status: DownloadStatus.queued,
        totalBytes: old.totalBytes,
        createdAt: old.createdAt,
        wifiOnly: false,
      ),
    );
  }

  @override
  Future<void> delete(Uri feedUrl, String guid) async {
    deleteCalls.add((feedUrl, guid));
    if (_items.remove((normalizeFeedUrl(feedUrl), guid)) != null) {
      _changes.add(null);
    }
  }

  @override
  Future<void> deletePodcast(Uri feedUrl) async {
    deletePodcastCalls.add(feedUrl);
    final key = normalizeFeedUrl(feedUrl);
    _items.removeWhere((k, _) => k.$1 == key);
    _changes.add(null);
  }

  @override
  Future<void> deleteAll() async {
    deleteAllCalls++;
    _items.clear();
    _changes.add(null);
  }

  @override
  Future<void> dispose() async {}
}
