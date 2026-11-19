import 'dart:convert';

import 'package:drift/drift.dart';

import '../../domain/download_manager.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart';
import '../feed/feed_fetcher.dart';
import 'app_database.dart';
import 'row_mapping.dart';

/// Subscriptions on the device database.
///
/// Unsubscribing sets the `removed` tombstone and keeps the row, its episodes
/// and the episode states. Credentials are not stored: they go to the
/// platform keychain when background refresh arrives.
///
/// With [downloads], unsubscribing also deletes the podcast's downloads (S7).
class DriftPodcastRepository implements PodcastRepository {
  DriftPodcastRepository(
    this._db,
    this._fetcher, {
    DateTime Function()? clock,
    this._downloads,
  }) : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final FeedFetcher _fetcher;
  final DateTime Function() _clock;
  final DownloadManager? _downloads;

  @override
  Stream<List<Podcast>> watchSubscriptions() {
    final query = _db.select(_db.podcasts)
      ..where((p) => p.removed.equals(false));
    // Sorted in Dart: SQLite's lower() does not fold non-ASCII letters.
    return query.watch().asyncMap((rows) => _withEpisodes(_byTitle(rows)));
  }

  List<PodcastRow> _byTitle(List<PodcastRow> rows) => [...rows]
    ..sort((a, b) {
      final byTitle = a.title.toLowerCase().compareTo(b.title.toLowerCase());
      return byTitle != 0 ? byTitle : a.feedUrl.compareTo(b.feedUrl);
    });

  Future<List<Podcast>> _withEpisodes(List<PodcastRow> rows) async {
    if (rows.isEmpty) return const [];
    final keys = [for (final r in rows) r.feedUrl];
    final episodes =
        await (_db.select(_db.episodes)
              ..where((e) => e.feedUrl.isIn(keys))
              ..orderBy([(e) => OrderingTerm.asc(e.feedIndex)]))
            .get();
    final byFeed = <String, List<Episode>>{};
    for (final e in episodes) {
      (byFeed[e.feedUrl] ??= []).add(episodeFromRow(e));
    }
    return List.unmodifiable([
      for (final r in rows) podcastFromRow(r, byFeed[r.feedUrl] ?? const []),
    ]);
  }

  @override
  Future<Podcast> subscribe(Uri feedUrl, {FeedCredentials? credentials}) async {
    final result = await _fetcher.fetch(feedUrl, credentials: credentials);
    final podcast = switch (result) {
      FeedUpdated(:final podcast) => podcast,
      // No validators are sent, so a 304 would be a server bug.
      FeedNotModified() => throw const FeedFetchException(
        FeedFetchErrorKind.httpStatus,
        'unexpected 304 without validators',
        statusCode: 304,
      ),
    };
    final key = normalizeFeedUrl(feedUrl).toString();
    final now = _clock().toUtc();
    final deviceId = await _db.deviceId();

    await _db.transaction(() async {
      final existing = await (_db.select(
        _db.podcasts,
      )..where((p) => p.feedUrl.equals(key))).getSingleOrNull();
      await _db
          .into(_db.podcasts)
          .insertOnConflictUpdate(
            PodcastsCompanion.insert(
              feedUrl: key,
              title: podcast.title,
              author: Value(podcast.author),
              description: Value(podcast.description),
              link: Value(podcast.link?.toString()),
              imageUrl: Value(podcast.imageUrl?.toString()),
              language: Value(podcast.language),
              type: podcast.type.name,
              addedAt: existing?.addedAt ?? now,
              removed: const Value(false),
              updatedAt: now,
              deviceId: deviceId,
            ),
          );
      // S11: an episode that has a download (in any state) stays stored even
      // when the feed dropped it, so the offline copy still plays and a failed
      // download can be retried. It goes after the feed's own episodes.
      final inFeed = {for (final e in podcast.episodes) e.guid};
      final downloaded = {
        for (final d in await (_db.select(
          _db.downloads,
        )..where((d) => d.feedUrl.equals(key))).get())
          d.guid,
      };
      final kept = [
        for (final e
            in await (_db.select(_db.episodes)
                  ..where((e) => e.feedUrl.equals(key))
                  ..orderBy([(e) => OrderingTerm.asc(e.feedIndex)]))
                .get())
          if (downloaded.contains(e.guid) && !inFeed.contains(e.guid)) e,
      ];
      await (_db.delete(
        _db.episodes,
      )..where((e) => e.feedUrl.equals(key))).go();
      await _db.batch((batch) {
        batch.insertAll(_db.episodes, [
          for (var i = 0; i < podcast.episodes.length; i++)
            _episodeToCompanion(key, i, podcast.episodes[i]),
          for (var i = 0; i < kept.length; i++)
            kept[i]
                .toCompanion(true)
                .copyWith(feedIndex: Value(podcast.episodes.length + i)),
        ], mode: InsertMode.insertOrReplace);
      });
    });
    return podcast;
  }

  @override
  Future<void> unsubscribe(Uri feedUrl) async {
    final key = normalizeFeedUrl(feedUrl).toString();
    final now = _clock().toUtc();
    final deviceId = await _db.deviceId();
    await _db.transaction(() async {
      await (_db.update(
        _db.podcasts,
      )..where((p) => p.feedUrl.equals(key) & p.removed.equals(false))).write(
        PodcastsCompanion(
          removed: const Value(true),
          updatedAt: Value(now),
          deviceId: Value(deviceId),
        ),
      );
      // S8: its episodes leave the Up Next queue, in the same transaction.
      final dropped = await (_db.delete(
        _db.queueItems,
      )..where((q) => q.feedUrl.equals(key))).go();
      if (dropped == 0) return;
      await _db.renumberQueue();
      await _db.stampQueue(now, deviceId);
    });
    // S7: its downloads go too. Files cannot join the transaction; a failure
    // here leaves them for the user to delete and never undoes the
    // unsubscribe.
    try {
      await _downloads?.deletePodcast(feedUrl);
    } catch (_) {}
  }
}

EpisodesCompanion _episodeToCompanion(String feedKey, int index, Episode e) =>
    EpisodesCompanion.insert(
      feedUrl: feedKey,
      guid: e.guid,
      feedIndex: index,
      title: e.title,
      description: Value(e.description),
      link: Value(e.link?.toString()),
      imageUrl: Value(e.imageUrl?.toString()),
      enclosureUrl: e.enclosure.url.toString(),
      enclosureLengthBytes: Value(e.enclosure.lengthBytes),
      enclosureMimeType: Value(e.enclosure.mimeType),
      publishedAt: Value(e.publishedAt?.toUtc()),
      durationMs: Value(e.duration?.inMilliseconds),
      season: Value(e.season),
      seasonName: Value(e.seasonName),
      number: Value(e.number),
      numberDisplay: Value(e.numberDisplay),
      type: e.type.name,
      explicit: Value(e.explicit),
      transcripts: Value(
        jsonEncode([
          for (final t in e.transcripts)
            {
              'url': t.url.toString(),
              'mimeType': t.mimeType,
              'language': t.language,
              'rel': t.rel,
            },
        ]),
      ),
      chaptersUrl: Value(e.chapters?.url.toString()),
      chaptersMimeType: Value(e.chapters?.mimeType),
    );
