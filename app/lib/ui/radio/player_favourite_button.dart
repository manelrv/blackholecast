import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import 'station_row.dart' show toggleFavouriteStation;

/// The favourite heart of the player for the station that plays: filled when it
/// is a favourite, and one tap adds or removes it through the same favourites
/// as the radio library (`radioFavouritesRepositoryProvider`, which syncs).
/// Nothing for an episode.
class PlayerFavouriteStationButton extends ConsumerWidget {
  const PlayerFavouriteStationButton({
    super.key,
    this.compact = false,
    this.buttonKey = const ValueKey('player-station-fav'),
  });

  /// The small button of the desktop columns.
  final bool compact;
  final Key buttonKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final station = ref.watch(
      playbackStructureProvider.select((s) => s.station),
    );
    if (station == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final favourite =
        ref.watch(radioFavouriteIdsProvider).value?.contains(station.id) ??
        false;
    return IconButton(
      key: buttonKey,
      tooltip: favourite
          ? l10n.radioFavouriteRemove(station.name)
          : l10n.radioFavouriteAdd(station.name),
      visualDensity: compact ? VisualDensity.compact : null,
      iconSize: compact ? 20 : null,
      icon: Icon(favourite ? Icons.favorite : Icons.favorite_border),
      onPressed: () => unawaited(
        toggleFavouriteStation(context, ref, station, favourite: favourite),
      ),
    );
  }
}
