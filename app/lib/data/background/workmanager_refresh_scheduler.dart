import 'package:workmanager/workmanager.dart';

import '../../domain/background_refresh.dart';
import 'background_refresh_entry.dart';

/// Unique name of the periodic refresh. On iOS it is also the
/// `BGTaskSchedulerPermittedIdentifiers` entry in Info.plist and the
/// identifier registered in `AppDelegate.swift`: change all three together.
const backgroundRefreshTask = 'com.blackholecast.app.refresh';

/// How often Android runs the refresh (iOS decides by itself; the value is
/// only a hint there).
const backgroundRefreshFrequency = Duration(hours: 1);

/// [BackgroundRefreshScheduler] over `workmanager`: a periodic WorkManager job
/// on Android (needs a network connection and a battery that is not low) and a
/// BGAppRefreshTask on iOS (the system weighs the battery by itself).
class WorkmanagerRefreshScheduler implements BackgroundRefreshScheduler {
  WorkmanagerRefreshScheduler({Workmanager? workmanager})
    : _workmanager = workmanager ?? Workmanager();

  final Workmanager _workmanager;

  @override
  Future<void> ensureScheduled() async {
    await _workmanager.initialize(backgroundRefreshDispatcher);
    // Registered on every start, with no "already scheduled" check: the iOS
    // adapter does not support `isScheduledByUniqueName` (it throws). Android
    // updates the existing job (`update`: new constraints reach jobs scheduled
    // by older versions, and the period is not restarted); iOS replaces the
    // pending request with the same identifier, which moves its
    // earliest-begin date forward. An app that is opened often refreshes in
    // the foreground anyway.
    await _workmanager.registerPeriodicTask(
      backgroundRefreshTask,
      backgroundRefreshTask,
      frequency: backgroundRefreshFrequency,
      existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
      constraints: Constraints(
        networkType: NetworkType.connected,
        requiresBatteryNotLow: true,
      ),
    );
  }
}
