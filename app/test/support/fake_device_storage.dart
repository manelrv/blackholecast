import 'package:blackholecast/data/transcription/device_storage.dart';

/// In-memory [DeviceStorage]: the test sets the free space and reads what was
/// excluded from backup.
class FakeDeviceStorage implements DeviceStorage {
  /// Free bytes reported; null means unknown.
  int? free = 1 << 40;

  final excluded = <String>[];

  @override
  Future<int?> freeSpace(String path) async => free;

  @override
  Future<void> excludeFromBackup(String path) async => excluded.add(path);
}
