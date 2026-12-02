import 'package:drift/drift.dart';

import '../../domain/discovery.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import 'app_database.dart';

export '../../domain/discovery.dart';

/// Writes what [podcast] (read from the feed stored under [feedKey]) says
/// about recommendations, people and highlights, replacing what was stored for
/// that feed: `podcast_podroll`, `podcast_people` and `episode_soundbites`.
///
/// Only runs statements, never opens a transaction: call it in the
/// transaction that writes the feed's episodes, so the data and the episodes
/// commit or roll back together.
extension DiscoveryStore on AppDatabase {
  Future<void> replaceDiscoveryData(String feedKey, Podcast podcast) async {
    await (delete(
      podcastPodroll,
    )..where((t) => t.feedUrl.equals(feedKey))).go();
    await (delete(
      podcastCategories,
    )..where((t) => t.feedUrl.equals(feedKey))).go();
    await (delete(podcastPeople)..where((t) => t.feedUrl.equals(feedKey))).go();
    await (delete(
      episodeSoundbites,
    )..where((t) => t.feedUrl.equals(feedKey))).go();

    PodcastPeopleCompanion person(String guid, int position, Person p) =>
        PodcastPeopleCompanion.insert(
          feedUrl: feedKey,
          guid: Value(guid),
          position: position,
          name: p.name,
          nameKey: personNameKey(p.name),
          role: p.role,
          personGroup: p.group,
          imageUrl: Value(p.imageUrl?.toString()),
          href: Value(personLinkKey(p.href)),
        );

    await batch((batch) {
      batch.insertAll(podcastPodroll, [
        for (final (i, item) in podcast.podroll.indexed)
          PodcastPodrollCompanion.insert(
            feedUrl: feedKey,
            position: i,
            feedGuid: Value(item.feedGuid),
            remoteFeedUrl: Value(item.feedUrl?.toString()),
            title: Value(item.title),
            medium: Value(item.medium),
          ),
      ]);
      batch.insertAll(podcastCategories, [
        for (final (i, name) in podcast.categories.indexed)
          PodcastCategoriesCompanion.insert(
            feedUrl: feedKey,
            position: i,
            name: name,
          ),
      ]);
      batch.insertAll(podcastPeople, [
        for (final (i, p) in podcast.people.indexed) person('', i, p),
        for (final e in podcast.episodes)
          for (final (i, p) in e.people.indexed) person(e.guid, i, p),
      ]);
      batch.insertAll(episodeSoundbites, [
        for (final e in podcast.episodes)
          for (final (i, s) in e.soundbites.indexed)
            EpisodeSoundbitesCompanion.insert(
              feedUrl: feedKey,
              guid: e.guid,
              position: i,
              startMs: s.start.inMilliseconds,
              durationMs: s.duration.inMilliseconds,
              title: Value(s.title),
            ),
      ]);
    });
  }
}

/// [DiscoveryRepository] on the tables of `tables.dart` (v19). Read only: the
/// data is written with the feed by `DriftPodcastRepository`.
class DriftDiscoveryRepository implements DiscoveryRepository {
  DriftDiscoveryRepository(this._db);

  final AppDatabase _db;

  static String _key(Uri feedUrl) => normalizeFeedUrl(feedUrl).toString();

  @override
  Stream<List<PodrollItem>> watchPodroll(Uri feedUrl) {
    final query = _db.select(_db.podcastPodroll)
      ..where((t) => t.feedUrl.equals(_key(feedUrl)))
      ..orderBy([(t) => OrderingTerm.asc(t.position)]);
    return query.watch().map(
      (rows) => [
        for (final r in rows)
          PodrollItem(
            feedGuid: r.feedGuid,
            feedUrl: r.remoteFeedUrl == null
                ? null
                : Uri.parse(r.remoteFeedUrl!),
            title: r.title,
            medium: r.medium,
          ),
      ],
    );
  }

  @override
  Stream<List<Person>> watchPodcastPeople(Uri feedUrl) =>
      _people(_key(feedUrl), '');

  @override
  Stream<List<Person>> watchEpisodePeople(Uri feedUrl, String guid) =>
      _people(_key(feedUrl), guid);

