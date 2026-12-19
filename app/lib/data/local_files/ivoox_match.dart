import 'package:drift/drift.dart';

import '../../domain/ivoox_id.dart';
import '../../domain/local_files.dart';
import '../database/app_database.dart';

/// What a stored episode of a followed podcast gives a file of My files (S15).
class IvooxMatch {
  const IvooxMatch({required this.title, required this.podcast, this.cover});

  /// The episode's title.
  final String title;

  /// The podcast's title: the file's artist and album (S10 groups by either,
  /// so every file of a podcast lands in one group).
  final String podcast;

  /// The episode's image, else the podcast's: a remote URL of a followed
  /// podcast, shown through the app's cover cache, never fetched for the file.
  final Uri? cover;
}

/// Whether [host] is iVoox's.
bool _isIvoox(String host) =>
    host == 'ivoox.com' || host.endsWith('.ivoox.com');

/// Whether the stored episode is iVoox's audio [id]: its guid is exactly
/// `https://www.ivoox.com/<id>` (www or bare host, path exactly `/<id>`), or
/// its enclosure is on an iVoox host and the URL path holds the literal
/// `_mf_<id>_` (never the query). Other providers' episodes never match.
bool _isIvooxEpisode(String guid, String enclosureUrl, String id) {
  final g = Uri.tryParse(guid);
  if (g != null &&
      (g.scheme == 'https' || g.scheme == 'http') &&
      (g.host == 'www.ivoox.com' || g.host == 'ivoox.com') &&
      g.path == '/$id' &&
      !g.hasQuery &&
      !g.hasFragment) {
    return true;
  }
  final e = Uri.tryParse(enclosureUrl);
  return e != null &&
      (e.scheme == 'https' || e.scheme == 'http') &&
      _isIvoox(e.host) &&
      e.path.contains('_mf_${id}_');
}

/// The stored episode of a followed podcast (not removed) for the file name
/// [fileName], by its iVoox id (see [_isIvooxEpisode]). Read-only over
/// `podcasts` and `episodes`: no network and no write. Null when the name has
/// no id or nothing matches.
Future<IvooxMatch?> findIvooxMatch(AppDatabase db, String fileName) async {
  final id = ivooxAudioId(fileName);
  if (id == null) return null;
  final episodes = db.episodes;
  final podcasts = db.podcasts;
  // The query only narrows to rows that hold the digits (`contains` escapes
  // LIKE wildcards); the qualification is done on parsed URLs.
  final query =
      db.select(episodes).join([
          innerJoin(
            podcasts,
            podcasts.feedUrl.equalsExp(episodes.feedUrl) &
                podcasts.removed.equals(false),
          ),
        ])
        ..where(episodes.guid.contains(id) | episodes.enclosureUrl.contains(id))
        ..orderBy([
          OrderingTerm.asc(podcasts.addedAt),
          OrderingTerm.asc(podcasts.feedUrl),
          OrderingTerm.asc(episodes.feedIndex),
        ]);
  for (final row in await query.get()) {
    final episode = row.readTable(episodes);
    if (!_isIvooxEpisode(episode.guid, episode.enclosureUrl, id)) continue;
    final podcast = row.readTable(podcasts);
    return IvooxMatch(
      title: episode.title,
      podcast: podcast.title,
      cover:
          remoteCoverUri(episode.imageUrl) ?? remoteCoverUri(podcast.imageUrl),
    );
  }
  return null;
}
