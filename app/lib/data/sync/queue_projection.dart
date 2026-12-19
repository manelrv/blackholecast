import 'dart:convert';
import 'dart:math' show min;

import '../../domain/local_files.dart' show isLocalFeedUrl;
import '../database/app_database.dart';

/// What of the local queue goes to the server and what stays on the device
/// (D15), decided in one place for building a request, applying a remote
/// queue and the "part of your queue stays here" notice.
class QueueProjection {
  const QueueProjection({required this.sent, required this.retained});

  /// The first entries that can sync, in order, within the server's limits
  /// (500 entries, about 600 KB of JSON).
  final List<QueueItemRow> sent;

  /// Entries that stay local: ones the server would refuse (feed URL or GUID
  /// over its limits, not http) and everything after the point where the
  /// count or byte limit was reached. A remote queue never deletes them.
  final List<QueueItemRow> retained;

  static const maxEntries = 500;
  static const maxBytes = 600 * 1024;

  /// Projects [rows] (in position order). Rows of [removedFeeds] belong to no
  /// queue any more and are in neither list, and neither are the entries of
  /// My files (S4 of I42): they are not "kept because they cannot sync", they
  /// are the device's own and [placeLocalEntries] keeps them in place.
  /// [syncable] says whether an entry can be sent at all.
  static QueueProjection of(
    List<QueueItemRow> rows, {
    required Set<String> removedFeeds,
    required bool Function(String feedUrl, String guid) syncable,
  }) {
    final sent = <QueueItemRow>[];
    final retained = <QueueItemRow>[];
    var bytes = 0;
    var full = false;
    for (final row in rows) {
      if (removedFeeds.contains(row.feedUrl) || isLocalFeedUrl(row.feedUrl)) {
        continue;
      }
      if (!syncable(row.feedUrl, row.guid)) {
        retained.add(row);
        continue;
      }
      if (full) {
        retained.add(row);
        continue;
      }
      // The entry as it goes out, plus the comma between entries.
      final size =
          utf8
              .encode(jsonEncode({'feed_url': row.feedUrl, 'guid': row.guid}))
              .length +
          1;
      if (sent.length >= maxEntries || bytes + size > maxBytes) {
        full = true;
        retained.add(row);
        continue;
      }
      bytes += size;
      sent.add(row);
    }
    return QueueProjection(sent: sent, retained: retained);
  }

  /// The queue after a remote one replaced it: [merged] is the new order of
  /// the entries that sync (the remote ones, then the retained ones) and
  /// [before] the whole local queue in its old order. Every entry of My files
  /// in [before] goes back, never dropped. A *run* is the files that were
  /// consecutive in [before]; its *anchor* is the entry that synced just
  /// before it (none when the run led the queue).
  ///
  /// 1. A run whose anchor is still in [merged] goes right after it, in its
  ///    old order, so `anchor → run` survives whole.
  /// 2. A run with no surviving anchor goes at its old index (clamped to the
  ///    end), after step 1 and in the old order of the runs. That position is
  ///    moved forward past any file already there, so a fallback never lands
  ///    inside or in front of another run.
  static List<(String feedUrl, String guid)> placeLocalEntries(
    List<QueueItemRow> before,
    List<(String, String)> merged,
  ) {
    final runs = <_LocalRun>[];
    for (final (i, row) in before.indexed) {
      if (!isLocalFeedUrl(row.feedUrl)) continue;
      final key = (row.feedUrl, row.guid);
      if (i > 0 && isLocalFeedUrl(before[i - 1].feedUrl)) {
        runs.last.keys.add(key);
        continue;
      }
      final previous = i == 0 ? null : before[i - 1];
      runs.add(
        _LocalRun(
          i,
          previous == null ? null : (previous.feedUrl, previous.guid),
          [key],
        ),
      );
    }
    final result = [...merged];
    final fallbacks = <_LocalRun>[];
    for (final run in runs) {
      final anchor = run.anchor;
      final at = anchor == null ? -1 : result.indexOf(anchor);
      if (at < 0) {
        fallbacks.add(run);
      } else {
        result.insertAll(at + 1, run.keys);
      }
    }
    for (final run in fallbacks) {
      var at = min(run.start, result.length);
      while (at < result.length && isLocalFeedUrl(result[at].$1)) {
        at++;
      }
      result.insertAll(at, run.keys);
    }
    return result;
  }
}

/// Files of My files that were consecutive in the old queue ([start] is the
/// index of the first), the entry that synced before them ([anchor]) and their
/// keys.
class _LocalRun {
  _LocalRun(this.start, this.anchor, this.keys);

  final int start;
  final (String, String)? anchor;
  final List<(String, String)> keys;
}
