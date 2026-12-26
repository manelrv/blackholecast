import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/discover_categories.dart';
import '../../domain/network_status.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/discover.dart';
import '../../state/providers.dart';
import '../add_podcast/search_result_row.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/screen_header.dart';
import 'discover_card.dart';
import 'discover_labels.dart';
import 'discover_language_menu.dart';
import 'followable_discover_row.dart';

/// Opens the screen of [category] (from a tile of the Discover grid).
Future<void> openDiscoverCategory(
  BuildContext context,
  DiscoverRootCategory category,
) => Navigator.of(context).push<void>(
  MaterialPageRoute(builder: (_) => DiscoverCategoryScreen(category: category)),
);

/// What is trending in one category, in the language chosen on Discover
/// (design `02-explorar-primero`): the Discover result rows with Follow, from
/// the device cache at once and the directory after. A category with no saved
/// copy and no connection says so and offers Retry.
class DiscoverCategoryScreen extends ConsumerWidget {
  const DiscoverCategoryScreen({super.key, required this.category});

  final DiscoverRootCategory category;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: BhcColors.of(context).muted,
    );
    final state = ref.watch(discoverCategoryControllerProvider(category.id));
    final controller = ref.read(
      discoverCategoryControllerProvider(category.id).notifier,
    );
    final offline = ref.watch(networkTypeProvider).value == NetworkType.none;
    final name = discoverRootName(l10n, category);
    final trending = state.trending;
    String? age() => trending == null
        ? null
        : discoverAge(
            l10n,
            ref.read(discoverRepositoryProvider).age(trending.fetchedAt),
          );
    final retry = TextButton(
      key: const ValueKey('discover-category-retry'),
      onPressed: () => unawaited(controller.retry()),
      child: Text(l10n.searchRetry),
    );
    final Widget status;
    if (state.refreshing) {
      status = DiscoverStatusLine(
        text: trending == null
            ? l10n.discoverUpdating
            : l10n.discoverUpdatingSaved,
        textKey: const ValueKey('discover-category-status'),
        refreshing: true,
        semanticsLabel: l10n.discoverUpdatingSemantics,
      );
    } else if (state.error != null && trending != null) {
      status = DiscoverStatusLine(
        text: offline
            ? l10n.discoverOfflineSaved(age()!)
            : l10n.discoverDownSaved(age()!),
        textKey: const ValueKey('discover-category-status'),
        retry: retry,
      );
    } else {
      status = const SizedBox.shrink();
    }
    final intro = [
      l10n.discoverCategoryIntro(
        name,
        state.language == null
            ? l10n.discoverLanguageAll
            : discoverLanguageName(state.language!),
      ),
      if (trending != null && trending.value.isNotEmpty)
        state.error != null
            ? l10n.discoverSavedAgo(age()!)
            : l10n.discoverUpdatedAgo(age()!),
    ].join(' ');
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          key: const ValueKey('discover-category-screen'),
          padding: const EdgeInsets.only(bottom: BhcSpacing.xl),
          children: [
            ScreenHeader(
              title: name,
              titleKey: const ValueKey('discover-category-title'),
              actions: const [DiscoverLanguageMenu()],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
              child: Text(
                intro,
                key: const ValueKey('discover-category-intro'),
                style: muted,
              ),
            ),
            status,
            if (trending == null && state.refreshing)
              const SearchSkeleton(
                key: ValueKey('discover-category-skeleton'),
                rows: 5,
              )
            else if (trending == null && state.error != null)
              DiscoverCard(
                key: const ValueKey('discover-category-needs-connection'),
                title: l10n.discoverCategoryNeedsConnectionTitle,
                body: l10n.discoverCategoryNeedsConnectionBody,
                actions: [
                  retry,
                  TextButton(
                    key: const ValueKey('discover-category-others'),
                    onPressed: () => Navigator.of(context).maybePop(),
                    child: Text(l10n.discoverCategoryOthers),
                  ),
                ],
              )
            else if (trending != null && trending.value.isEmpty)
              Padding(
                key: const ValueKey('discover-category-empty'),
                padding: const EdgeInsets.symmetric(
                  horizontal: BhcSpacing.edge,
                  vertical: BhcSpacing.md,
                ),
                child: Text(l10n.discoverTrendingEmpty, style: muted),
              )
            else if (trending != null)
              for (final p in trending.value)
                FollowableDiscoverRow(
                  key: ValueKey('discover-category-row-${p.feedUrl}'),
                  podcast: p,
                ),
          ],
        ),
      ),
    );
  }
}
