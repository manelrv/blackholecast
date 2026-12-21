import 'dart:async';

import 'package:blackholecast/domain/share_link.dart';

/// Share API double.
///
/// [create] records the requests and answers with [link], or fails with
/// [error]; while [gate] is set it waits for it. [byCode] answers from
/// [records] by code (a code not listed is unknown) or throws [failure], and
/// records the codes asked.
class FakeShareApi implements ShareApi {
  FakeShareApi({Uri? link})
    : link = link ?? Uri.parse('https://share.blackholecast.com/k3m9x2tqa');

  Uri link;
  Object? error;
  Future<void>? gate;
  final requests = <ShareRequest>[];

  final records = <String, SharedItem>{};
  Object? failure;
  final asked = <String>[];

  @override
  Future<Uri> create(ShareRequest request) async {
    requests.add(request);
    await gate;
    final failure = error;
    if (failure != null) throw failure;
    return link;
  }

  @override
  Future<SharedItem?> byCode(String code) async {
    asked.add(code);
    if (failure != null) throw failure!;
    return records[code];
  }
}
