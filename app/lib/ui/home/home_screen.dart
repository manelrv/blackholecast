import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/first_run.dart';
import '../../domain/listening_stats.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/first_run.dart';
import '../../state/providers.dart';
import '../announcements/announcement_widgets.dart';
import '../bookmarks/bookmarks_screen.dart';
import '../downloads/downloads_screen.dart';
import '../history/history_screen.dart';
import '../library/continue_listening_row.dart';
import '../library/library_screen.dart'
    show RefreshProgressLine, startRefreshAllFeeds;
import '../library/smart_lists_row.dart';
import '../stats/stats_screen.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_typography.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/format_bytes.dart';
import '../widgets/screen_header.dart';
import 'home_start.dart';
import 'home_stations_row.dart';
import 'new_episodes.dart';

/// The Home tab (S4, UX review option B): announcement cards from our server
/// (D53), Continue listening, the new episodes
/// of the last 7 days, Your stations (favourite radio stations, none shown
/// without favourites), the smart lists and "Your activity" (History,
/// Downloads, Bookmarks and Statistics, each with a one-line summary). Pull to
/// refresh every feed. With no subscriptions it is "Start here" instead of
/// Lists and the activity (first run, S2 of `odd/tasks/first-run.md`): the
/// block stays open for the session once shown (`HomeStartSession`), above the
/// new episodes; after Done it is one row with one or two subscriptions and
/// gone from the third.
class HomeScreen extends ConsumerWidget {
  /// [clock] is the current time (tests set it): the date line, the new
  /// episodes window and the week of the statistics summary follow it.
  const HomeScreen({super.key, this.clock});

  final DateTime Function()? clock;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final DateTime Function() clock =
        this.clock ?? ref.watch(homeClockProvider);
    // The subscriptions re-emit at midnight and on resume (localDayProvider):
    // the content below depends on the day.
    // Not known yet: nothing of the empty state and nothing of the lists
    // either, so a fresh install never flashes them.
    final subscriptions = ref.watch(subscriptionsProvider).value;
    // Once the full block has shown it stays (HomeStartSession) even with
    // subscriptions, until Done, a return from the background or a cold start.
    final latched = ref.watch(homeStartSessionProvider);
    final start = subscriptions == null
        ? null
        : latched
        ? HomeStart.full
        : homeStartFor(subscriptions.length);
    final motion = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : BhcMotion.of(context).enter;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: () => startRefreshAllFeeds(context, ref),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(bottom: BhcSpacing.xl),
            children: [
              ScreenHeader(
                title: AppLocalizations.of(context).navHome,
                titleKey: const ValueKey('home-title'),
                date: clock(),
              ),
              const RefreshProgressLine(),
              const AnnouncementCards(),
              ContinueListeningRow(clock: clock),
              // Open, the start block goes above the new episodes, so what
              // arrives after a follow enters below and pushes nothing.
              AnimatedSwitcher(
                duration: motion,
                switchInCurve: BhcMotion.of(context).enterCurve,
                switchOutCurve: BhcMotion.of(context).enterCurve,
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: SizeTransition(
                    sizeFactor: animation,
                    alignment: Alignment.topCenter,
                    child: child,
                  ),
                ),
                child: start == HomeStart.full
                    ? const HomeStartBlock(key: ValueKey('home-start-slot'))
                    : const SizedBox(key: ValueKey('home-start-none')),
              ),
              // A zero-length AnimatedSize trips the framework, so reduced
              // motion goes without it.
              if (motion == Duration.zero)
                NewEpisodesBlock(clock: clock)
              else
                AnimatedSize(
                  duration: motion,
                  curve: BhcMotion.of(context).enterCurve,
                  alignment: Alignment.topCenter,
                  child: NewEpisodesBlock(clock: clock),
                ),
              const HomeStationsRow(),
              if (start == HomeStart.row) const HomeStartRow(),
              if (start == HomeStart.row || start == HomeStart.none) ...[
                const SmartListsRow(),
                _ActivityGrid(clock: clock),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// "Your activity": History, Downloads, Bookmarks and Statistics as a 2×2 grid
/// of shortcuts, each with a summary (episodes in the history, space used,
/// bookmarks, time listened this week).
class _ActivityGrid extends ConsumerWidget {
  const _ActivityGrid({required this.clock});

  final DateTime Function() clock;

  void _open(BuildContext context, Widget screen) => unawaited(
    Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => screen)),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final history = ref.watch(historyProvider).value?.length;
    final bytes = ref.watch(downloadedBytesProvider).value;
    final bookmarks = ref.watch(allBookmarksProvider('')).value?.length;
    final now = clock().toLocal();
    final (from, to) = statsWeekBounds(
      DateTime(now.year, now.month, now.day),
      MaterialLocalizations.of(context).firstDayOfWeekIndex,
    );
    final week = ref
        .watch(listeningStatsProvider((from, to, StatsBucket.day)))
        .value
        ?.total
        .listened;

    String? summary<T>(
      T? value,
      bool Function(T) isEmpty,
      String Function(T) text,
    ) => value == null
        ? null
        : (isEmpty(value) ? l10n.homeNothingYet : text(value));

    Widget tile(
      String id,
      IconData icon,
      String title,
      String? subtitle,
      Widget Function() screen,
    ) => Expanded(
      child: _ActivityTile(
        key: ValueKey('home-activity-$id'),
        icon: icon,
        title: title,
        subtitle: subtitle,
        onTap: () => _open(context, screen()),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            BhcSpacing.edge,
            20,
            BhcSpacing.edge,
            12,
          ),
          child: Text(
            l10n.homeActivity,
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
          child: Column(
            children: [
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    tile(
                      'history',
                      Icons.history,
                      l10n.historyTitle,
                      summary<int>(
                        history,
                        (n) => n == 0,
                        l10n.podcastEpisodeCount,
                      ),
                      () => HistoryScreen(clock: clock),
                    ),
                    const SizedBox(width: BhcSpacing.md),
                    tile(
                      'downloads',
                      Icons.download,
                      l10n.downloadsTitle,
                      summary<int>(
                        bytes,
                        (b) => b <= 0,
                        (b) => formatBytes(b, locale),
                      ),
                      () => const DownloadsScreen(),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: BhcSpacing.md),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    tile(
                      'bookmarks',
                      Icons.bookmark_border,
                      l10n.bookmarksTitle,
                      summary<int>(
                        bookmarks,
                        (n) => n == 0,
                        l10n.homeBookmarkCount,
                      ),
                      () => const BookmarksScreen(),
                    ),
                    const SizedBox(width: BhcSpacing.md),
                    tile(
                      'stats',
                      Icons.bar_chart,
                      l10n.statsTitle,
                      summary<Duration>(
                        week,
                        (d) => d <= Duration.zero,
                        (d) => l10n.homeStatsWeek(formatStatsDuration(l10n, d)),
                      ),
                      () => StatsScreen(clock: clock),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ActivityTile extends StatelessWidget {
  const _ActivityTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      shape: BhcShapes.of(context).border(BhcShapes.of(context).card),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(BhcSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: colors.muted),
              const SizedBox(height: BhcSpacing.md),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontFamily: BhcTypography.of(context).display,
                  fontWeight: BhcType.medium,
                  color: colors.text,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: BhcSpacing.xs),
                Text(
                  subtitle!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.muted,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
