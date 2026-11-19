import 'package:blackholecast/domain/auto_downloader.dart';

/// Records [run] calls; downloads nothing.
class FakeAutoDownloader implements AutoDownloader {
  var runCalls = 0;
  Object? failure;
  var disposed = false;

  @override
  Future<void> run() async {
    runCalls++;
    final error = failure;
    if (error != null) throw error;
  }

  @override
  Future<void> dispose() async => disposed = true;
}
