import 'package:flutter/foundation.dart'
    show TargetPlatform, ValueNotifier, defaultTargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../app/app_info.dart';
import '../data/network/app_api_client.dart';
import '../domain/announcements.dart' show announcementPlatformName;
import 'providers.dart';

/// The one process-level "update required" value (T9, D57). Created before
/// the widgets (in `bootstrapAudio`, shared through an override) so the paths
/// that run outside them, the car's radio browsing, feed the same block as
/// every other call. Tests get a fresh one per container.
final updateRequiredFlagProvider = Provider<ValueNotifier<bool>>((ref) {
  final flag = ValueNotifier<bool>(false);
  ref.onDispose(flag.dispose);
  return flag;
});

/// Whether our server refused this build (`426 upgrade_required`): the whole
/// app is then replaced by the update screen. Memory only: a restart starts
/// unblocked and the next refused call blocks again, so being offline never
/// blocks (D10). A served answer from the API lifts it. It follows
/// [updateRequiredFlagProvider].
class UpdateRequiredNotifier extends Notifier<bool> {
  @override
  bool build() {
    final flag = ref.read(updateRequiredFlagProvider);
    void follow() => state = flag.value;
    flag.addListener(follow);
    ref.onDispose(() => flag.removeListener(follow));
    return flag.value;
  }

  void require() => ref.read(updateRequiredFlagProvider).value = true;

  void clear() => ref.read(updateRequiredFlagProvider).value = false;
}

final updateRequiredProvider = NotifierProvider<UpdateRequiredNotifier, bool>(
  UpdateRequiredNotifier.new,
);

/// The running platform; tests override it.
final appPlatformProvider = Provider<TargetPlatform>(
  (ref) => defaultTargetPlatform,
);

/// [inner] as the client of our server: adds the platform and build headers
/// to requests for [apiBase] under `/v1` (never to another host); a
/// `426 upgrade_required` sets [updateRequired] and a served answer clears it.
http.Client apiClientOver(
  http.Client inner, {
  required Uri? apiBase,
  required TargetPlatform platform,
  required ValueNotifier<bool> updateRequired,
}) => AppApiClient(
  inner: inner,
  apiBase: apiBase,
  platform: announcementPlatformName(platform.name),
  build: appBuild,
  onUpgradeRequired: () => updateRequired.value = true,
  onServed: () {
    if (updateRequired.value) updateRequired.value = false;
  },
);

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
    updateRequired: ref.watch(updateRequiredFlagProvider),
  ),
);
