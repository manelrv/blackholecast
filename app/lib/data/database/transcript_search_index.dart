import 'package:drift/drift.dart';

import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/transcript.dart';
import '../../domain/transcript_index.dart';
import 'app_database.dart';

/// Keeps `transcript_search` (the FTS5 index of `transcript_search.drift`)
/// in step with the episodes. The lines come from transcripts the app already
/// holds; the rows of an episode are written together ([replaceTranscriptLines])
/// and go with it:
///
/// - a podcast that is unsubscribed (locally or from another device) loses
///   all its rows ([unindexTranscripts], called by `unindexEpisodes`);
/// - an episode a refresh no longer stores loses its rows
///   ([pruneTranscripts], called by `reindexEpisodes`);
/// - deleting a download does **not** remove rows: the text stays known, so
///   it stays searchable until the podcast or the episode goes.
///
/// Like `EpisodeSearchIndex`, these only run statements except
/// [replaceTranscriptLines], which opens its own transaction (it is called
/// from the transcript service, not from inside another write).
extension TranscriptSearchIndex on DatabaseConnectionUser {
  /// Forgets every transcript row of [feedUrl].
  Future<void> unindexTranscripts(String feedUrl) => customStatement(
    'DELETE FROM transcript_search WHERE feed_url = ?',
    [feedUrl],
  );

  /// Forgets the rows of [feedUrl] whose episode is no longer stored, or all
  /// of them when the podcast is not subscribed.
  Future<void> pruneTranscripts(String feedUrl) => customStatement(
    'DELETE FROM transcript_search WHERE feed_url = ?1 AND ('
    'guid NOT IN (SELECT guid FROM episodes WHERE feed_url = ?1) OR NOT EXISTS '
    '(SELECT 1 FROM podcasts WHERE feed_url = ?1 AND removed = 0))',
    [feedUrl],
  );

  /// Replaces the rows of one episode with [lines], in one transaction: the
  /// old rows are removed even when nothing is inserted. Nothing is inserted
  /// unless the episode is stored and its podcast subscribed (an unsubscribed
  /// podcast is never indexed).
  Future<void> replaceTranscriptLines(
    String feedUrl,
    String guid,
    List<TranscriptLine> lines,
  ) => transaction(() async {
    await customStatement(
      'DELETE FROM transcript_search WHERE feed_url = ? AND guid = ?',
      [feedUrl, guid],
    );
    if (lines.isEmpty) return;
    final eligible = await customSelect(
      'SELECT 1 FROM episodes e JOIN podcasts p ON p.feed_url = e.feed_url '
      'WHERE p.removed = 0 AND e.feed_url = ? AND e.guid = ?',
      variables: [Variable.withString(feedUrl), Variable.withString(guid)],
    ).get();
    if (eligible.isEmpty) return;
    await batch((b) {
      for (final line in lines) {
        b.customStatement(
          'INSERT INTO transcript_search (feed_url, guid, start_ms, text) '
          'VALUES (?, ?, ?, ?)',
          [feedUrl, guid, line.start?.inMilliseconds, line.text],
        );
      }
    });
  });
}

/// [TranscriptIndex] over the device database.
class DriftTranscriptIndex implements TranscriptIndex {
  DriftTranscriptIndex(this._db);

  final AppDatabase _db;

  @override
  Future<void> replace(Uri feedUrl, String guid, Transcript transcript) =>
      _db.replaceTranscriptLines(
        normalizeFeedUrl(feedUrl).toString(),
        guid,
        transcriptLines(transcript),
      );

  @override
  Future<bool> has(Uri feedUrl, String guid) async {
    final rows = await _db
        .customSelect(
          'SELECT 1 FROM transcript_search WHERE feed_url = ? AND guid = ? '
          'LIMIT 1',
          variables: [
            Variable.withString(normalizeFeedUrl(feedUrl).toString()),
            Variable.withString(guid),
          ],
        )
        .get();
    return rows.isNotEmpty;
  }
}
