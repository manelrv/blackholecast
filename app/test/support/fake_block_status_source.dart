import 'package:blackholecast/domain/block_status.dart';

/// [BlockStatusSource] that answers [notice] and counts the questions.
class FakeBlockStatusSource implements BlockStatusSource {
  FakeBlockStatusSource([this.notice]);

  BlockNotice? notice;
  int asked = 0;

  @override
  Future<BlockNotice?> current() async {
    asked++;
    return notice;
  }
}
