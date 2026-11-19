import 'package:drift_flutter/drift_flutter.dart';

import 'app_database.dart';

/// Name of the device database file (`blackholecast.sqlite`).
const deviceDatabaseName = 'blackholecast';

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
    native: native ?? const DriftNativeOptions(shareAcrossIsolates: true),
  ),
);
