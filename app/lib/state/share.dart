import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app_info.dart';
import '../data/share/server_share_api.dart';
import '../domain/share_link.dart';
import 'providers.dart';
import 'update_required.dart';

/// Creating links uses the server of the build (`BLACKHOLECAST_API_URL`);
/// without one, sharing fails as unavailable. Resolving a link never does: it
/// reads the share host.
final shareApiProvider = Provider<ShareApi>((ref) {
  final server = Uri.tryParse(searchApiUrl.trim());
  return ServerShareApi(
    baseUrl: server == null || server.host.isEmpty ? null : server,
    client: ref.watch(apiHttpClientProvider),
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
