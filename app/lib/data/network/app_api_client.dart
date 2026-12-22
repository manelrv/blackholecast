import 'dart:convert';

import 'package:http/http.dart' as http;

/// The client of every call to the BlackholeCast API (T9, D57): it adds
/// `X-App-Platform` and `X-App-Build` to requests for [apiBase] under `/v1`
/// and nothing to any other host, and reports what the server answers about
/// the minimum build.
///
/// A `426` whose body has the error code `upgrade_required` calls
/// [onUpgradeRequired]; a `2xx` from the API calls [onServed] (the minimum
/// was lowered, or never applied). Every other answer or failure (other
/// statuses, a `426` with another code, timeouts, no network) is passed on
/// untouched and decides nothing.
class AppApiClient extends http.BaseClient {
  AppApiClient({
    required this._inner,
    required this.apiBase,
    required this.platform,
    required this.build,
    required this.onUpgradeRequired,
    required this.onServed,
  });

  final http.Client _inner;

  /// The API server (`BLACKHOLECAST_API_URL`); null means no server.
  final Uri? apiBase;

  /// `ios`, `android`, `macos`, `windows` or `linux`; null where unknown
  /// (then no header is sent, which the server serves as an unknown build).
  final String? platform;

  /// The build number, digits only.
  final int build;
  final void Function() onUpgradeRequired;
  final void Function() onServed;

  /// The code of the error envelope the server answers with below the minimum.
  static const upgradeRequiredCode = 'upgrade_required';

  bool _isApi(Uri url) {
    final base = apiBase;
    if (base == null || base.host.isEmpty) return false;
    if (url.scheme != base.scheme ||
        url.host.toLowerCase() != base.host.toLowerCase() ||
        url.port != base.port) {
      return false;
    }
    // Repeated slashes in the configured base are collapsed, as the clients
    // that build the URLs from it do not rely on them.
    final prefix = _collapse(base.path).replaceAll(RegExp(r'/+$'), '');
    return _collapse(url.path).startsWith('$prefix/v1/');
  }

  static String _collapse(String path) =>
      path.replaceAll(RegExp(r'/{2,}'), '/');

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!_isApi(request.url)) return _inner.send(request);
    final platform = this.platform;
    if (platform != null) {
      request.headers['X-App-Platform'] = platform;
      request.headers['X-App-Build'] = '$build';
    }
    final response = await _inner.send(request);
    final status = response.statusCode;
    if (status >= 200 && status <= 299) {
      onServed();
      return response;
    }
    if (status != 426) return response;
    // Read the body to tell the code, and hand the caller the same bytes.
    final bytes = await response.stream.toBytes();
    if (_isUpgradeRequired(bytes)) onUpgradeRequired();
    return http.StreamedResponse(
      Stream.value(bytes),
      status,
      contentLength: bytes.length,
      request: response.request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    );
  }

  static bool _isUpgradeRequired(List<int> body) {
    try {
      final json = jsonDecode(utf8.decode(body));
      if (json is! Map) return false;
      final error = json['error'];
      return error is Map && error['code'] == upgradeRequiredCode;
    } on FormatException {
      return false;
    }
  }

  @override
  void close() => _inner.close();
}
