import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/listening_stats.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/cover_image.dart';
import '../widgets/episode_parts.dart' show episodeLength;
import '../widgets/hairline_rule.dart';

/// How many podcasts the top list shows.
const statsTopPodcastCount = 10;

enum _Period { week, month, year, all }

/// A duration as "12 h 40 min", "2 h", "25 min" (localized, the shared ICU
/// formatter of the library); "0 min" for none, "< 1 min" under a minute.
String formatStatsDuration(AppLocalizations l10n, Duration d) =>
    d <= Duration.zero ? l10n.statsDurationM(0) : episodeLength(l10n, d);

/// The listening statistics (S23, S8): time listened as a large number with a
/// bar chart (the current day, month or year in the text colour, the others
/// muted), time saved and episodes finished as tiles, and the top podcasts
/// with share bars, for a week, month, year or all time. The arrows move to
/// earlier periods, never past the current one. No amber.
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
        return statsWeekBounds(today, firstWeekday, back: _back);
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

  Widget _header(BuildContext context, AppLocalizations l10n) {
    final canPop = Navigator.of(context).canPop();
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        canPop ? BhcSpacing.sm : BhcSpacing.edge,
        BhcSpacing.md,
        BhcSpacing.edge,
        BhcSpacing.md,
      ),
      child: Row(
        children: [
          if (canPop) const BackButton(),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                l10n.statsTitle,
                key: const ValueKey('stats-title'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.displayMedium
                    ?.copyWith(fontSize: 30),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final firstWeekday = MaterialLocalizations.of(context).firstDayOfWeekIndex;
    final now = widget.clock().toLocal();
    final today = DateTime(now.year, now.month, now.day);
    final bounds = _bounds(today, firstWeekday);
    final stats = ref.watch(
      listeningStatsProvider((bounds?.$1, bounds?.$2, _bucket)),
    );
    final value = stats.value;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        // A few dozen rows at most: a column, so every part is built.
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: BhcSpacing.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(context, l10n),
              _PeriodTabs(
                tabs: [
                  (_Period.week, l10n.statsWeek),
                  (_Period.month, l10n.statsMonth),
                  (_Period.year, l10n.statsYear),
                  (_Period.all, l10n.statsAllTime),
                ],
                selected: _period,
                onSelected: _select,
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.sm),
                child: Row(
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
                        style: Theme.of(context).textTheme.labelLarge
                            ?.copyWith(color: BhcColors.of(context).muted),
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
              ),
              if (value != null)
                if (value.isEmpty)
                  const _EmptyStats()
                else
                  ..._content(context, l10n, locale, value, today),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _content(
    BuildContext context,
    AppLocalizations l10n,
    String locale,
    ListeningStats stats,
    DateTime today,
  ) {
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final top = stats.podcasts.take(statsTopPodcastCount).toList();
    var most = Duration.zero;
    for (final p in top) {
      if (p.listened > most) most = p.listened;
    }
    TextStyle? small() =>
        theme.textTheme.bodySmall?.copyWith(color: colors.muted);
    return [
      const SizedBox(height: BhcSpacing.sm),
      Text(
        l10n.statsListened,
        style: theme.textTheme.labelLarge?.copyWith(color: colors.muted),
        textAlign: TextAlign.center,
      ),
      Text(
        formatStatsDuration(l10n, stats.total.listened),
        key: const ValueKey('stats-hero'),
        style: theme.textTheme.displayLarge?.copyWith(
          fontFamily: BhcType.display,
          fontWeight: BhcType.medium,
          fontSize: 48,
          height: 1.15,
          color: colors.text,
        ),
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: BhcSpacing.lg),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
        child: _BarChart(
          buckets: stats.buckets,
          period: _period,
          today: today,
          locale: locale,
          l10n: l10n,
        ),
      ),
      const SizedBox(height: BhcSpacing.lg),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                flex: 3,
                child: _Tile(
                  key: const ValueKey('stats-saved-tile'),
                  children: [
                    Text(
                      l10n.statsSavedTitle,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: colors.muted,
                      ),
                    ),
                    const SizedBox(height: BhcSpacing.xs),
                    Text(
                      formatStatsDuration(l10n, stats.total.saved),
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontFamily: BhcType.display,
                        fontWeight: BhcType.medium,
                        color: colors.text,
                      ),
                    ),
                    const SizedBox(height: BhcSpacing.sm),
                    Text(
                      l10n.statsSavedSpeed(
                        formatStatsDuration(l10n, stats.total.speedSaved),
                      ),
                      style: small(),
                    ),
                    Text(
                      l10n.statsSavedSkips(
                        formatStatsDuration(l10n, stats.total.skipSaved),
                      ),
                      style: small(),
                    ),
                    Text(
                      l10n.statsSavedTrim(
                        formatStatsDuration(l10n, stats.total.trimSaved),
                      ),
                      style: small(),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: BhcSpacing.md),
              Expanded(
                flex: 2,
                child: _Tile(
                  key: const ValueKey('stats-finished-tile'),
                  children: [
                    Icon(Icons.check_circle_outline, color: colors.muted),
                    const SizedBox(height: BhcSpacing.sm),
                    Text(
                      l10n.statsEpisodesFinished(stats.episodesFinished),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontFamily: BhcType.display,
                        fontWeight: BhcType.medium,
                        color: colors.text,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      if (top.isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(
            BhcSpacing.edge,
            BhcSpacing.xl,
            BhcSpacing.edge,
            BhcSpacing.sm,
          ),
          child: Semantics(
            header: true,
            child: Text(
              l10n.statsTopPodcasts,
              style: theme.textTheme.titleLarge?.copyWith(
                fontFamily: BhcType.display,
                fontWeight: BhcType.medium,
                color: colors.text,
              ),
            ),
          ),
        ),
        for (final p in top)
          _PodcastRow(
            key: ValueKey('stats-podcast-${p.feedUrl}'),
            podcast: p,
            share: most == Duration.zero
                ? 0
                : p.listened.inMicroseconds / most.inMicroseconds,
            time: formatStatsDuration(l10n, p.listened),
          ),
      ],
    ];
  }
}

/// The period tabs, in the editorial style of the podcast screen: text, the
/// selected one in the text colour with a 2 px underline in the text colour,
/// the others muted, a hairline below.
class _PeriodTabs extends StatelessWidget {
  const _PeriodTabs({
    required this.tabs,
    required this.selected,
    required this.onSelected,
  });

  final List<(_Period, String)> tabs;
  final _Period selected;
  final ValueChanged<_Period> onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = BhcColors.of(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
          child: Row(
            children: [
              for (final (period, label) in tabs)
                Semantics(
                  button: true,
                  selected: period == selected,
                  label: label,
                  excludeSemantics: true,
                  child: InkWell(
                    onTap: () => onSelected(period),
                    child: Container(
                      constraints: const BoxConstraints(
                        minHeight: BhcSpacing.touch,
                      ),
                      margin: EdgeInsetsDirectional.only(
                        end: period == _Period.all ? 0 : BhcSpacing.lg,
                      ),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: period == selected
                                ? colors.text
                                : const Color(0x00000000),
                            width: 2,
                          ),
                        ),
                      ),
                      child: Text(
                        label,
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: period == selected
                              ? colors.text
                              : colors.muted,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const HairlineRule(),
      ],
    );
  }
}

/// A rounded tile on the raised surface.
class _Tile extends StatelessWidget {
  const _Tile({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(BhcRadius.card),
      ),
      child: Padding(
        padding: const EdgeInsets.all(BhcSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        ),
      ),
    );
  }
}

/// One top podcast: cover, title, time and a thin share bar (the width
/// follows the time, the most listened podcast fills it).
class _PodcastRow extends StatelessWidget {
  const _PodcastRow({
    super.key,
    required this.podcast,
    required this.share,
    required this.time,
  });

  final PodcastStats podcast;
  final double share;
  final String time;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: BhcSpacing.edge,
        vertical: BhcSpacing.sm,
      ),
      child: Row(
        children: [
          CoverImage(url: podcast.imageUrl, size: 48, radius: BhcRadius.row),
          const SizedBox(width: BhcSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        podcast.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontFamily: BhcType.display,
                          fontWeight: BhcType.medium,
                          fontSize: 15,
                          height: 1.25,
                          color: colors.text,
                        ),
                      ),
                    ),
                    const SizedBox(width: BhcSpacing.md),
                    Text(
                      time,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.muted,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: BhcSpacing.xs + 2),
                ExcludeSemantics(
                  child: SizedBox(
                    height: 3,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.hairline,
                        borderRadius: BorderRadius.circular(2),
                      ),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: FractionallySizedBox(
                          widthFactor: share.clamp(0.0, 1.0),
                          heightFactor: 1,
                          child: DecoratedBox(
                            key: ValueKey('stats-share-${podcast.feedUrl}'),
                            decoration: BoxDecoration(
                              color: colors.muted,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyStats extends StatelessWidget {
  const _EmptyStats();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = BhcColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
        vertical: BhcSpacing.xxl * 1.5,
        horizontal: BhcSpacing.edge,
      ),
      child: Column(
        children: [
          Icon(Icons.bar_chart, size: 48, color: colors.muted),
          const SizedBox(height: BhcSpacing.lg),
          Text(
            l10n.statsEmpty,
            style: Theme.of(context).textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: BhcSpacing.sm),
          Text(
            l10n.statsEmptyHint,
            textAlign: TextAlign.center,
            style: TextStyle(color: colors.muted),
          ),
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
    required this.today,
    required this.locale,
    required this.l10n,
  });

  final List<StatsBucketTotals> buckets;
  final _Period period;

  /// The local date of now: its day, month or year is the current bar.
  final DateTime today;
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

  /// Whether the bucket starting at [d] holds today.
  bool _isCurrent(DateTime d) => switch (period) {
    _Period.week || _Period.month => d == today,
    _Period.year => d.year == today.year && d.month == today.month,
    _Period.all => d.year == today.year,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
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
                color: _isCurrent(buckets[i].start)
                    ? colors.text
                    : colors.ringTrack,
                labelStyle: theme.textTheme.labelSmall?.copyWith(
                  color: _isCurrent(buckets[i].start)
                      ? colors.text
                      : colors.muted,
                ),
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
