import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/radio_favourites.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../radio/station_row.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_shapes.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_typography.dart';

/// "Your stations" (S4.1 of `odd/tasks/live-radio.md`): the favourite
/// stations in the user's order as a row of logos; a tap plays the station
/// live. Nothing while there are no favourites.
class HomeStationsRow extends ConsumerWidget {
  const HomeStationsRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favourites =
        ref.watch(radioFavouritesProvider).value ?? const <FavouriteStation>[];
    if (favourites.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            BhcSpacing.edge,
            BhcSpacing.lg,
            BhcSpacing.edge,
            BhcSpacing.md,
          ),
          child: Text(
            l10n.homeStationsTitle,
            key: const ValueKey('home-stations-title'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        // A scrolling Row, like Continue listening: as tall as its cards at
        // any text size.
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (i, favourite) in favourites.indexed) ...[
                if (i > 0) const SizedBox(width: BhcSpacing.md),
                _StationCard(favourite: favourite),
              ],
            ],
          ),
        ),
        const SizedBox(height: BhcSpacing.sm),
      ],
    );
  }
}

class _StationCard extends ConsumerWidget {
  const _StationCard({required this.favourite});

  final FavouriteStation favourite;

  static const double logo = 96;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final live = ref.watch(
      playbackStateProvider.select((s) => s.value?.station?.id == favourite.id),
    );
    return SizedBox(
      key: ValueKey('home-station-${favourite.id}'),
      width: logo,
      child: InkWell(
        customBorder: BhcShapes.of(context).border(BhcShapes.of(context).tile),
        onTap: () => ref.read(stationTapProvider)(favourite.toStation()),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            StationLogo(favicon: favourite.favicon, size: logo),
            const SizedBox(height: 8),
            Text(
              favourite.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                fontFamily: BhcTypography.of(context).display,
                fontSize: 14,
                height: 1.2,
                fontWeight: BhcType.medium,
              ),
            ),
            if (live)
              Text(
                l10n.playerLive,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
              ),
          ],
        ),
      ),
    );
  }
}
