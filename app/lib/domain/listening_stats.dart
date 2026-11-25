/// Listening statistics (product spec S2, S3): time listened, top podcasts,
/// episodes finished and time saved, across all devices of the account.
///
/// Pure Dart: the drift implementation lives in `data/database/`.
library;

/// The local calendar day of [local] as `YYYY-MM-DD`, the key of a counter.
String statsDay(DateTime local) {
  final d = local.toLocal();
  return '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
}

/// The local date (midnight) of a [statsDay] key; null when it is not one.
DateTime? parseStatsDay(String day) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(day);
  if (m == null) return null;
  final y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
  final date = DateTime(y, mo, d);
  return date.year == y && date.month == mo && date.day == d ? date : null;
}

/// Time to add to the counters of one local [day] and podcast of this
/// device. All four only grow.
class StatsIncrement {
  const StatsIncrement({
    required this.day,
    required this.feedUrl,
    this.listened = Duration.zero,
    this.speedSaved = Duration.zero,
    this.skipSaved = Duration.zero,
    this.trimSaved = Duration.zero,
  });

  /// `YYYY-MM-DD`, see [statsDay].
  final String day;
  final Uri feedUrl;

  /// Wall-clock time of actual playback.
  final Duration listened;

  /// Time saved by playing faster than 1x.
  final Duration speedSaved;

  /// Time passed over by the per-podcast intro and outro skip.
  final Duration skipSaved;

  /// Source time that silence trimming removed.
  final Duration trimSaved;
}

/// The time frame of a query: local calendar days from [from] (inclusive) to
/// [to] (exclusive), either null for no bound ("all time"). Both are dates in
/// local time (only year, month and day count).
class StatsRange {
  const StatsRange({this.from, this.to});

  /// Everything.
  static const all = StatsRange();

  final DateTime? from;
  final DateTime? to;
}

/// How [ListeningStats.buckets] group the days.
enum StatsBucket { day, month, year }

/// Time listened and saved.
class StatsTotals {
  const StatsTotals({
    this.listened = Duration.zero,
    this.speedSaved = Duration.zero,
    this.skipSaved = Duration.zero,
    this.trimSaved = Duration.zero,
  });

  final Duration listened;
  final Duration speedSaved;
  final Duration skipSaved;

  /// Time silence trimming removed (source time).
  final Duration trimSaved;

  /// Time saved by speed, skipping and trimming together.
  Duration get saved => speedSaved + skipSaved + trimSaved;

  StatsTotals operator +(StatsTotals other) => StatsTotals(
    listened: listened + other.listened,
    speedSaved: speedSaved + other.speedSaved,
    skipSaved: skipSaved + other.skipSaved,
    trimSaved: trimSaved + other.trimSaved,
  );
}

/// The totals of one bar of the chart.
class StatsBucketTotals extends StatsTotals {
  const StatsBucketTotals({
    required this.start,
    super.listened,
    super.speedSaved,
    super.skipSaved,
    super.trimSaved,
  });

  /// Local date (midnight) of the day, of the first of the month or of
  /// January 1st, by [StatsBucket].
  final DateTime start;
}

/// The totals of one podcast.
class PodcastStats extends StatsTotals {
  const PodcastStats({
    required this.feedUrl,
    required this.title,
    this.imageUrl,
    super.listened,
    super.speedSaved,
    super.skipSaved,
    super.trimSaved,
  });

  /// Normalized feed URL.
  final Uri feedUrl;

  /// From the subscription, else the history snapshot, else the feed URL's
  /// host.
  final String title;
  final Uri? imageUrl;
}

/// The statistics of one [StatsRange], summed over every device.
class ListeningStats {
  const ListeningStats({
    this.total = const StatsTotals(),
    this.buckets = const [],
    this.podcasts = const [],
    this.episodesFinished = 0,
  });

  final StatsTotals total;

  /// By time, oldest first. With a bounded range every bucket of the range is
  /// present (zeros included); with an open end only the buckets that hold
  /// time.
  final List<StatsBucketTotals> buckets;

  /// Most listened first (then by title); only podcasts with time listened or
  /// saved.
  final List<PodcastStats> podcasts;

  /// Episodes whose played mark falls in the range (local time).
  final int episodesFinished;

  /// True when nothing was listened to, saved or finished in the range.
  bool get isEmpty =>
      total.listened == Duration.zero &&
      total.saved == Duration.zero &&
      podcasts.isEmpty &&
      episodesFinished == 0;
}

/// The listening counters of this installation, merged with the other
/// devices of the account by sync.
///
/// A device only ever writes its own counters ([add]); the other devices'
/// counters arrive by sync and are only read.
abstract interface class ListeningStatsRepository {
  /// Adds [increments] to this device's counters (one transaction, one stamp,
  /// queued for sync). Throws when the write fails; nothing is applied then.
  Future<void> add(Iterable<StatsIncrement> increments);

  /// The statistics of [range] with the chart grouped by [bucket]; emits on
  /// listen and after every change (also from sync).
  Stream<ListeningStats> watch(
    StatsRange range, {
    StatsBucket bucket = StatsBucket.day,
  });
}

/// The local calendar week [back] weeks before the one containing [today]:
/// its first day (inclusive) and the first day after it (exclusive).
/// [firstWeekday] is the first day of the week with Sunday as 0, like
/// `MaterialLocalizations.firstDayOfWeekIndex`.
(DateTime, DateTime) statsWeekBounds(
  DateTime today,
  int firstWeekday, {
  int back = 0,
}) {
  final offset = (today.weekday % 7 - firstWeekday + 7) % 7;
  // Calendar arithmetic, not 24 hours: a day can be 23 or 25 hours long.
  final start = DateTime(
    today.year,
    today.month,
    today.day - offset - 7 * back,
  );
  return (start, DateTime(start.year, start.month, start.day + 7));
}
