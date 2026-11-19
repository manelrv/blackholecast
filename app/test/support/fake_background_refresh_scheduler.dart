import 'package:blackholecast/domain/background_refresh.dart';

/// Counts registrations; can be made to fail.
class FakeBackgroundRefreshScheduler implements BackgroundRefreshScheduler {
  Object? failure;
  int calls = 0;

  @override
  Future<void> ensureScheduled() async {
    calls++;
    final error = failure;
    if (error != null) throw error;
  }
}
