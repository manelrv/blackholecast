import 'package:blackholecast/domain/share_link.dart';

/// Share API double: answers from [records] by code (a code not listed is
/// unknown) or throws [failure]; records the codes asked.
class FakeShareApi implements ShareApi {
  final records = <String, SharedItem>{};
  Object? failure;
  final asked = <String>[];

  @override
  Future<SharedItem?> byCode(String code) async {
    asked.add(code);
    if (failure != null) throw failure!;
    return records[code];
  }
}

/// Incoming-link double: [pending] arrives when the app starts listening (a
/// cold start) and is then cleared; [open] is a link opened while running.
class FakeIncomingShareSource implements IncomingShareSource {
  FakeIncomingShareSource({List<ShareLink>? pending}) : pending = pending ?? [];

  final List<ShareLink> pending;
  int listenCalls = 0;
  void Function(ShareLink)? _onLink;

  @override
  void listen(void Function(ShareLink link) onLink) {
    listenCalls++;
    _onLink = onLink;
    final first = List.of(pending);
    pending.clear();
    first.forEach(onLink);
  }

  void open(ShareLink link) => _onLink!(link);
}
