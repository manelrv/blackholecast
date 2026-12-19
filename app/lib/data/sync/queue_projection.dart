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
  /// [before] the whole local queue in its old order. Each entry of My files in
  /// [before] goes back, never dropped: right after the entry before it when
  /// that one is still there (so a run of local entries stays together), else
  /// at the place it had (its old index, or the end when the queue is now
  /// shorter).
  static List<(String feedUrl, String guid)> placeLocalEntries(
    List<QueueItemRow> before,
    List<(String, String)> merged,
  ) {
    final result = [...merged];
    for (final (i, row) in before.indexed) {
      if (!isLocalFeedUrl(row.feedUrl)) continue;
      var at = min(i, result.length);
      if (i > 0) {
        final previous = before[i - 1];
        final after = result.indexOf((previous.feedUrl, previous.guid));
        if (after >= 0) at = after + 1;
      }
      result.insert(at, (row.feedUrl, row.guid));
    }
    return result;
  }
}
