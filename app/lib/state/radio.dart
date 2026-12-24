import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart'
    show ValueNotifier, defaultTargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../app/app_info.dart';
import '../data/database/app_database.dart';
import '../data/database/drift_radio_favourites_repository.dart';
import '../data/player/radio_browse_source.dart';
import '../data/radio/last_station_store.dart';
import '../data/radio/library_section_store.dart';
import '../data/radio/radio_api.dart';
import '../data/radio/radio_country_store.dart';
import '../data/radio/server_radio_api.dart';
import '../domain/last_station.dart';
import '../domain/radio_station.dart';
import 'providers.dart';
import 'update_required.dart';

/// The radio catalogue behind our server (`BLACKHOLECAST_API_URL`); without
/// one, every call fails as not configured and the shelves say radio is not
/// available.
final radioApiProvider = Provider<RadioApi>(
  (ref) => buildRadioApi(ref.watch(apiHttpClientProvider)),
);

/// The radio catalogue over [client]; see [radioApiProvider].
RadioApi buildRadioApi(http.Client client) {
  final server = Uri.tryParse(searchApiUrl.trim());
  if (server == null || server.host.isEmpty) {
    return const UnconfiguredRadioApi();
  }
  return ServerRadioApi(
    baseUrl: server,
    client: client,
    userAgent: userAgent,
    appToken: searchAppToken,
  );
}

/// The stations of the car's Library tab (D52, S5), outside Riverpod: the
/// audio handler is built before the container. Favourites are the user's
/// (`radioFavouritesProvider`'s data); featured are the ones of the chosen
/// country (else the device's, as `radioCountryProvider` decides) in the app
/// language, asked from the server only when the car opens Destacadas or
/// plays one of them. [language] is the app language code. Null without a
/// configured radio catalogue ([UnconfiguredRadioApi]): the car's Library is
/// then the podcasts alone. [api] is the catalogue (default: the app's).
RadioBrowseSource? buildRadioBrowseSource({
  required AppDatabase db,
  required http.Client client,
  required String Function() language,
  RadioApi? api,
  ValueNotifier<bool>? updateRequired,
}) {
  // Outside the widgets (the car): the same block as every other call, through
  // the process-level [updateRequired] that `bootstrapAudio` shares.
  api ??= buildRadioApi(
    apiClientOver(
      client,
      apiBase: Uri.tryParse(searchApiUrl.trim()),
      platform: defaultTargetPlatform,
      updateRequired: updateRequired ?? ValueNotifier<bool>(false),
    ),
  );
  if (api is UnconfiguredRadioApi) return null;
  final catalogue = api;
  final favourites = DriftRadioFavouritesRepository(db);
  final store = SettingsRadioCountryStore(db);
  return DefaultRadioBrowseSource(
    favourites: () async => [
      for (final f in await favourites.watchAll().first) f.toStation(),
    ],
    featured: () async {
      final lang = language();
      final country =
          await store.read() ??
          defaultRadioCountry(
            PlatformDispatcher.instance.locale.countryCode,
            lang,
          );
      return catalogue.featured(country: country, language: lang);
    },
    changes: favourites.watchAll().map((_) {}),
  );
}

/// The region of the device (`ES`), null when it has none. Tests override it.
final deviceRegionProvider = Provider<String?>(
  (ref) => PlatformDispatcher.instance.locale.countryCode,
);

/// Where the chosen country is kept: the device's settings table.
final radioCountryStoreProvider = Provider<RadioCountryStore>(
  (ref) => SettingsRadioCountryStore(ref.watch(databaseProvider)),
);

/// The country to show when none was chosen: the device region; a device
/// with none gets Spain for Spanish and Catalan and the United States
/// otherwise. [languageCode] is the app language.
String defaultRadioCountry(String? region, String languageCode) {
  final code = region?.toUpperCase();
  if (code != null && isCountryCode(code)) return code;
  return languageCode == 'es' || languageCode == 'ca' ? 'ES' : 'US';
}

/// The country of the radio shelves: the one the user chose (kept on the
/// device), else [defaultRadioCountry].
final radioCountryProvider =
    AsyncNotifierProvider<RadioCountryNotifier, String>(
      RadioCountryNotifier.new,
    );

class RadioCountryNotifier extends AsyncNotifier<String> {
  @override
  Future<String> build() async {
    final stored = await ref.watch(radioCountryStoreProvider).read();
    return stored ??
        defaultRadioCountry(
          ref.watch(deviceRegionProvider),
          PlatformDispatcher.instance.locale.languageCode,
        );
  }

  /// Chooses [code] (upper case ISO 3166-1 alpha-2) and keeps it.
  Future<void> choose(String code) async {
    if (!isCountryCode(code)) return;
    state = AsyncData(code);
    await ref.read(radioCountryStoreProvider).write(code);
  }
}

/// Where the last Library section is kept: the device's settings table.
final librarySectionStoreProvider = Provider<LibrarySectionStore>(
  (ref) => SettingsLibrarySectionStore(ref.watch(databaseProvider)),
);

/// The Library section (Podcasts | Radio): the one the user left open (kept on
/// the device), Podcasts when none or an unknown value is stored.
final librarySectionProvider =
    AsyncNotifierProvider<LibrarySectionNotifier, LibrarySection>(
      LibrarySectionNotifier.new,
    );

class LibrarySectionNotifier extends AsyncNotifier<LibrarySection> {
  @override
  Future<LibrarySection> build() async =>
      await ref.watch(librarySectionStoreProvider).read() ??
      LibrarySection.podcasts;

  /// Shows [section] and keeps it.
  Future<void> choose(LibrarySection section) async {
    state = AsyncData(section);
    await ref.read(librarySectionStoreProvider).write(section);
  }
}

