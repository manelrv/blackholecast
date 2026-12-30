import 'package:blackholecast/state/feed_refresh_controller.dart';

/// [RefreshStampStore] in memory, for tests that use the real
/// `FeedRefreshController` provider: no database is opened for the time of
/// the last refresh. [failReads] and [failWrites] make it fail.
class FakeRefreshStampStore implements RefreshStampStore {
  FakeRefreshStampStore([this.value]);

  DateTime? value;
  bool failReads = false;
  bool failWrites = false;

  @override
  Future<DateTime?> read() async {
    if (failReads) throw StateError('read');
    return value;
  }

  @override
  Future<void> write(DateTime at) async {
    if (failWrites) throw StateError('write');
    value = at;
  }
}
