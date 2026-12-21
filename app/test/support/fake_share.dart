import 'package:blackholecast/domain/share_link.dart';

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
