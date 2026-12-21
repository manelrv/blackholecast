import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app_info.dart';
import '../data/share/server_share_api.dart';
import '../domain/share_link.dart';
import 'providers.dart';

/// Share links behind our server (`BLACKHOLECAST_API_URL`); without one,
/// every call fails as not configured.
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

/// Share links opened with the app from outside; the platform channel in the
/// app (`bootstrap.dart`), none in tests.
final incomingShareSourceProvider = Provider<IncomingShareSource>(
  (ref) => const NoIncomingShareSource(),
);
