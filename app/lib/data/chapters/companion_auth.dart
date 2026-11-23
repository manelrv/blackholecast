import 'dart:convert';

import '../../domain/credential_store.dart';
import 'companion_http.dart';

/// The feed's login for [url] (a file that goes with an episode: chapters,
/// transcript), only when [url] is on the feed's own origin (same scheme, host
/// and port). Null for another origin, without a login, or when the keychain
/// cannot be read (the request then goes without one).
Future<CompanionAuth?> companionAuthFor(
  CredentialStore? store,
  Uri feedUrl,
  Uri url,
) async {
  if (store == null) return null;
  final sameOrigin =
      url.scheme.toLowerCase() == feedUrl.scheme.toLowerCase() &&
      url.host.toLowerCase() == feedUrl.host.toLowerCase() &&
      url.port == feedUrl.port;
  if (!sameOrigin) return null;
  try {
    final login = await store.read(feedUrl);
    if (login == null) return null;
    final token = base64.encode(
      utf8.encode('${login.username}:${login.password}'),
    );
    return CompanionAuth(origin: feedUrl, header: 'Basic $token');
  } catch (_) {
    // The keychain cannot be read: ask without a login.
    return null;
  }
}
