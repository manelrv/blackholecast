import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/discover.dart';
import '../../domain/first_run.dart' show homeStartFade;
import '../../domain/network_status.dart';
import '../../domain/shortcuts.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/first_run.dart';
import '../../state/providers.dart';
import '../account/sign_in_screen.dart';
import '../add_podcast/search_result_row.dart' show SearchSkeleton;
import '../discover/discover_labels.dart';
import '../discover/followable_discover_row.dart';
import '../opml/opml_flows.dart';
import '../shell/shell_open.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_typography.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/cover_image.dart';

/// Podcasts the empty Home suggests.
const homeStartRows = 4;

/// The title of the recommended list: "Recommended in Español" (English capitalizes
/// the name, Spanish and Catalan write it in lower case), or the plain one
/// when the device language is not known.
String homeStartTitle(AppLocalizations l10n, String? language) {
  if (language == null) return l10n.homeStartRecommended;
  final name = discoverLanguageName(language);
  return l10n.homeStartRecommendedIn(
    l10n.localeName == 'en' ? name : name.toLowerCase(),
  );
}

/// Home with no subscriptions (S2 of `odd/tasks/first-run.md`, artboard
/// `design/first-run/01-orbita-pantalla-completa.html`): "Start here" with the
/// trending podcasts of the device language and the three ways to start, and
/// one line saying what will show up here.
///
/// It stays open for the session (`HomeStartSession`): a follow turns its
/// button into "Following" in place and appends the next suggestion, and the
/// kicker row then counts the subscriptions and offers "Done".
class HomeStartBlock extends ConsumerWidget {
  const HomeStartBlock({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final subscriptions = ref.watch(subscriptionsProvider).value?.length ?? 0;
    // Showing with no subscriptions latches it, also again after Done.
    if (subscriptions == 0 && !ref.watch(homeStartSessionProvider)) {
      Future.microtask(() {
        if (context.mounted) {
          ref.read(homeStartSessionProvider.notifier).keepOpen();
        }
      });
    }
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final trending = ref.watch(homeTrendingProvider);
    final followedHere = ref.watch(homeStartSlotsProvider).followed;
    final muted = theme.textTheme.bodySmall?.copyWith(color: colors.muted);
    final kicker = theme.textTheme.labelSmall?.copyWith(
      color: colors.muted,
      letterSpacing: 0.18 * 11,
    );
    return Column(
      key: const ValueKey('home-start'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            BhcSpacing.edge,
            14,
            BhcSpacing.edge,
            0,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Row(
                  children: [
                    Text(l10n.homeStartKicker.toUpperCase(), style: kicker),
                    if (subscriptions > 0) ...[
                      Text('  ·  ', style: kicker),
                      if (followedHere.isNotEmpty) ...[
                        _FollowedCovers(followedHere),
                        const SizedBox(width: BhcSpacing.sm),
                      ],
                      Flexible(
                        child: Semantics(
                          container: true,
                          liveRegion: true,
                          child: Text(
                            l10n.homeStartFollowing(subscriptions),
                            key: const ValueKey('home-start-count'),
                            style: kicker,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      const Spacer(),
                      TextButton(
                        key: const ValueKey('home-start-done'),
                        onPressed: ref
                            .read(homeStartSessionProvider.notifier)
                            .close,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(44, 44),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Semantics(
                          label: l10n.homeStartDoneSemantics,
                          excludeSemantics: true,
                          child: Text(l10n.homeStartDone),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (trending.available) ...[
                const SizedBox(height: 6),
                Semantics(
                  header: true,
                  child: Text(
                    homeStartTitle(l10n, trending.language),
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                const SizedBox(height: 2),
                Text(l10n.homeStartRecommendedSubtitle, style: muted),
              ],
            ],
          ),
        ),
        if (trending.available) _Trending(trending),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            BhcSpacing.edge,
            BhcSpacing.md,
            BhcSpacing.edge,
            0,
          ),
          child: Semantics(
            container: true,
            label: l10n.homeStartMoreWays,
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Tile(
                    key: const ValueKey('home-start-search'),
                    icon: Icons.search,
                    label: l10n.navSearch,
                    onTap: () => ref
                        .read(shortcutDispatcherProvider)
                        .dispatch(ShortcutAction.search),
                  ),
                  const SizedBox(width: BhcSpacing.sm),
                  _Tile(
                    key: const ValueKey('home-start-import'),
                    icon: Icons.file_download_outlined,
                    label: l10n.opmlImportAction,
                    onTap: () {
                      ref
                          .read(homeStartSessionProvider.notifier)
                          .closeForNewLibrary();
                      unawaited(startOpmlImport(context, ref));
                    },
                  ),
                  const SizedBox(width: BhcSpacing.sm),
                  _Tile(
                    key: const ValueKey('home-start-sign-in'),
                    icon: Icons.person_outline,
                    label: l10n.accountSignIn,
                    onTap: () {
                      ref
                          .read(homeStartSessionProvider.notifier)
                          .closeForNewLibrary();
                      unawaited(openSignIn(context));
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
        if (subscriptions == 0)
          Container(
            margin: const EdgeInsets.fromLTRB(
              BhcSpacing.edge,
              BhcSpacing.lg,
              BhcSpacing.edge,
              0,
            ),
            padding: const EdgeInsets.only(top: BhcSpacing.md),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: colors.hairline)),
            ),
            child: Text(l10n.homeStartHint, style: muted),
          ),
      ],
    );
  }
}

/// The directory's answer: a skeleton while it is asked, the rows, the
/// failure with Try again (when nothing is saved) or one line when it is
/// empty. A saved copy shows whatever the last ask did.
class _Trending extends ConsumerWidget {
  const _Trending(this.state);

  final HomeTrendingState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final podcasts = state.podcasts;
    if (podcasts == null) {
      if (state.error != null) {
        final offline =
            ref.watch(networkTypeProvider).value == NetworkType.none;
        return Padding(
          padding: const EdgeInsets.fromLTRB(
            BhcSpacing.edge,
            BhcSpacing.md,
            BhcSpacing.edge,
            0,
          ),
          child: Container(
            key: const ValueKey('home-start-error'),
            padding: const EdgeInsets.all(BhcSpacing.lg),
            decoration: BhcShapes.of(context).decoration(
              BhcShapes.of(context).card,
              color: theme.colorScheme.surfaceContainerLow,
              side: BorderSide(
                color: colors.hairline,
                width: BhcStroke.hairline,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  offline
                      ? l10n.discoverUnavailableTitle
                      : l10n.discoverDownTitle,
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: BhcSpacing.xs),
                Text(
                  l10n.discoverUnavailableBody,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.muted,
                  ),
                ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    onPressed: () => unawaited(
                      ref.read(homeTrendingProvider.notifier).load(force: true),
                    ),
                    child: Text(l10n.searchRetry),
                  ),
                ),
              ],
            ),
          ),
        );
      }
      return const SearchSkeleton(
        key: ValueKey('home-start-skeleton'),
        rows: 3,
      );
    }
    if (podcasts.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
          BhcSpacing.edge,
          BhcSpacing.md,
          BhcSpacing.edge,
          0,
        ),
        child: Text(
          l10n.homeStartTrendingEmpty,
          style: theme.textTheme.bodyMedium?.copyWith(color: colors.muted),
        ),
      );
    }
    final slots = ref.watch(homeStartSlotsProvider);
    final notifier = ref.read(homeStartSlotsProvider.notifier);
    ref.watch(subscriptionsProvider);
    final shown = slots.slots.isNotEmpty
        ? slots.slots
        : notifier.initialSlots(podcasts, homeStartRows);
    final motion = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : homeStartFade;
    void followed(DiscoverPodcast p) {
      final entry = notifier.followed(shown, p);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            // An action keeps a snackbar on screen unless told otherwise.
            persist: false,
            content: Text(l10n.homeStartFollowedSnack(p.title)),
            action: SnackBarAction(
              label: l10n.homeStartUndo,
              onPressed: () => unawaited(notifier.undo(entry)),
            ),
          ),
        );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        children: [
          for (final p in shown)
            // The outgoing row ignores taps too: they would fall through.
            IgnorePointer(
              ignoring: slots.fading.contains(p.feedUrl),
              child: AnimatedSwitcher(
                duration: motion,
                switchInCurve: BhcMotion.of(context).enterCurve,
                child: KeyedSubtree(
                  key: ValueKey('home-start-trending-${p.feedUrl}'),
                  child: FollowableDiscoverRow(
                    podcast: p,
                    onFollowStart: () => ref
                        .read(homeStartSessionProvider.notifier)
                        .keepOpen(force: true),
                    onFollowed: () => followed(p),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The covers of what was followed from the block this session, overlapping:
/// the last three and a "+N" chip for the earlier ones.
class _FollowedCovers extends StatelessWidget {
  const _FollowedCovers(this.followed);

  final List<DiscoverPodcast> followed;

  static const _size = 26.0;
  static const _step = 18.0;

  @override
  Widget build(BuildContext context) {
    final colors = BhcColors.of(context);
    final background = Theme.of(context).scaffoldBackgroundColor;
    final shown = followed.length > 3
        ? followed.sublist(followed.length - 3)
        : followed;
    final more = followed.length - shown.length;
    final items = <Widget>[
      for (final p in shown)
        DecoratedBox(
          key: const ValueKey('home-start-followed-cover'),
          decoration: BhcShapes.of(context)
              .decoration(BhcShapes.of(context).row, color: background),
          child: Padding(
            padding: const EdgeInsets.all(1.5),
            child: CoverImage(
              url: p.imageUrl,
              size: _size - 3,
              radius: BhcShapes.of(context).row,
            ),
          ),
        ),
      if (more > 0)
        Container(
          width: _size,
          height: _size,
          alignment: Alignment.center,
          decoration: BhcShapes.of(context).decoration(
            BhcShapes.of(context).row,
            color: colors.raised,
            side: BorderSide(color: background, width: 1.5),
          ),
          child: Text('+$more', style: Theme.of(context).textTheme.labelSmall),
        ),
    ];
    return ExcludeSemantics(
      child: SizedBox(
        width: _size + (items.length - 1) * _step,
        height: _size,
        child: Stack(
          children: [
            for (var i = 0; i < items.length; i++)
              Positioned(left: i * _step, child: items[i]),
          ],
        ),
      ),
    );
  }
}

/// A way to start under the trending list: an icon and a label in a card.
class _Tile extends StatelessWidget {
  const _Tile({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    return Expanded(
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          customBorder: BhcShapes.of(context)
              .border(BhcShapes.of(context).card),
          child: Container(
            constraints: const BoxConstraints(minHeight: 84),
            padding: const EdgeInsets.all(BhcSpacing.md),
            decoration: BhcShapes.of(context).decoration(
              BhcShapes.of(context).card,
              side: BorderSide(
                color: colors.hairline,
                width: BhcStroke.hairline,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 22, color: colors.muted),
                const SizedBox(height: 6),
                Text(label, style: theme.textTheme.labelLarge),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Home after following one or two podcasts: the whole block shrinks to one
/// row that opens Search to its shelves.
class HomeStartRow extends ConsumerWidget {
  const HomeStartRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final trending = ref.watch(homeTrendingProvider);
    final covers = [
      for (final p in trending.podcasts ?? const <DiscoverPodcast>[])
        if (p.imageUrl != null) p.imageUrl,
    ].take(3).toList();
    final subtitle = trending.available
        ? homeStartTitle(l10n, trending.language)
        : null;
    void openSearch() =>
        ref.read(shellOpenProvider.notifier).show(ShellOpenTab.search);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        22,
        BhcSpacing.edge,
        0,
      ),
      child: Semantics(
        button: true,
        label: l10n.homeStartMoreSemantics(
          subtitle ?? l10n.homeStartKeepDiscovering,
        ),
        excludeSemantics: true,
        onTap: openSearch,
        child: InkWell(
          key: const ValueKey('home-start-row'),
          onTap: openSearch,
          child: Container(
            constraints: const BoxConstraints(minHeight: 60),
            padding: const EdgeInsets.symmetric(vertical: BhcSpacing.sm),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: colors.hairline)),
            ),
            child: Row(
              children: [
                if (covers.isEmpty)
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BhcShapes.of(context).decoration(
                      BhcShapes.of(context).row,
                      color: colors.raised,
                      side: BorderSide(color: colors.hairline),
                    ),
                    child: Icon(Icons.search, size: 20, color: colors.text),
                  )
                else
                  SizedBox(
                    width: 36 + (covers.length - 1) * 26,
                    height: 36,
                    child: Stack(
                      children: [
                        for (var i = 0; i < covers.length; i++)
                          Positioned(
                            left: i * 26.0,
                            child: CoverImage(
                              url: covers[i],
                              size: 36,
                              radius: BhcShapes.of(context).row,
                            ),
                          ),
                      ],
                    ),
                  ),
                const SizedBox(width: BhcSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.homeStartKeepDiscovering,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontFamily: BhcTypography.of(context).display,
                          fontWeight: BhcType.medium,
                          fontSize: 15,
                        ),
                      ),
                      if (subtitle != null)
                        Text(
                          subtitle,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.muted,
                          ),
                        ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, color: colors.muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
