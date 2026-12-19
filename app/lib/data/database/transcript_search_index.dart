import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../domain/local_files.dart' show isLocalFeedUrl;
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../domain/transcript.dart';
import '../../domain/transcript_index.dart';
import 'app_database.dart';

/// Keeps the transcript tables of `transcript_search.drift` (`transcript_lines`,
/// its FTS5 index `transcript_search`, and `transcript_indexed`) in step with
/// the episodes. The lines come from transcripts the app already holds; the
/// rows of an episode are written together ([replaceTranscriptLines]) and go
/// with it:
///
/// - a podcast that is unsubscribed (locally or from another device) loses
///   all its rows ([unindexTranscripts], called by `unindexEpisodes`);
/// - an episode a refresh no longer stores loses its rows, and what was
///   refused is forgotten so it is tried again ([pruneTranscripts], called by
///   `reindexEpisodes`; one index lookup for a feed with no transcript rows);
/// - deleting a download removes the rows that came from it and that the
///   listener never opened in the transcript sheet
///   ([unindexDownloadedTranscript], called wherever a download row goes);
///   the rows of a transcript they opened stay, the text is known to them
///   (the source rule, see `TranscriptSource`);
/// - the rows of a transcript generated on the device (source `generated`)
///   are not tied to a download: deleting a download leaves them, only
///   [unindexGeneratedTranscript] (deleting that transcript) or an
///   unsubscribe removes them.
///
/// Every statement here is a lookup on `transcript_indexed`'s primary key or
/// on `transcript_lines_episode` (see [transcriptHotStatements]); the FTS5
/// table is only ever searched (`MATCH`) or written by the triggers, never
/// filtered by anything else. Like `EpisodeSearchIndex`, these only run
/// statements except [replaceTranscriptLines], which opens its own
/// transaction (it is called from the transcript service, not from inside
/// another write).
extension TranscriptSearchIndex on DatabaseConnectionUser {
  /// Forgets every transcript row of [feedUrl].
  Future<void> unindexTranscripts(String feedUrl) async {
    await customStatement('DELETE FROM transcript_lines WHERE feed_url = ?1', [
      feedUrl,
    ]);
    await customStatement(
      'DELETE FROM transcript_indexed WHERE feed_url = ?1',
      [feedUrl],
    );
  }

  /// Forgets the rows of [feedUrl] whose episode is no longer stored and the
  /// refused entries, or all of them when the podcast is not subscribed.
  /// A feed that has no transcript rows costs one lookup.
  Future<void> pruneTranscripts(String feedUrl) async {
    final any = await customSelect(
      'SELECT 1 FROM transcript_indexed WHERE feed_url = ?1 LIMIT 1',
      variables: [Variable.withString(feedUrl)],
    ).get();
    if (any.isEmpty) return;
    final subscribed = await customSelect(
      'SELECT 1 FROM podcasts WHERE feed_url = ?1 AND removed = 0',
      variables: [Variable.withString(feedUrl)],
    ).get();
    if (subscribed.isEmpty) return unindexTranscripts(feedUrl);
    await customStatement(_pruneLines, [feedUrl]);
    await customStatement(_pruneEntries, [feedUrl]);
  }

  /// Forgets the rows of one episode whose transcript came from its download
  /// and was never opened in the sheet; rows of an opened one stay.
  ///
  /// The lines and the entry go in one transaction (inside an outer one it is
  /// a savepoint): a failure on the second statement never leaves an entry
  /// with the old stamp and no lines, which a re-download of the same file
  /// would take for indexed.
  Future<void> unindexDownloadedTranscript(String feedUrl, String guid) =>
      transaction(() async {
        await customStatement(_downloadLines, [feedUrl, guid]);
        await customStatement(_downloadEntry, [feedUrl, guid]);
      });

