import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../app/app_info.dart';
import '../data/network/app_api_client.dart';
import '../domain/announcements.dart' show announcementPlatformName;
import 'providers.dart';

/// Whether our server refused this build (`426 upgrade_required`, T9, D57):
/// the whole app is then replaced by the update screen. Memory only: a restart
/// starts unblocked and the next refused call blocks again, so being offline
/// never blocks (D10). A served answer from the API lifts it.
class UpdateRequiredNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void require() => state = true;

  void clear() => state = false;
}

final updateRequiredProvider = NotifierProvider<UpdateRequiredNotifier, bool>(
  UpdateRequiredNotifier.new,
);

/// The running platform; tests override it.
final appPlatformProvider = Provider<TargetPlatform>(
  (ref) => defaultTargetPlatform,
);

/// [inner] as the client of our server: adds the platform and build headers
/// to requests for `BLACKHOLECAST_API_URL` under `/v1` (never to another
/// host) and reports `426 upgrade_required` and served answers.
http.Client apiClientOver(
  http.Client inner, {
  required Uri? apiBase,
  required TargetPlatform platform,
  void Function() onUpgradeRequired = _ignore,
  void Function() onServed = _ignore,
}) => AppApiClient(
  inner: inner,
  apiBase: apiBase,
  platform: announcementPlatformName(platform.name),
  build: appBuild,
  onUpgradeRequired: onUpgradeRequired,
  onServed: onServed,
);

void _ignore() {}

/// Our server (`BLACKHOLECAST_API_URL`); tests override it.
final apiBaseUrlProvider = Provider<Uri?>(
  (ref) => Uri.tryParse(searchApiUrl.trim()),
);

/// The one client for every call to our server (search, discover, radio,
/// announcements, shares, accounts, sync, transcripts); the other providers
/// keep [httpClientProvider]. It feeds [updateRequiredProvider].
final apiHttpClientProvider = Provider<http.Client>(
  (ref) => apiClientOver(
    ref.watch(httpClientProvider),
    apiBase: ref.watch(apiBaseUrlProvider),
    platform: ref.watch(appPlatformProvider),
    onUpgradeRequired: () =>
        ref.read(updateRequiredProvider.notifier).require(),
    onServed: () {
      if (ref.read(updateRequiredProvider)) {
        ref.read(updateRequiredProvider.notifier).clear();
      }
    },
  ),
);
