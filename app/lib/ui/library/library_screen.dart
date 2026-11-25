import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/feed_refresh.dart';
import '../../domain/new_episode.dart';
import '../../domain/podcast.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import 'continue_listening_row.dart';
import 'smart_lists_row.dart';
import '../opml/opml_flows.dart';
import '../podcast/podcast_screen.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/cover_image.dart';

/// Home screen: the user's subscriptions.
class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key, this.now});

  /// Clock for the header date line and the new-episode dot; defaults to the current time.
  final DateTime Function()? now;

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
    final header = LibraryHeader(date: now?.call() ?? DateTime.now());
    final Widget body;
    if (loading) {
      body = Column(
        children: [
          header,
          const Expanded(child: Center(child: CircularProgressIndicator())),
        ],
      );
    } else if (podcasts.isEmpty) {
      body = Column(
        children: [
          header,
          Expanded(
            child: _EmptyLibrary(onImport: () => startOpmlImport(context, ref)),
          ),
        ],
      );
    } else {
      body = RefreshIndicator(
        onRefresh: () => _refresh(context, ref),
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(child: header),
            const SliverToBoxAdapter(child: ContinueListeningRow()),
            const SliverToBoxAdapter(child: SmartListsRow()),
            SliverToBoxAdapter(
              child: _SectionHeader(
                title: l10n.librarySubscriptionsHeader(podcasts.length),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                BhcSpacing.edge,
                0,
                BhcSpacing.edge,
                BhcSpacing.xl,
              ),
              sliver: SliverLayoutBuilder(
                builder: (context, constraints) {
                  final cell =
                      (constraints.crossAxisExtent -
                          _gridGap * (_gridColumns - 1)) /
                      _gridColumns;
                  final textHeight = MediaQuery.textScalerOf(context)
                      .scale(14 * 1.2);
                  return SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: _gridColumns,
                      crossAxisSpacing: _gridGap,
                      mainAxisSpacing: BhcSpacing.lg,
                      mainAxisExtent: cell + 8 + textHeight + 2,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, i) =>
                          _SubscriptionCell(podcast: podcasts[i], now: now),
                      childCount: podcasts.length,
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      );
    }
    return Scaffold(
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

/// Faint radial glow behind the header (dark theme only).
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

/// Compact library header: the title in the display font and a small
/// localized date line on the same baseline. No rule, no app name.
class LibraryHeader extends StatelessWidget {
  const LibraryHeader({super.key, required this.date});

  final DateTime date;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final locale = Localizations.localeOf(context).toString();
    final dateLine = DateFormat.MMMEd(locale).format(date).toUpperCase();
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        BhcSpacing.md,
        BhcSpacing.edge,
        0,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Flexible(
            child: Semantics(
              header: true,
              child: Text(
                l10n.libraryTitle,
                key: const ValueKey('library-title'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.displayMedium?.copyWith(fontSize: 30),
              ),
            ),
          ),
          const SizedBox(width: BhcSpacing.md),
          Expanded(
            child: Text(
              dateLine,
              key: const ValueKey('library-date-line'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.muted,
                letterSpacing: 2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

const _gridColumns = 3;
const _gridGap = 12.0;

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      BhcSpacing.edge,
      20,
      BhcSpacing.edge,
      12,
    ),
    child: Text(title, style: Theme.of(context).textTheme.titleLarge),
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

/// One subscription: cover, one-line title, and a dot on the cover corner
/// when the podcast has a new episode. The dot is in the text color, not
/// amber: it marks neither progress nor the primary action (accent rule).
class _SubscriptionCell extends ConsumerWidget {
  const _SubscriptionCell({required this.podcast, this.now});

  final Podcast podcast;
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final states = ref.watch(episodeStatesProvider(podcast.feedUrl)).value;
    final isNew =
        states != null &&
        hasNewEpisode(podcast, states, now?.call() ?? DateTime.now());
    return InkWell(
      key: ValueKey(podcast.feedUrl),
      borderRadius: BorderRadius.circular(BhcRadius.row),
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => PodcastScreen(podcast: podcast)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) => Stack(
              children: [
                CoverImage(
                  url: podcast.imageUrl,
                  size: constraints.maxWidth,
                  radius: BhcRadius.tile,
                ),
                if (isNew)
                  PositionedDirectional(
                    end: 6,
                    top: 6,
                    child: Semantics(
                      label: l10n.libraryNewEpisode,
                      child: Container(
                        key: const ValueKey('new-episode-dot'),
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: colors.text,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: theme.scaffoldBackgroundColor,
                            width: 1.5,
                          ),
                        ),
                      ),
                    ),
                  ),
                PositionedDirectional(
                  start: 6,
                  bottom: 6,
                  child: _LoginUnreadableMarker(feedUrl: podcast.feedUrl),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            podcast.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium?.copyWith(
              fontFamily: BhcType.display,
              fontSize: 14,
              height: 1.2,
              fontWeight: BhcType.medium,
            ),
          ),
        ],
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