/// A failed ask is not repeated by the provider: the shelf says so and offers
/// Try again (Riverpod would otherwise retry on its own, with growing waits,
/// and keep showing the spinner meanwhile).
Duration? _noRetry(int count, Object error) => null;

/// What a featured shelf is asked for.
typedef RadioShelf = ({String country, String language});

/// The featured stations of a country with the app language first. Not kept
/// when nobody shows it; `ref.invalidate` asks again (Retry, pull to refresh).
final radioFeaturedProvider = FutureProvider.autoDispose
    .family<List<RadioStation>, RadioShelf>(
      (ref, shelf) => ref
          .watch(radioApiProvider)
          .featured(country: shelf.country, language: shelf.language),
      retry: _noRetry,
    );

/// How long the search waits after the last change of the text before it asks
/// the server. Tests override it.
final radioSearchDebounceProvider = Provider<Duration>(
  (ref) => const Duration(milliseconds: 400),
);

/// The shortest and longest text searched (the server takes 1 to 200).
const radioSearchMinLength = 2;
const radioSearchMaxLength = 200;

/// The stations found for [query] in the whole catalogue (not only the chosen
/// country). A text that changes again within the debounce asks nothing (the
/// provider of the old text is dropped first).
final radioSearchProvider = FutureProvider.autoDispose
    .family<List<RadioStation>, String>((ref, query) async {
      final text = query.trim();
      if (text.length < radioSearchMinLength ||
          text.length > radioSearchMaxLength) {
        return const [];
      }
      var dropped = false;
      ref.onDispose(() => dropped = true);
      final wait = ref.read(radioSearchDebounceProvider);
      if (wait > Duration.zero) await Future<void>.delayed(wait);
      if (dropped) return const [];
      return ref.read(radioApiProvider).search(text);
    }, retry: _noRetry);

/// Where the last station played is kept. Nothing is kept by default (so a
/// widget that only shows the mini player opens no database); `bootstrapAudio`
/// overrides it with the device's settings table.
final lastStationStoreProvider = Provider<LastStationStore>(
  (ref) => const NoLastStationStore(),
);

/// The station that played last (D49, S4.8), the synced setting
/// `last_station` (S4.8.1): a station that played on another device shows here
/// once it syncs; null when none, when the stored value is not a valid
/// snapshot, or when the store cannot be read.
final lastStationProvider =
    AsyncNotifierProvider<LastStationNotifier, LastStation?>(
      LastStationNotifier.new,
    );

class LastStationNotifier extends AsyncNotifier<LastStation?> {
  @override
  Future<LastStation?> build() async {
    final store = ref.watch(lastStationStoreProvider);
    // A change the store did not come from here (a sync pulled another
    // device's station or clear): read it again, in order with the rest.
    final sub = store.changes.listen((_) => unawaited(_reload(store)));
    ref.onDispose(sub.cancel);
    try {
      return await store.read();
    } on Object {
      return null;
    }
  }

  Future<void> _reload(LastStationStore store) => _enqueue(() async {
    await future;
    try {
      state = AsyncData(await store.read());
    } on Object {
      // Keeps what it shows.
    }
  });

  // Record and clear run one after another, each against the state the ones
  // before it left, so a read still pending never decides a later change.
  Future<void> _queue = Future<void>.value();

  Future<void> _enqueue(Future<void> Function() operation) =>
      _queue = _queue.then((_) => operation());

  /// Keeps [station] as the one that played last, as of now.
  Future<void> record(RadioStation station, {bool persist = true}) =>
      _enqueue(() async {
        await future;
        final last = LastStation(station, DateTime.now());
        state = AsyncData(last);
        if (!persist) return;
        try {
          await ref.read(lastStationStoreProvider).write(last);
        } on Object {
          // Kept in memory; the next play tries again.
        }
      });

  /// Forgets the station: an episode played after it. Always asks the store,
  /// which stamps a fresh clear each time (it must also beat a station another
  /// device recorded that this one has not pulled yet).
  Future<void> clear({bool persist = true}) => _enqueue(() async {
    await future;
    state = const AsyncData(null);
    if (!persist) return;
    try {
      await ref.read(lastStationStoreProvider).clear();
    } on Object {
      // Stored but not shown; the next launch offers it again.
    }
  });
}

/// The station the mini player offers when nothing is loaded (S4.8): the
/// last one played, when a station was the last item playing (an episode that
/// loads after it clears it); null otherwise, and then D49 shows its episode.
final resumeStationProvider = Provider<RadioStation?>(
  (ref) => ref.watch(lastStationProvider).value?.station,
);

/// Keeps [lastStationProvider] current: a station that loads becomes the last
/// item played; an episode that loads after it replaces it. Watched by the
/// shell.
final lastStationTrackerProvider = Provider<void>((ref) {
  final player = ref.watch(episodePlayerProvider);
  final notifier = ref.read(lastStationProvider.notifier);
  final persist = !ref.watch(playbackRecordsLastStationProvider);
  final observer = LastStationObserver(player.state);
  final sub = player.states.listen((s) {
    final change = observer.observe(s);
    if (change == null) return;
    final station = change.station;
    if (station != null) {
      unawaited(notifier.record(station, persist: persist));
    } else {
      unawaited(notifier.clear(persist: persist));
    }
  });
  ref.onDispose(sub.cancel);
});

/// The audio handler records the last station itself (it runs without the
/// phone UI: a station started from Android Auto), so the shell tracker only
/// keeps the in-memory state and writes nothing twice. `bootstrapAudio`
/// overrides it with true when the handler is up; false (the default) leaves
/// the writes to the tracker.
final playbackRecordsLastStationProvider = Provider<bool>((ref) => false);
