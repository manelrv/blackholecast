import 'dart:convert';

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
  /// queue any more and are in neither list. [syncable] says whether an
  /// entry can be sent at all.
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
      if (removedFeeds.contains(row.feedUrl)) continue;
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
}