  Stream<List<Person>> _people(String feedKey, String guid) {
    final query = _db.select(_db.podcastPeople)
      ..where((t) => t.feedUrl.equals(feedKey) & t.guid.equals(guid))
      ..orderBy([(t) => OrderingTerm.asc(t.position)]);
    return query.watch().map(
      (rows) => [
        for (final r in rows)
          Person(
            name: r.name,
            role: r.role,
            group: r.personGroup,
            imageUrl: r.imageUrl == null ? null : Uri.parse(r.imageUrl!),
            href: r.href == null ? null : Uri.parse(r.href!),
          ),
      ],
    );
  }

  @override
  Stream<List<Soundbite>> watchSoundbites(Uri feedUrl, String guid) {
    final query = _db.select(_db.episodeSoundbites)
      ..where((t) => t.feedUrl.equals(_key(feedUrl)) & t.guid.equals(guid))
      ..orderBy([(t) => OrderingTerm.asc(t.position)]);
    return query.watch().map(
      (rows) => [
        for (final r in rows)
          Soundbite(
            start: Duration(milliseconds: r.startMs),
            duration: Duration(milliseconds: r.durationMs),
            title: r.title,
          ),
      ],
    );
  }

  @override
  Stream<List<SoundbiteEntry>> watchRecentSoundbites({int limit = 12}) => _db
      .customSelect(
        'SELECT s.feed_url, s.guid, s.start_ms, s.duration_ms, s.title '
        'FROM episode_soundbites s '
        'JOIN podcasts p ON p.feed_url = s.feed_url AND p.removed = 0 '
        'JOIN episodes e ON e.feed_url = s.feed_url AND e.guid = s.guid '
        'WHERE s.position = 0 '
        'ORDER BY e.published_at DESC, s.feed_url, s.guid LIMIT ?1',
        variables: [Variable.withInt(limit)],
        readsFrom: {_db.episodeSoundbites, _db.podcasts, _db.episodes},
      )
      .watch()
      .map(
        (rows) => [
          for (final r in rows)
            SoundbiteEntry(
              feedUrl: Uri.parse(r.read<String>('feed_url')),
              guid: r.read<String>('guid'),
              soundbite: Soundbite(
                start: Duration(milliseconds: r.read<int>('start_ms')),
                duration: Duration(milliseconds: r.read<int>('duration_ms')),
                title: r.read<String?>('title'),
              ),
            ),
        ],
      );

  @override
  Stream<Map<Uri, List<String>>> watchFeedCategories() {
    final query =
        _db.select(_db.podcastCategories).join([
          innerJoin(
            _db.podcasts,
            _db.podcasts.feedUrl.equalsExp(_db.podcastCategories.feedUrl) &
                _db.podcasts.removed.equals(false),
          ),
        ])..orderBy([
          OrderingTerm.asc(_db.podcastCategories.feedUrl),
          OrderingTerm.asc(_db.podcastCategories.position),
        ]);
    return query.watch().map((rows) {
      final byFeed = <Uri, List<String>>{};
      for (final r in rows) {
        final c = r.readTable(_db.podcastCategories);
        (byFeed[Uri.parse(c.feedUrl)] ??= []).add(c.name);
      }
      return byFeed;
    });
  }

  @override
  Stream<PersonMatch> watchPerson(Person person) {
    final link = personLinkKey(person.href);
    final byLink = link != null;
    // Both columns are indexed. A podcast the user does not follow (tombstone)
    // and an episode the feed dropped are not places the person is found.
    return _db
        .customSelect(
          'SELECT pp.feed_url, pp.guid, pp.role FROM podcast_people pp '
          'JOIN podcasts p ON p.feed_url = pp.feed_url AND p.removed = 0 '
          'WHERE ${byLink ? 'pp.href' : 'pp.name_key'} = ?1 '
          "AND (pp.guid = '' OR EXISTS (SELECT 1 FROM episodes e "
          'WHERE e.feed_url = pp.feed_url AND e.guid = pp.guid)) '
          'ORDER BY pp.feed_url, pp.guid, pp.position',
          variables: [Variable.withString(link ?? personNameKey(person.name))],
          readsFrom: {_db.podcastPeople, _db.podcasts, _db.episodes},
        )
        .watch()
        .map(
          (rows) => PersonMatch(
            byLink: byLink,
            appearances: [
              for (final r in rows)
                PersonAppearance(
                  feedUrl: Uri.parse(r.read<String>('feed_url')),
                  guid: r.read<String>('guid').isEmpty
                      ? null
                      : r.read<String>('guid'),
                  role: r.read<String>('role'),
                ),
            ],
          ),
        );
  }
}
