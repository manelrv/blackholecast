import 'dart:async';
import 'dart:typed_data';

import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/download_manager.dart';
import 'package:blackholecast/domain/download_pins.dart';
import 'package:blackholecast/domain/episode_companions.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_repository.dart';

/// In-memory [DownloadManager] for widget tests: no files, no engine.
///
/// [enqueue] and [retry] make the download `queued`; [cancel] and [delete]
/// remove it; the tests move it on with [seed]. Every command is recorded.
///
/// With [settings] it mirrors the real manager's reaction to turning "Download
/// using mobile data" on: every queued or paused Wi-Fi-only attempt is
/// re-requested with mobile data allowed ([downloadOverMobile]).
class FakeDownloadManager implements DownloadManager {
  FakeDownloadManager([
    Iterable<EpisodeDownload> initial = const [],
    PlaybackSettingsRepository? settings,
  ]) {
    for (final d in initial) {
      _items[(normalizeFeedUrl(d.feedUrl), d.guid)] = d;
    }
    if (settings != null) {
      var allowed = false;
      var first = true;
      _settingsSub = settings.watch().listen((s) {
        final turnedOn = !first && !allowed && s.allowMobileData;
        first = false;
        allowed = s.allowMobileData;
        if (!turnedOn) return;
        for (final d in [..._items.values]) {
          // Automatic downloads stay Wi-Fi only (S11).
          if (d.wifiOnly && !d.auto) {
            unawaited(downloadOverMobile(d.feedUrl, d.guid));
          }
        }
      });
    }
  }

  StreamSubscription<PlaybackSettings>? _settingsSub;

  final _items = <(Uri, String), EpisodeDownload>{};
  final _changes = StreamController<void>.broadcast();
  final enqueueCalls = <(Podcast, Episode)>[];

  /// The subset of [enqueueCalls] made with `auto: true`, as (feed, guid).
  final autoEnqueueCalls = <(Uri, String)>[];

  /// Waited for by [enqueue] after recording the call.
  Future<void>? enqueueGate;

  /// When set, [deletePodcast] waits for it before deleting.
  Future<void>? deletePodcastGate;

  /// Decides whether [enqueue] fails: the error to throw, or null to succeed.
  Object? Function(Episode episode)? enqueueFailure;
  final cancelCalls = <(Uri, String)>[];
  final retryCalls = <(Uri, String)>[];
  final downloadOverMobileCalls = <(Uri, String)>[];
  final deleteCalls = <(Uri, String)>[];
  final deletePodcastCalls = <Uri>[];
  var deleteAllCalls = 0;
  var startCalls = 0;
  var now = DateTime.utc(2026, 5, 1);
  final _pins = DownloadPins();
  var _attempts = 0;

  /// The automatic deletions that were handed to [deleteAutomatically].
  final autoDeleteCalls = <(Uri, String)>[];

  /// The network policy [enqueue] and [retry] give new attempts (Wi-Fi only is
  /// the app's default).
  var requestWifiOnly = true;

  /// Saved companion files, by (feed, guid, kind).
  final companions = <(Uri, String, CompanionKind), Uint8List>{};

  void _dropCompanions(bool Function(Uri feed, String guid) test) =>
      companions.removeWhere((k, _) => test(k.$1, k.$2));

  /// How many times [readCompanion] ran.
  var companionReads = 0;

  @override
  Future<Uint8List?> readCompanion(
    Uri feedUrl,
    String guid,
    CompanionKind kind,
  ) async {
    companionReads++;
    return companions[(normalizeFeedUrl(feedUrl), guid, kind)];
  }

  @override
  Future<bool> saveCompanion(
    Uri feedUrl,
    String guid,
    CompanionKind kind,
    List<int> bytes,
  ) async {
    final key = (normalizeFeedUrl(feedUrl), guid);
    if (_items[key]?.status != DownloadStatus.downloaded ||
        bytes.isEmpty ||
        bytes.length > kind.maxBytes) {
      return false;
    }
    companions[(key.$1, key.$2, kind)] = Uint8List.fromList(bytes);
    return true;
  }

