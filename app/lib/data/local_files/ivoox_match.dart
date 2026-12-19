import 'package:drift/drift.dart';

import '../../domain/ivoox_id.dart';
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

/// The stored episode of a followed podcast (not removed) for the file name
/// [fileName], by its iVoox id: a guid that ends with `/<id>` (iVoox feeds use
/// `https://www.ivoox.com/<id>`) or an enclosure URL holding `_mf_<id>_`.
/// Read-only over `podcasts` and `episodes`: no network and no write. Null
/// when the name has no id or nothing matches.
Future<IvooxMatch?> findIvooxMatch(AppDatabase db, String fileName) async {
  final id = ivooxAudioId(fileName);
  if (id == null) return null;
  final episodes = db.episodes;
  final podcasts = db.podcasts;
  final query =
      db.select(episodes).join([
          innerJoin(
            podcasts,
            podcasts.feedUrl.equalsExp(episodes.feedUrl) &
                podcasts.removed.equals(false),
          ),
        ])
        ..where(
          // The id is digits only: nothing to escape in the guid pattern.
          episodes.guid.like('%/$id') |
              episodes.enclosureUrl.contains('_mf_${id}_'),
        )
        ..orderBy([
          OrderingTerm.asc(podcasts.addedAt),
          OrderingTerm.asc(podcasts.feedUrl),
          OrderingTerm.asc(episodes.feedIndex),
        ])
        ..limit(1);
  final row = await query.getSingleOrNull();
  if (row == null) return null;
  final episode = row.readTable(episodes);
  final podcast = row.readTable(podcasts);
  return IvooxMatch(
    title: episode.title,
    podcast: podcast.title,
    cover: _remote(episode.imageUrl) ?? _remote(podcast.imageUrl),
  );
}

Uri? _remote(String? url) {
  final uri = url == null ? null : Uri.tryParse(url);
  return uri != null && (uri.scheme == 'http' || uri.scheme == 'https')
      ? uri
      : null;
}
