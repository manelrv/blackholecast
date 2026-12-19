import 'package:http/http.dart' as http;

import '../../domain/announcements.dart';
import '../api/generated/exports.dart' as api;
import '../search/search_http.dart';

/// `GET /v1/announcements` with the app token, like the Discover calls. No
/// account and nothing that identifies the user. Any failure throws; the
/// controller ignores it (S6).
class ServerAnnouncementsApi implements AnnouncementsApi {
  ServerAnnouncementsApi({
    required this.baseUrl,
    required this._client,
    required this._userAgent,
    this.timeout = const Duration(seconds: 5),
    this.appToken = '',
  });

  final Uri baseUrl;
  final Duration timeout;

  /// Sent as `X-App-Token` only when non-empty; never logged.
  final String appToken;
  final http.Client _client;
  final String _userAgent;

  @override
  bool get configured => true;

  @override
  Future<List<AppAnnouncement>> fetch({
    String? platform,
    int? build,
    String? lang,
  }) async {
    final base = baseUrl.path.replaceAll(RegExp(r'/+$'), '');
    final query = {
      'platform': ?platform,
      'build': ?build?.toString(),
      'lang': ?lang,
    };
    final json = await getJson(
      _client,
      baseUrl.replace(
        path: '$base/v1/announcements',
        queryParameters: query.isEmpty ? null : query,
      ),
      userAgent: _userAgent,
      timeout: timeout,
      followRedirects: false,
      extraHeaders: {if (appToken.isNotEmpty) 'X-App-Token': appToken},
    );
    final response = api.AnnouncementsResponse.fromJson(
      json! as Map<String, Object?>,
    );
    return [
      for (final a in response.announcements)
        AppAnnouncement(
          id: a.id,
          kind: AnnouncementKind.parse(a.kind),
          critical: a.critical,
          title: a.title,
          body: a.body,
          link: a.link,
          startsAt: a.startsAt,
          endsAt: a.endsAt,
        ),
    ];
  }
}
