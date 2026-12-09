import 'package:drift/drift.dart';

import '../../domain/plain_text.dart';
import 'transcript_search_index.dart';

/// Keeps `episode_search` (the FTS5 index of `episode_search.drift`) in step
/// with `episodes`: one row per stored episode of a subscribed podcast (not
/// tombstoned), title as stored and notes as plain text ([plainTextFromHtml]).
///
/// Every method only runs statements, never opens a transaction: callers call
/// them inside the transaction that wrote `episodes` (or `podcasts`), so the
/// index and the data commit or roll back together. Raw SQL on purpose: the
/// v15 to v16 migration uses the same code.
extension EpisodeSearchIndex on DatabaseConnectionUser {
  static const _select =
      'SELECT e.feed_url, e.guid, e.title, e.description FROM episodes e '
      'JOIN podcasts p ON p.feed_url = e.feed_url WHERE p.removed = 0';

  /// Forgets every row of [feedUrl].
  ///
  /// The transcript lines of the podcast go with it
  /// ([unindexTranscripts]); not used by the v15 to v16 migration, which runs
  /// before that table exists.
  Future<void> unindexEpisodes(String feedUrl) async {
    await customStatement('DELETE FROM episode_search WHERE feed_url = ?', [
      feedUrl,
    ]);
    await unindexTranscripts(feedUrl);
  }

  /// Rewrites the rows of [feedUrl] from the stored episodes: none when the
  /// podcast is unsubscribed or unknown. The transcript lines of an episode
  /// that is no longer stored are dropped ([pruneTranscripts]).
  ///
  /// [notes] maps a description to its [plainTextFromHtml], prepared earlier
  /// (off the UI isolate); a description it lacks is converted here.
  Future<void> reindexEpisodes(
    String feedUrl, {
    Map<String, String>? notes,
  }) async {
    await customStatement('DELETE FROM episode_search WHERE feed_url = ?', [
      feedUrl,
    ]);
    await pruneTranscripts(feedUrl);
    await _insert(
      await customSelect(
        '$_select AND e.feed_url = ?',
        variables: [Variable.withString(feedUrl)],
      ).get(),
      notes,
    );
  }

  /// Rewrites the row of one episode (a download restored a row a refresh
  /// had dropped): only when its podcast is subscribed.
  Future<void> reindexEpisode(String feedUrl, String guid) async {
    await customStatement(
      'DELETE FROM episode_search WHERE feed_url = ? AND guid = ?',
      [feedUrl, guid],
    );
    await _insert(
      await customSelect(
        '$_select AND e.feed_url = ? AND e.guid = ?',
        variables: [Variable.withString(feedUrl), Variable.withString(guid)],
      ).get(),
    );
  }

  /// Empties the index and fills it from every subscribed podcast.
  Future<void> rebuildEpisodeIndex() async {
    await customStatement('DELETE FROM episode_search');
    await _insert(await customSelect(_select).get());
  }

  Future<void> _insert(
    List<QueryRow> episodes, [
    Map<String, String>? notes,
  ]) async {
    if (episodes.isEmpty) return;
    await batch((b) {
      for (final e in episodes) {
        b.customStatement(
          'INSERT INTO episode_search (feed_url, guid, title, notes) '
          'VALUES (?, ?, ?, ?)',
          [
            e.read<String>('feed_url'),
            e.read<String>('guid'),
            e.read<String>('title'),
            _notes(e.readNullable<String>('description') ?? '', notes),
          ],
        );
      }
    });
  }
}

String _notes(String description, Map<String, String>? prepared) =>
    prepared?[description] ?? plainTextFromHtml(description);
