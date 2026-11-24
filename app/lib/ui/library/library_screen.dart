import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/feed_refresh.dart';
import '../../domain/podcast.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../add_podcast/add_podcast_screen.dart';
import '../downloads/downloads_screen.dart';
import 'continue_listening_row.dart';
import '../history/history_screen.dart';
import '../opml/opml_flows.dart';
import '../player/mini_player.dart';
import '../podcast/podcast_screen.dart';
import '../settings/settings_screen.dart';
import '../stats/stats_screen.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/cover_image.dart';
import '../widgets/hairline_rule.dart';

/// Home screen: the user's subscriptions.
class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key, this.now});

  /// Clock for the masthead date line; defaults to the current time.
  final DateTime Function()? now;

  Future<void> _add(BuildContext context) async {
    final navigator = Navigator.of(context);
    final added = await navigator.push<Podcast>(
      MaterialPageRoute(builder: (_) => const AddPodcastScreen()),
    );
    if (added != null) {
      await navigator.push<void>(
        MaterialPageRoute(builder: (_) => PodcastScreen(podcast: added)),
      );
    }
  }

  /// Pull-to-refresh: refreshes every feed now, whatever the last refresh
  /// time, and says how many could not be updated.
  Future<void> _refresh(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    final RefreshSummary summary;
    try {
      summary = await ref.read(feedRefreshControllerProvider).refreshAll();
    } catch (_) {
      return;
    }
    if (summary.failed == 0) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(l10n.refreshFailedFeeds(summary.failed))),
      );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final subscriptions = ref.watch(subscriptionsProvider);
    final podcasts = subscriptions.value ?? const <Podcast>[];
    final loading = subscriptions.isLoading && subscriptions.value == null;
    final masthead = LibraryMasthead(date: now?.call() ?? DateTime.now());
    final Widget body;
    if (loading) {
      body = Column(
        children: [
          masthead,
          const Expanded(child: Center(child: CircularProgressIndicator())),
        ],
      );
    } else if (podcasts.isEmpty) {
      body = Column(
        children: [
          masthead,
          Expanded(
            child: _EmptyLibrary(onImport: () => startOpmlImport(context, ref)),
          ),
        ],
      );
    } else {
      body = RefreshIndicator(
        onRefresh: () => _refresh(context, ref),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 88),
          children: [
            masthead,
            const ContinueListeningRow(),
            _SectionHeader(
              title: l10n.librarySubscriptionsHeader(podcasts.length),
            ),
            const HairlineRule(indent: BhcSpacing.edge),
            for (final podcast in podcasts) ...[
              _SubscriptionRow(podcast: podcast),
              const HairlineRule(indent: BhcSpacing.edge),
            ],
          ],
        ),
      );
    }
    return Scaffold(
      bottomNavigationBar: const MiniPlayer(),
      floatingActionButton: FloatingActionButton(
        tooltip: l10n.searchOrPasteUrl,
        onPressed: () => _add(context),
        child: const Icon(Icons.add),
      ),
      body: Stack(
        children: [
          const Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: 240,
            child: _TopGlow(),
          ),
          SafeArea(bottom: false, child: body),
        ],
      ),
    );
  }
}

/// Faint radial glow behind the masthead (dark theme only).
class _TopGlow extends StatelessWidget {
  const _TopGlow();

  @override
  Widget build(BuildContext context) {
    if (Theme.of(context).brightness != Brightness.dark) {
      return const SizedBox.shrink();
    }
    final glow = BhcColors.of(context).glow;
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(-0.64, -1),
            radius: 1.1,
            colors: [glow.withValues(alpha: 0.13), glow.withValues(alpha: 0)],
          ),
        ),
      ),
    );
  }
}

/// Library masthead: localized date kicker and the quiet app bar actions on
/// one line, the serif title, and the double hairline rule.
class LibraryMasthead extends StatelessWidget {
  const LibraryMasthead({super.key, required this.date});

