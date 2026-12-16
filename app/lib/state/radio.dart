import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app_info.dart';
import '../data/radio/radio_api.dart';
import '../data/radio/radio_country_store.dart';
import '../data/radio/server_radio_api.dart';
import '../domain/radio_station.dart';
import 'providers.dart';

/// The radio catalogue behind our server (`BLACKHOLECAST_API_URL`); without
/// one, every call fails as not configured and the shelves say radio is not
/// available.
final radioApiProvider = Provider<RadioApi>((ref) {
  final server = Uri.tryParse(searchApiUrl.trim());
  if (server == null || server.host.isEmpty) {
    return const UnconfiguredRadioApi();
  }
  return ServerRadioApi(
    baseUrl: server,
    client: ref.watch(httpClientProvider),
    userAgent: userAgent,
    appToken: searchAppToken,
  );
});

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
