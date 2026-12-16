import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/network_status.dart';
import '../../domain/radio_favourites.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../../state/radio.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import 'country_names.dart';
import 'country_picker.dart';
import 'station_row.dart';

/// The line for radio that did not answer: the device has no connection
/// ("offline"), or the server could not give stations (switched off, the
/// catalogue did not answer, not configured).
String radioErrorMessage(AppLocalizations l10n, {required bool offline}) =>
    offline ? l10n.radioOffline : l10n.radioUnavailable;

/// The Radio side of the Library (S4.1): the favourite stations in the
/// user's order (drag to reorder; the heart removes), then the featured
/// stations of the chosen country with the country button. The favourites
/// come from the local snapshot, so they show offline; the featured shelf
/// says radio is unavailable or offline, with Try again. [leading] are the
/// slivers above (the Library's header and its Podcasts | Radio switch).
class RadioLibraryBody extends ConsumerWidget {
  const RadioLibraryBody({super.key, required this.leading});

  final List<Widget> leading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final language = Localizations.localeOf(context).languageCode;
    final favourites =
        ref.watch(radioFavouritesProvider).value ?? const <FavouriteStation>[];
    final country = ref.watch(radioCountryProvider).value;
    final shelf = country == null
        ? null
        : (country: country, language: language);
    return RefreshIndicator(
      onRefresh: () async {
        if (shelf == null) return;
        ref.invalidate(radioFeaturedProvider(shelf));
        try {
          await ref.read(radioFeaturedProvider(shelf).future);
        } on Object {
          // The shelf shows the failure.
        }
      },
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          ...leading,
          if (favourites.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: _Header(
                key: const ValueKey('radio-favourites-header'),
                title: l10n.radioFavouritesHeader(favourites.length),
              ),
            ),
            _FavouriteList(favourites: favourites),
          ],
          SliverToBoxAdapter(
            child: _Header(
              key: const ValueKey('radio-featured-header'),
              title: l10n.radioFeaturedHeader,
              trailing: country == null
                  ? null
                  : _CountryButton(country: country),
            ),
          ),
          if (shelf == null)
            const SliverToBoxAdapter(child: _Progress())
          else
            _Featured(shelf: shelf),
          const SliverToBoxAdapter(child: SizedBox(height: BhcSpacing.xl)),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({super.key, required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsetsDirectional.fromSTEB(
      BhcSpacing.edge,
      20,
      trailing == null ? BhcSpacing.edge : BhcSpacing.sm,
      4,
    ),
    child: Row(
      children: [
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.titleLarge),
        ),
        ?trailing,
      ],
    ),
  );
}

class _Progress extends StatelessWidget {
  const _Progress();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.all(BhcSpacing.xl),
    child: Center(
      child: SizedBox.square(
        dimension: 24,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
    ),
  );
}

/// The favourites, reordered by their drag handles.
class _FavouriteList extends ConsumerWidget {
  const _FavouriteList({required this.favourites});

  final List<FavouriteStation> favourites;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final muted = BhcColors.of(context).muted;
    return SliverReorderableList(
      itemCount: favourites.length,
      onReorderItem: (from, to) {
        if (to == from) return;
        unawaited(
          ref
              .read(radioFavouritesRepositoryProvider)
              .move(favourites[from].id, to),
        );
      },
      itemBuilder: (context, i) {
        final favourite = favourites[i];
        return StationRow(
          key: ValueKey('favourite-${favourite.id}'),
          station: favourite.toStation(),
          handle: favourites.length < 2
              ? null
              : ReorderableDragStartListener(
                  index: i,
                  child: Padding(
                    padding: const EdgeInsets.all(BhcSpacing.sm),
                    child: Icon(
                      Icons.drag_handle,
                      color: muted,
                      semanticLabel: l10n.queueReorder,
                    ),
                  ),
                ),
        );
      },
    );
  }
}

class _CountryButton extends ConsumerWidget {
  const _CountryButton({required this.country});

  final String country;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final language = Localizations.localeOf(context).languageCode;
    return Tooltip(
      message: l10n.radioCountryChange,
      child: TextButton.icon(
        key: const ValueKey('radio-country'),
        icon: const Icon(Icons.arrow_drop_down),
        iconAlignment: IconAlignment.end,
        label: Text(radioCountryName(country, language)),
        onPressed: () async {
          final chosen = await showRadioCountryPicker(
            context,
            current: country,
          );
          if (chosen != null) {
            await ref.read(radioCountryProvider.notifier).choose(chosen);
          }
        },
      ),
    );
  }
}

/// The featured stations of [shelf]; the failure with Try again.
class _Featured extends ConsumerWidget {
  const _Featured({required this.shelf});

  final RadioShelf shelf;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final featured = ref.watch(radioFeaturedProvider(shelf));
    final stations = featured.value;
    if (stations != null) {
      if (stations.isEmpty) {
        return SliverToBoxAdapter(
          child: _Note(
            key: const ValueKey('radio-featured-empty'),
            text: l10n.radioFeaturedEmpty(
              radioCountryName(
                shelf.country,
                Localizations.localeOf(context).languageCode,
              ),
            ),
          ),
        );
      }
      return SliverList.builder(
        itemCount: stations.length,
        itemBuilder: (context, i) => StationRow(
          key: ValueKey('featured-${stations[i].id}'),
          station: stations[i],
        ),
      );
    }
    if (featured.hasError) {
      final offline = ref.watch(networkTypeProvider).value == NetworkType.none;
      return SliverToBoxAdapter(
        child: _Note(
          key: const ValueKey('radio-featured-error'),
          text: radioErrorMessage(l10n, offline: offline),
          retry: () => ref.invalidate(radioFeaturedProvider(shelf)),
        ),
      );
    }
    return const SliverToBoxAdapter(
      child: KeyedSubtree(
        key: ValueKey('radio-featured-loading'),
        child: _Progress(),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({super.key, required this.text, this.retry});

  final String text;
  final VoidCallback? retry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(
      horizontal: BhcSpacing.edge,
      vertical: BhcSpacing.sm,
    ),
    child: Row(
      children: [
        Expanded(
          child: Text(
            text,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: BhcColors.of(context).muted),
          ),
        ),
        if (retry != null)
          TextButton(
            key: const ValueKey('radio-retry'),
            onPressed: retry,
            child: Text(AppLocalizations.of(context).radioRetry),
          ),
      ],
    ),
  );
}