  final DateTime date;

  void _open(BuildContext context, Widget screen) =>
      Navigator.of(context)
          .push<void>(MaterialPageRoute(builder: (_) => screen));

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final locale = Localizations.localeOf(context).toString();
    final dateLine = DateFormat.MMMEd(locale).format(date).toUpperCase();
    final quiet = IconButton.styleFrom(foregroundColor: colors.muted);
    Widget action(String tooltip, IconData icon, Widget screen) => IconButton(
      tooltip: tooltip,
      style: quiet,
      iconSize: 22,
      icon: Icon(icon),
      onPressed: () => _open(context, screen),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        4,
        BhcSpacing.edge - 12,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  dateLine,
                  key: const ValueKey('library-date-line'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.muted,
                    letterSpacing: 2,
                  ),
                ),
              ),
              action(l10n.historyTitle, Icons.history, const HistoryScreen()),
              action(l10n.statsTitle, Icons.bar_chart, const StatsScreen()),
              action(
                l10n.downloadsTitle,
                Icons.download,
                const DownloadsScreen(),
              ),
              action(
                l10n.settingsTitle,
                Icons.settings,
                const SettingsScreen(),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Semantics(
              header: true,
              child: Text(
                l10n.appTitle,
                key: const ValueKey('library-title'),
                style: theme.textTheme.displayLarge,
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.only(top: 10, right: 12),
            child: HairlineRule(masthead: true),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(BhcSpacing.edge, 16, BhcSpacing.edge, 9),
    child: Text(
      title,
      style: Theme.of(context).textTheme.titleLarge
          ?.copyWith(fontStyle: FontStyle.italic),
    ),
  );
}

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({required this.onImport});

  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(BhcSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n.homeEmptyLibrary,
              style: theme.textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: BhcSpacing.sm),
            Text(
              l10n.homeEmptyLibraryHint,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: BhcColors.of(context).muted,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: BhcSpacing.lg),
            OutlinedButton(
              onPressed: onImport,
              child: Text(l10n.opmlImportAction),
            ),
          ],
        ),
      ),
    );
  }
}

class _SubscriptionRow extends StatelessWidget {
  const _SubscriptionRow({required this.podcast});

  final Podcast podcast;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: BhcColors.of(context).muted,
    );
    final count = podcast.episodes.length;
    return ListTile(
      key: ValueKey(podcast.feedUrl),
      contentPadding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
      minVerticalPadding: 6,
      horizontalTitleGap: 14,
      leading: CoverImage(
        url: podcast.imageUrl,
        size: 46,
        radius: BhcRadius.row,
      ),
      title: Text(
        podcast.title,
        style: theme.textTheme.titleLarge?.copyWith(fontSize: 17, height: 1.15),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (podcast.author != null) Text(podcast.author!, style: muted),
          Text(l10n.episodeCount(count), style: muted),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _LoginUnreadableMarker(feedUrl: podcast.feedUrl),
          // No ring badge: the app has no "new episodes" count yet, and the
          // accent is reserved for progress and play (design/system.md).
        ],
      ),
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => PodcastScreen(podcast: podcast)),
      ),
    );
  }
}

/// A small warning on a library row whose feed was skipped because its saved
/// login cannot be read (the podcast screen explains and offers to sign in).
class _LoginUnreadableMarker extends ConsumerWidget {
  const _LoginUnreadableMarker({required this.feedUrl});

  final Uri feedUrl;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final problem = ref.watch(refreshProblemProvider(feedUrl)).value;
    if (problem != RefreshProblem.loginUnreadable) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    return Tooltip(
      message: l10n.libraryLoginUnreadable,
      child: Icon(
        Icons.lock_outline,
        size: 20,
        semanticLabel: l10n.libraryLoginUnreadable,
        color: Theme.of(context).colorScheme.error,
      ),
    );
  }
}
