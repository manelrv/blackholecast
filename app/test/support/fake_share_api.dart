import 'dart:async';

import 'package:blackholecast/domain/share_link.dart';

/// Share API double: records the requests and answers with [link], or fails
/// with [error]. While [gate] is set, [create] waits for it.
class FakeShareApi implements ShareApi {
  FakeShareApi({Uri? link})
    : link = link ?? Uri.parse('https://share.blackholecast.com/k3m9x2tqa');

  Uri link;
  Object? error;
  Future<void>? gate;
  final requests = <ShareRequest>[];

  @override
  Future<Uri> create(ShareRequest request) async {
    requests.add(request);
    await gate;
    final failure = error;
    if (failure != null) throw failure;
    return link;
  }
}
