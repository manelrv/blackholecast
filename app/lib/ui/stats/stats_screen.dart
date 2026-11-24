import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/listening_stats.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../player/mini_player.dart';
import '../widgets/cover_image.dart';

/// How many podcasts the top list shows.
const statsTopPodcastCount = 10;

enum _Period { week, month, year, all }

/// A duration as "3 h 25 min", or "25 min" under an hour (localized).
String formatStatsDuration(AppLocalizations l10n, Duration d) {
  final hours = d.inHours;
  final minutes = d.inMinutes % 60;
  return hours == 0
      ? l10n.statsDurationM(minutes)
      : l10n.statsDurationHm(hours, minutes);
}

/// The listening statistics (S23): time listened with a bar chart, time
/// saved, episodes finished and the top podcasts of a week, month, year or
/// all time. The arrows move to earlier periods, never past the current one.
class StatsScreen extends ConsumerStatefulWidget {
  const StatsScreen({super.key, this.clock = DateTime.now});

  /// The current time, for the current period.
  final DateTime Function() clock;

  @override
  ConsumerState<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends ConsumerState<StatsScreen> {
  var _period = _Period.week;

  /// How many periods before the current one is shown.
  var _back = 0;

  /// The local days of the shown period: [from] inclusive, [to] exclusive;
  /// null for all time.
  (DateTime, DateTime)? _bounds(DateTime today, int firstWeekday) {
    switch (_period) {
      case _Period.week:
        // Sunday is 0 here, like MaterialLocalizations.firstDayOfWeekIndex.
        final offset = (today.weekday % 7 - firstWeekday + 7) % 7;
        final from = DateTime(today.year, today.month, today.day - offset);
        final start = DateTime(from.year, from.month, from.day - 7 * _back);
        return (start, DateTime(start.year, start.month, start.day + 7));
      case _Period.month:
        return (
          DateTime(today.year, today.month - _back),
          DateTime(today.year, today.month - _back + 1),
        );
      case _Period.year:
        return (DateTime(today.year - _back), DateTime(today.year - _back + 1));
      case _Period.all:
        return null;
    }
  }

  StatsBucket get _bucket => switch (_period) {
    _Period.week || _Period.month => StatsBucket.day,
    _Period.year => StatsBucket.month,
    _Period.all => StatsBucket.year,
  };

  String _title(AppLocalizations l10n, String locale, (DateTime, DateTime)? b) {
    if (b == null) return l10n.statsAllTime;
    final (from, to) = b;
    switch (_period) {
      case _Period.week:
        final last = DateTime(to.year, to.month, to.day - 1);
        final end = DateFormat.yMMMd(locale).format(last);
        final start = from.year == last.year
            ? DateFormat.MMMd(locale).format(from)
            : DateFormat.yMMMd(locale).format(from);
        return '$start – $end';
      case _Period.month:
        return DateFormat.yMMMM(locale).format(from);
      case _Period.year:
      case _Period.all:
        return DateFormat.y(locale).format(from);
    }
  }

  void _select(_Period p) => setState(() {
    _period = p;
    _back = 0;
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final firstWeekday = MaterialLocalizations.of(context).firstDayOfWeekIndex;
    final now = widget.clock().toLocal();
    final bounds = _bounds(
      DateTime(now.year, now.month, now.day),
      firstWeekday,
    );
    final stats = ref.watch(
      listeningStatsProvider((bounds?.$1, bounds?.$2, _bucket)),
    );
    final value = stats.value;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.statsTitle)),
      bottomNavigationBar: const MiniPlayer(),
      // A few dozen rows at most: a column, so every part is built.
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<_Period>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: _Period.week, label: Text(l10n.statsWeek)),
                ButtonSegment(
                  value: _Period.month,
                  label: Text(l10n.statsMonth),
                ),
                ButtonSegment(value: _Period.year, label: Text(l10n.statsYear)),
                ButtonSegment(
                  value: _Period.all,
                  label: Text(l10n.statsAllTime),
                ),
              ],
              selected: {_period},
              onSelectionChanged: (s) => _select(s.first),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                if (bounds != null)
                  IconButton(
                    tooltip: l10n.statsPrevious,
                    icon: const Icon(Icons.chevron_left),
                    onPressed: () => setState(() => _back++),
                  ),
                Expanded(
                  child: Text(
                    _title(l10n, locale, bounds),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (bounds != null)
                  IconButton(
                    tooltip: l10n.statsNext,
                    icon: const Icon(Icons.chevron_right),
                    onPressed: _back == 0
                        ? null
                        : () => setState(() => _back--),
                  ),
              ],
            ),
            if (value != null)
              if (value.isEmpty)
                const _EmptyStats()
              else
                ..._content(context, l10n, locale, value),
          ],
        ),
      ),
    );
  }

  List<Widget> _content(
    BuildContext context,
    AppLocalizations l10n,
    String locale,
    ListeningStats stats,
  ) {
    final theme = Theme.of(context);
    return [
      const SizedBox(height: 8),
      Text(
        l10n.statsListened,
        style: theme.textTheme.labelLarge,
        textAlign: TextAlign.center,
      ),
      Text(
        formatStatsDuration(l10n, stats.total.listened),
        style: theme.textTheme.displaySmall,
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: 16),
      _BarChart(
        buckets: stats.buckets,
        period: _period,
        locale: locale,
        l10n: l10n,
      ),
      const SizedBox(height: 16),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.statsSavedTitle, style: theme.textTheme.titleSmall),
              Text(
                formatStatsDuration(l10n, stats.total.saved),
                style: theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: 4),
              Text(
                l10n.statsSavedSpeed(
                  formatStatsDuration(l10n, stats.total.speedSaved),
                ),
              ),
              Text(
                l10n.statsSavedSkips(
                  formatStatsDuration(l10n, stats.total.skipSaved),
                ),
              ),
            ],
          ),
        ),
      ),
      Card(
        child: ListTile(
          leading: const Icon(Icons.check_circle_outline),
          title: Text(l10n.statsEpisodesFinished(stats.episodesFinished)),
        ),
      ),
      if (stats.podcasts.isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(0, 16, 0, 4),
          child: Text(
            l10n.statsTopPodcasts,
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
        ),
        for (final p in stats.podcasts.take(statsTopPodcastCount))
          ListTile(
            key: ValueKey('stats-podcast-${p.feedUrl}'),
            contentPadding: EdgeInsets.zero,
            leading: CoverImage(url: p.imageUrl, size: 48),
            title: Text(p.title, maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: Text(formatStatsDuration(l10n, p.listened)),
          ),
      ],
    ];
  }
}

