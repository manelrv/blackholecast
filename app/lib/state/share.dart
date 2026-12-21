import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app_info.dart';
import '../data/share/server_share_api.dart';
import '../domain/share_link.dart';
import 'providers.dart';

/// The share routes of our server (`BLACKHOLECAST_API_URL`); without one,
/// sharing fails as unavailable.
final shareApiProvider = Provider<ShareApi>((ref) {
  final server = Uri.tryParse(searchApiUrl.trim());
  if (server == null || server.host.isEmpty) {
    return const UnconfiguredShareApi();
  }
  return ServerShareApi(
    baseUrl: server,
    client: ref.watch(httpClientProvider),
    userAgent: userAgent,
    appToken: searchAppToken,
  );
});

/// Whether the feed may be shared: not My files, not private by its URL
/// ([isShareableFeed]) and without stored credentials. A keychain that cannot
/// say counts as "has credentials", like the Podcast Index submission.
final feedShareableProvider = FutureProvider.autoDispose.family<bool, Uri>((
  ref,
  feedUrl,
) async {
  if (!isShareableFeed(feedUrl)) return false;
  try {
    return await ref.watch(credentialStoreProvider).read(feedUrl) == null;
  } on Object {
    return false;
  }
});
