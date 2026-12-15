import 'package:blackholecast/data/background/workmanager_refresh_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workmanager/workmanager.dart';
import 'package:workmanager_apple/workmanager_apple.dart';

/// Records what the scheduler asks the platform for. It extends a real
/// adapter because `Workmanager()` replaces any other platform instance; the
/// constraints are platform-independent arguments.
class _RecordingPlatform extends WorkmanagerApple {
  Constraints? constraints;
  ExistingPeriodicWorkPolicy? policy;
  Duration? frequency;

  @override
  Future<void> initialize(
    Function callbackDispatcher, {
    bool isInDebugMode = false,
  }) async {}

  @override
  Future<void> registerPeriodicTask(
    String uniqueName,
    String taskName, {
    Duration? frequency,
    Duration? flexInterval,
    Map<String, dynamic>? inputData,
    Duration? initialDelay,
    Constraints? constraints,
    ExistingPeriodicWorkPolicy? existingWorkPolicy,
    BackoffPolicy? backoffPolicy,
    Duration? backoffPolicyDelay,
    String? tag,
    ForegroundServiceConfig? foregroundServiceConfig,
  }) async {
    this.constraints = constraints;
    policy = existingWorkPolicy;
    this.frequency = frequency;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the refresh needs a network and a battery that is not low', () async {
    final previous = WorkmanagerPlatform.instance;
    final platform = _RecordingPlatform();
    WorkmanagerPlatform.instance = platform;
    addTearDown(() => WorkmanagerPlatform.instance = previous);

    await WorkmanagerRefreshScheduler().ensureScheduled();

    expect(platform.constraints?.networkType, NetworkType.connected);
    expect(platform.constraints?.requiresBatteryNotLow, isTrue);
    expect(platform.frequency, backgroundRefreshFrequency);
    // Installed apps already have the job: `update` gives it the new
    // constraints without restarting its period (`keep` would ignore them).
    expect(platform.policy, ExistingPeriodicWorkPolicy.update);
  });
}
