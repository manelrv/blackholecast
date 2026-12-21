import 'package:drift/drift.dart';

import '../../domain/ivoox_id.dart';
import '../../domain/local_files.dart';
import '../database/app_database.dart';

/// Whether [host] is iVoox's.
bool _isIvoox(String host) =>
    host == 'ivoox.com' || host.endsWith('.ivoox.com');

/// Whether the episode is iVoox's audio [id] (stored, S15, or read from a
/// feed, S16): its guid is exactly
/// `https://www.ivoox.com/<id>` (www or bare host, path exactly `/<id>`), or
/// its enclosure is on an iVoox host and the URL path holds the literal
/// `_mf_<id>_` (never the query). Other providers' episodes never match.
bool isIvooxEpisode(String guid, String enclosureUrl, String id) {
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
    if (!isIvooxEpisode(episode.guid, episode.enclosureUrl, id)) continue;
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