  /// Replaces the rows of one episode with [lines], in one transaction: the
  /// old rows are removed even when nothing is inserted. Lines are inserted
  /// only when the episode is stored and its podcast subscribed; otherwise the
  /// episode is recorded as [TranscriptSource.refused] with no lines, and a
  /// file with no lines is recorded with line count 0 (both are the negative
  /// cache: the caller sees the entry with the same [stamp] and does not read
  /// the file again).
  /// Removes the lines and the entry of an episode whose rows are a generated
  /// transcript's (source `generated`); other sources stay.
  Future<void> unindexGeneratedTranscript(String feedUrl, String guid) =>
      transaction(() async {
        await customStatement(_generatedLines, [feedUrl, guid]);
        await customStatement(_generatedEntry, [feedUrl, guid]);
      });

  Future<void> replaceTranscriptLines(
    String feedUrl,
    String guid,
    List<TranscriptLine> lines, {
    TranscriptSource source = TranscriptSource.opened,
    String stamp = '',
  }) => transaction(() async {
    // A download-sourced write checks, in this transaction, that the download
    // still exists: indexing may have read the saved file before the download
    // was deleted, and must not bring its never-opened lines back (nor drop
    // lines the user opened).
    if (source == TranscriptSource.download) {
      final downloaded = await customSelect(
        'SELECT 1 FROM downloads WHERE feed_url = ? AND guid = ?',
        variables: [Variable.withString(feedUrl), Variable.withString(guid)],
      ).get();
      if (downloaded.isEmpty) return;
    }
    // A file of My files that was deleted since the lines were read: this
    // check shares the transaction of `LocalFileLibrary.delete`, so the
    // deletion either comes after this write (and removes its rows) or before
    // it (and nothing is written for a file that is gone).
    if (isLocalFeedUrl(feedUrl)) {
      final stored = await customSelect(
        'SELECT 1 FROM local_files WHERE id = ?',
        variables: [Variable.withString(guid)],
      ).get();
      if (stored.isEmpty) return;
    }
    await customStatement(_episodeLines, [feedUrl, guid]);
    await customStatement(_episodeEntry, [feedUrl, guid]);
    Future<void> record(TranscriptSource source, int count) => customStatement(
      'INSERT INTO transcript_indexed '
      '(feed_url, guid, source, line_count, file_stamp) VALUES (?, ?, ?, ?, ?)',
      [feedUrl, guid, source.name, count, stamp],
    );
    // A file of My files is eligible while its row is stored (checked above);
    // an episode while it is stored under a subscribed podcast.
    final eligible =
        isLocalFeedUrl(feedUrl) ||
        (await customSelect(
          'SELECT 1 FROM episodes e JOIN podcasts p ON p.feed_url = e.feed_url '
          'WHERE p.removed = 0 AND e.feed_url = ? AND e.guid = ?',
          variables: [Variable.withString(feedUrl), Variable.withString(guid)],
        ).get()).isNotEmpty;
    if (!eligible) return record(TranscriptSource.refused, 0);
    if (lines.isEmpty) return record(source, 0);
    await batch((b) {
      for (final line in lines) {
        b.customStatement(
          'INSERT INTO transcript_lines (feed_url, guid, start_ms, text) '
          'VALUES (?, ?, ?, ?)',
          [feedUrl, guid, line.start?.inMilliseconds, line.text],
        );
      }
    });
    await record(source, lines.length);
  });

  /// What is recorded of one episode, null when it was never looked at.
  Future<TranscriptIndexEntry?> transcriptEntry(
    String feedUrl,
    String guid,
  ) async {
    final rows = await customSelect(
      _entry,
      variables: [Variable.withString(feedUrl), Variable.withString(guid)],
    ).get();
    if (rows.isEmpty) return null;
    final r = rows.single;
    final source = r.read<String>('source');
    return TranscriptIndexEntry(
      TranscriptSource.values.firstWhere(
        (s) => s.name == source,
        orElse: () => TranscriptSource.refused,
      ),
      r.read<int>('line_count'),
      r.read<String>('file_stamp'),
    );
  }

