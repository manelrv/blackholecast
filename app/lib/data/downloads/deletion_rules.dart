/// The pure rules behind automatic deletions (S11, S12): given what the
/// manager read in its transaction, who goes.
library;

/// The automatic downloads beyond [limit], oldest first.
///
/// [autoDownloads] are (GUID, requested at) of the automatic downloads of one
/// podcast in any state; [published] has the published date of the episodes
/// that are stored (a download whose episode row is gone is ordered by its
/// request time). Newest first, ties by GUID; those after the first [limit]
/// are the excess.
List<String> keepLimitExcess({
  required Iterable<(String, DateTime)> autoDownloads,
  required Map<String, DateTime?> published,
  required int limit,
}) {
  final all = autoDownloads.toList();
  if (all.length <= limit) return const [];
  DateTime dateOf((String, DateTime) d) =>
      published[d.$1]?.toUtc() ?? d.$2.toUtc();
  all.sort((a, b) {
    final byDate = dateOf(b).compareTo(dateOf(a));
    return byDate != 0 ? byDate : a.$1.compareTo(b.$1);
  });
  return [for (final d in all.skip(limit).toList().reversed) d.$1];
}
