import 'dart:async';

import 'package:http/http.dart' as http;

import '../../domain/block_status.dart';

/// Where the status file is published (S3 of
/// `odd/tasks/laliga-block-notice.md`): a branch of the repository, outside
/// Cloudflare.
const blockStatusUrl =
    'https://raw.githubusercontent.com/manelrv/blackholecast/block-status/'
    'status.json';

/// [BlockStatusSource] that reads [blockStatusUrl]: a plain GET with only the
/// app's User-Agent (no token, no account data), a short [timeout], at most
/// one fetch per [minInterval]. The last answer (also "no block") is kept in
/// memory only.
class HttpBlockStatusSource implements BlockStatusSource {
  HttpBlockStatusSource({
    required this.client,
    required this.userAgent,
    DateTime Function()? now,
    this.timeout = const Duration(seconds: 5),
    this.minInterval = const Duration(minutes: 5),
  }) : _now = now ?? DateTime.now;

  final http.Client client;
  final String userAgent;
  final Duration timeout;
  final Duration minInterval;
  final DateTime Function() _now;

  DateTime? _fetchedAt;
  BlockNotice? _last;
  Future<BlockNotice?>? _inFlight;

  @override
  Future<BlockNotice?> current() {
    final running = _inFlight;
    if (running != null) return running;
    final at = _fetchedAt;
    if (at != null && _now().difference(at) < minInterval) {
      return Future.value(_last);
    }
    return _inFlight = _fetch().whenComplete(() => _inFlight = null);
  }

  Future<BlockNotice?> _fetch() async {
    _fetchedAt = _now();
    try {
      final response = await client
          .get(
            Uri.parse(blockStatusUrl),
            headers: {'User-Agent': userAgent, 'Accept': 'application/json'},
          )
          .timeout(timeout);
      _last = response.statusCode == 200
          ? parseBlockStatus(response.body, _now())
          : null;
    } catch (_) {
      _last = null;
    }
    return _last;
  }
}