class _EmptyStats extends StatelessWidget {
  const _EmptyStats();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 8),
      child: Column(
        children: [
          const Icon(Icons.bar_chart, size: 48),
          const SizedBox(height: 16),
          Text(
            l10n.statsEmpty,
            style: Theme.of(context).textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(l10n.statsEmptyHint, textAlign: TextAlign.center),
        ],
      ),
    );
  }
}

/// The bars of the period: a day per bar for a week or month, a month per
/// bar for a year and a year per bar for all time, scaled to the biggest.
class _BarChart extends StatelessWidget {
  const _BarChart({
    required this.buckets,
    required this.period,
    required this.locale,
    required this.l10n,
  });

  final List<StatsBucketTotals> buckets;
  final _Period period;
  final String locale;
  final AppLocalizations l10n;

  static const _height = 160.0;

  String _label(DateTime d) => switch (period) {
    _Period.week => DateFormat.E(locale).format(d),
    // 31 labels do not fit: the 1st and every fifth day.
    _Period.month => d.day == 1 || d.day % 5 == 0 ? '${d.day}' : '',
    _Period.year => DateFormat.MMM(locale).format(d),
    _Period.all => DateFormat.y(locale).format(d),
  };

  String _description(DateTime d) => switch (period) {
    _Period.week || _Period.month => DateFormat.MMMEd(locale).format(d),
    _Period.year => DateFormat.yMMMM(locale).format(d),
    _Period.all => DateFormat.y(locale).format(d),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    var most = Duration.zero;
    for (final b in buckets) {
      if (b.listened > most) most = b.listened;
    }
    return SizedBox(
      height: _height + 24,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < buckets.length; i++)
            Expanded(
              child: StatsBar(
                key: ValueKey('stats-bar-$i'),
                fraction: most == Duration.zero
                    ? 0
                    : buckets[i].listened.inMicroseconds / most.inMicroseconds,
                label: _label(buckets[i].start),
                description:
                    '${_description(buckets[i].start)}, '
                    '${formatStatsDuration(l10n, buckets[i].listened)}',
                color: theme.colorScheme.primary,
                labelStyle: theme.textTheme.labelSmall,
              ),
            ),
        ],
      ),
    );
  }
}

/// One bar of the chart: filled to [fraction] (0 to 1) of the height, with
/// its short [label] underneath.
class StatsBar extends StatelessWidget {
  const StatsBar({
    super.key,
    required this.fraction,
    required this.label,
    required this.description,
    required this.color,
    this.labelStyle,
  });

  final double fraction;
  final String label;

  /// What a screen reader says: the bucket and its time.
  final String description;
  final Color color;
  final TextStyle? labelStyle;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: description,
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1),
          child: Column(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: FractionallySizedBox(
                    heightFactor: fraction.clamp(0.0, 1.0),
                    widthFactor: 1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(3),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              SizedBox(
                height: 24,
                child: Center(
                  child: Text(
                    label,
                    style: labelStyle,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.visible,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
