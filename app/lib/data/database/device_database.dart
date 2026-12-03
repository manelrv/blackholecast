import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;

import '../app_storage.dart';
import 'app_database.dart';
import 'linux_database_location.dart';

/// Name of the device database file (`blackholecast.sqlite`).
const deviceDatabaseName = 'blackholecast';

/// The options of the device database on [platform]: one SQLite connection
/// shared across isolates, in drift's default folder (the documents folder),
/// except on Linux, where new installs use the app data folder and an
/// existing documents file stays where it is, never moved
/// ([linuxDeviceDatabaseDirectory]), and on Windows, where that is the folder the user sees, backs up and
/// OneDrive may sync: there the file lives in the local app data folder
/// (`appDataDirectory`, not Roaming: it is device-local), next to the
/// downloads and transcripts.
DriftNativeOptions deviceDatabaseOptionsFor(TargetPlatform platform) =>
    DriftNativeOptions(
      shareAcrossIsolates: true,
      databaseDirectory: switch (platform) {
        TargetPlatform.windows => appDataDirectory,
        TargetPlatform.linux => linuxDeviceDatabaseDirectory,
        _ => null,
      },
    );

/// Opens the device database.
///
/// The UI isolate and the background refresh worker (another isolate, S8) both
/// open it with `shareAcrossIsolates`: they then talk to one SQLite
/// connection hosted by a single database isolate, so two writers never fight
/// over the file and the UI's streams see what the worker stored. [native]
/// replaces the options in tests.
AppDatabase openDeviceDatabase({DriftNativeOptions? native}) => AppDatabase(
  driftDatabase(
    name: deviceDatabaseName,
    native: native ?? deviceDatabaseOptionsFor(defaultTargetPlatform),
  ),
);