  @override
  Future<void> deleteCompanion(
    Uri feedUrl,
    String guid,
    CompanionKind kind,
  ) async {
    companions.remove((normalizeFeedUrl(feedUrl), guid, kind));
  }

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
  Future<void> enqueue(
    Podcast podcast,
    Episode episode, {
    bool auto = false,
    bool temporary = false,
    AutoEnqueueGuard? guard,
  }) async {
    enqueueCalls.add((podcast, episode));
    final tempKey = (normalizeFeedUrl(podcast.feedUrl), episode.guid);
    if (!temporary) temporaryKeys.remove(tempKey);
    if (auto) {
      autoEnqueueCalls.add((normalizeFeedUrl(podcast.feedUrl), episode.guid));
    }
    await enqueueGate;
    final failure = enqueueFailure?.call(episode);
    if (failure != null) throw failure;
    final key = (normalizeFeedUrl(podcast.feedUrl), episode.guid);
    // The fake has no settings or episode data: only the parts of the real
    // decision it can make (an existing row, the foreground flag).
    if (auto && guard != null && !guard.isForeground()) return;
    final old = _items[key];
    if (auto && old != null) return;
    if (old != null && old.status != DownloadStatus.failed) return;
    if (temporary) temporaryKeys.add(tempKey);
    seed(
      EpisodeDownload(
        feedUrl: key.$1,
        guid: episode.guid,
        status: DownloadStatus.queued,
        createdAt: now,
        // Automatic downloads are always Wi-Fi only.
        wifiOnly: auto || requestWifiOnly,
        auto: auto,
        attemptId: 'attempt-${++_attempts}',
      ),
    );
  }

  @override
  bool pin(Uri feedUrl, String guid) {
    _pins.pin(feedUrl, guid);
    return true;
  }

  @override
  void unpin(Uri feedUrl, String guid) {
    final waiting = _pins.unpin(feedUrl, guid);
    if (waiting.isNotEmpty) _autoDelete(feedUrl, guid, waiting);
  }

  /// Decides whether a [DeletionReason] holds. The fake has no settings or
  /// episode data, so by default every reason holds; tests that need the
  /// real evaluation use the real manager.
  bool Function(Uri feedUrl, String guid, DeletionReason reason)? reasonHolds;

  @override
  Future<void> deleteAutomatically(
    Uri feedUrl,
    String guid, {
    required String attemptId,
    required DeletionReason reason,
  }) async {
    autoDeleteCalls.add((feedUrl, guid));
    _autoDelete(feedUrl, guid, {(attemptId, reason)});
  }

  void _autoDelete(Uri feedUrl, String guid, Set<(String, DeletionReason)> rs) {
    final key = (normalizeFeedUrl(feedUrl), guid);
    final d = _items[key];
    if (d == null) return;
    final live = {
      for (final (id, reason) in rs)
        if (id == d.attemptId &&
            ((reason != DeletionReason.keepLimit &&
                    reason != DeletionReason.listCleanup) ||
                d.auto) &&
            (reasonHolds?.call(feedUrl, guid, reason) ?? true))
          (id, reason),
    };
    if (live.isEmpty) return;
    if (_pins.isPinned(feedUrl, guid)) {
      _pins.defer(feedUrl, guid, live);
      return;
    }
    _items.remove(key);
    _dropCompanions((f, g) => (f, g) == key);
    _changes.add(null);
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
        auto: old.auto,
        attemptId: 'attempt-${++_attempts}',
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
        auto: old.auto,
      ),
    );
  }

  /// The episodes marked temporary by [enqueue], as (feed, guid).
  final temporaryKeys = <(Uri, String)>{};

  /// Every [deleteTemporary] call that deleted, as (feed, guid).
  final temporaryDeletes = <(Uri, String)>[];

  @override
  Future<bool> deleteTemporary(Uri feedUrl, String guid) async {
    final key = (normalizeFeedUrl(feedUrl), guid);
    if (!temporaryKeys.remove(key)) return false;
    temporaryDeletes.add(key);
    if (_items.remove(key) != null) _changes.add(null);
    return true;
  }

  @override
  Future<void> delete(Uri feedUrl, String guid) async {
    deleteCalls.add((feedUrl, guid));
    final key = (normalizeFeedUrl(feedUrl), guid);
    temporaryKeys.remove(key);
    _dropCompanions((f, g) => (f, g) == key);
    if (_items.remove(key) != null) {
      _changes.add(null);
    }
  }

  @override
  Future<void> deletePodcast(Uri feedUrl) async {
    deletePodcastCalls.add(feedUrl);
    await deletePodcastGate;
    final key = normalizeFeedUrl(feedUrl);
    _items.removeWhere((k, _) => k.$1 == key);
    _dropCompanions((f, _) => f == key);
    _changes.add(null);
  }

  @override
  Future<void> deleteAll() async {
    deleteAllCalls++;
    _items.clear();
    companions.clear();
    _changes.add(null);
  }

  @override
  Future<void> dispose() async => _settingsSub?.cancel();
}
