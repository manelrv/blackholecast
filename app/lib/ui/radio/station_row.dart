import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/images/cover_cache_manager.dart';
import '../../domain/radio_favourites.dart';
import '../../domain/radio_station.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../search/search_rows.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/language_names.dart';
import 'country_names.dart';

/// A station's logo (its favicon); a radio icon when it has none (the curated
/// stations have none) or the image cannot be loaded.
class StationLogo extends ConsumerWidget {
  const StationLogo({super.key, required this.favicon, required this.size});

  final String? favicon;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).colorScheme;
    final shapes = BhcShapes.of(context);
    final placeholder = Container(
      key: const ValueKey('station-logo-placeholder'),
      width: size,
      height: size,
      color: colors.surfaceContainerHighest,
      child: Icon(Icons.radio, size: size / 2, color: colors.onSurfaceVariant),
    );
    final url = favicon;
    return shapes.clip(
      shapes.row * 0.8,
      child: url == null
          ? placeholder
          : CachedNetworkImage(
              imageUrl: url,
              cacheManager: ref.watch(coverCacheManagerProvider),
              width: size,
              height: size,
              fit: BoxFit.cover,
              maxWidthDiskCache: coverDiskSide,
              maxHeightDiskCache: coverDiskSide,
              placeholder: (_, _) => placeholder,
              errorWidget: (_, _, _) => placeholder,
            ),
    );
  }
}

/// "Spain · Català": the country and the first language of [station], as far
/// as it has them; empty when it has neither.
String stationMeta(BuildContext context, RadioStation station) {
  final locale = Localizations.localeOf(context).languageCode;
  final code = station.countryCode;
  final language = station.languages.isEmpty ? null : station.languages.first;
  return [
    if (code != null) radioCountryName(code, locale),
    if (language != null && language.isNotEmpty) _languageName(language),
  ].join(' · ');
}

String _languageName(String language) {
  final known = languageEndonyms[language.toLowerCase()];
  if (known != null) return known;
  // radio-browser names a language it has no code for in lower case.
  return language[0].toUpperCase() + language.substring(1);
}

/// Adds or removes [station] from the favourites; says so when the station
/// cannot be stored.
Future<void> toggleFavouriteStation(
  BuildContext context,
  WidgetRef ref,
  RadioStation station, {
  required bool favourite,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final l10n = AppLocalizations.of(context);
  final repository = ref.read(radioFavouritesRepositoryProvider);
  try {
    if (favourite) {
      await repository.remove(station.id);
    } else {
      await repository.add(FavouriteStation.of(station));
    }
  } on InvalidFavouriteException {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(l10n.radioFavouriteSaveFailed)));
  }
}

/// A station of the library, the search or the desktop panel: logo, name,
/// "country · language" (or "Live" and the title now playing when it is the
/// station playing), the favourite heart, and [handle] after it. A tap plays
/// it (`stationTapProvider`).
class StationRow extends ConsumerWidget {
  const StationRow({
    super.key,
    required this.station,
    this.compact = false,
    this.handle,
  });

  final RadioStation station;
  final bool compact;

  /// A widget after the heart (the drag handle of the favourites).
  final Widget? handle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final favourite =
        ref.watch(radioFavouriteIdsProvider).value?.contains(station.id) ??
        false;
    final now = ref.watch(
      playbackStateProvider.select((s) {
        final state = s.value;
        final current = state?.station?.id == station.id;
        return (current: current, title: current ? state?.liveTitle : null);
      }),
    );
    final meta = stationMeta(context, station);
    final subtitle = now.current
        ? [l10n.playerLive, ?now.title].join(' · ')
        : meta;
    return SearchHitRow(
      leading: StationLogo(favicon: station.favicon, size: compact ? 40 : 56),
      title: station.name,
      subtitle: subtitle,
      compact: compact,
      onTap: () => ref.read(stationTapProvider)(station),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: ValueKey('station-fav-${station.id}'),
            tooltip: favourite
                ? l10n.radioFavouriteRemove(station.name)
                : l10n.radioFavouriteAdd(station.name),
            icon: Icon(favourite ? Icons.favorite : Icons.favorite_border),
            onPressed: () => unawaited(
              toggleFavouriteStation(
                context,
                ref,
                station,
                favourite: favourite,
              ),
            ),
          ),
          ?handle,
        ],
      ),
    );
  }
}