  /// The listener opened the transcript of the rows: a download's rows become
  /// theirs ([TranscriptSource.opened]).
  Future<void> markTranscriptOpened(String feedUrl, String guid) =>
      customStatement(_markOpened, [feedUrl, guid]);
}

const _entry =
    'SELECT source, line_count, file_stamp FROM transcript_indexed '
    'WHERE feed_url = ?1 AND guid = ?2';
const _episodeLines =
    'DELETE FROM transcript_lines WHERE feed_url = ?1 AND guid = ?2';
const _episodeEntry =
    'DELETE FROM transcript_indexed WHERE feed_url = ?1 AND guid = ?2';
const _pruneLines =
    'DELETE FROM transcript_lines WHERE feed_url = ?1 AND '
    'guid NOT IN (SELECT guid FROM episodes WHERE feed_url = ?1)';
const _pruneEntries =
    "DELETE FROM transcript_indexed WHERE feed_url = ?1 AND "
    "(source = 'refused' OR "
    "guid NOT IN (SELECT guid FROM episodes WHERE feed_url = ?1))";
const _downloadLines =
    'DELETE FROM transcript_lines WHERE feed_url = ?1 AND guid = ?2 AND '
    'EXISTS (SELECT 1 FROM transcript_indexed i WHERE i.feed_url = ?1 AND '
    "i.guid = ?2 AND i.source = 'download')";
const _downloadEntry =
    'DELETE FROM transcript_indexed WHERE feed_url = ?1 AND guid = ?2 AND '
    "source = 'download'";
const _generatedLines =
    'DELETE FROM transcript_lines WHERE feed_url = ?1 AND guid = ?2 AND '
    'EXISTS (SELECT 1 FROM transcript_indexed i WHERE i.feed_url = ?1 AND '
    "i.guid = ?2 AND i.source = 'generated')";
const _generatedEntry =
    'DELETE FROM transcript_indexed WHERE feed_url = ?1 AND guid = ?2 AND '
    "source = 'generated'";
const _markOpened =
    "UPDATE transcript_indexed SET source = 'opened' WHERE feed_url = ?1 AND "
    "guid = ?2 AND source = 'download'";

/// The statements that run per episode or per refresh, for the test that
/// checks each one is an index lookup (`EXPLAIN QUERY PLAN` shows no scan of
/// the transcript tables). `?1` is the feed URL, `?2` the GUID.
@visibleForTesting
const transcriptHotStatements = [
  _entry,
  _episodeLines,
  _episodeEntry,
  _pruneLines,
  _pruneEntries,
  _downloadLines,
  _downloadEntry,
  _generatedLines,
  _generatedEntry,
  _markOpened,
  'SELECT 1 FROM transcript_indexed WHERE feed_url = ?1 LIMIT 1',
  'DELETE FROM transcript_lines WHERE feed_url = ?1',
  'DELETE FROM transcript_indexed WHERE feed_url = ?1',
];

/// [TranscriptIndex] over the device database.
class DriftTranscriptIndex implements TranscriptIndex {
  DriftTranscriptIndex(this._db);

  final AppDatabase _db;

  static String _key(Uri feedUrl) => normalizeFeedUrl(feedUrl).toString();

  @override
  Future<void> replace(
    Uri feedUrl,
    String guid,
    Transcript transcript, {
    TranscriptSource source = TranscriptSource.opened,
    String stamp = '',
  }) => _db.replaceTranscriptLines(
    _key(feedUrl),
    guid,
    transcriptLines(transcript),
    source: source,
    stamp: stamp,
  );

  @override
  Future<TranscriptIndexEntry?> entry(Uri feedUrl, String guid) =>
      _db.transcriptEntry(_key(feedUrl), guid);

  @override
  Future<void> removeGenerated(Uri feedUrl, String guid) =>
      _db.unindexGeneratedTranscript(_key(feedUrl), guid);

  @override
  Future<void> markOpened(Uri feedUrl, String guid) =>
      _db.markTranscriptOpened(_key(feedUrl), guid);
}
