import 'dart:io';
import 'dart:isolate';

import 'package:blackholecast/data/app_storage.dart';
import 'package:blackholecast/data/database/device_database.dart';
import 'package:blackholecast/data/database/linux_database_location.dart';
import 'package:blackholecast/data/database/drift_playback_settings_repository.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';

/// The options must be sendable to the database isolate, so they are built
/// here: the closures capture only [dir] (a closure created inside a test
/// would also capture the databases next to it).
DriftNativeOptions optionsFor(String dir) => DriftNativeOptions(
  databasePath: () async => '$dir/device.sqlite',
  tempDirectoryPath: () async => dir,
  shareAcrossIsolates: true,
);

/// Another isolate, as the background worker is, opening the same file through
/// [openDeviceDatabase].
Future<bool> notifyFlagInOtherIsolate(String dir) => Isolate.run(() async {
  final db = openDeviceDatabase(native: optionsFor(dir));
  try {
    return (await DriftPlaybackSettingsRepository(
      db,
    ).watch().first).notifyNewEpisodes;
  } finally {
    await db.close();
  }
});

/// Real isolates run outside the test's fake event queue: poll.
Future<void> until(bool Function() condition) async {
  final stop = DateTime.now().add(const Duration(seconds: 10));
  while (!condition() && DateTime.now().isBefore(stop)) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  group('deviceDatabaseOptionsFor', () {
    test('Windows keeps the file in the local app data folder, not in '
        'Documents (which the user sees and OneDrive may sync) nor in '
        'Roaming (it is device-local)', () {
      final options = deviceDatabaseOptionsFor(TargetPlatform.windows);
      expect(options.databaseDirectory, appDataDirectory);
      expect(options.shareAcrossIsolates, isTrue);
    });

    test('Linux uses the app data folder, moving an existing file there '
        'first', () {
      final options = deviceDatabaseOptionsFor(TargetPlatform.linux);
      expect(options.databaseDirectory, linuxDeviceDatabaseDirectory);
      expect(options.shareAcrossIsolates, isTrue);
    });

    test('every other platform keeps the default folder, so the databases '
        'that exist stay where they are', () {
      for (final p in TargetPlatform.values) {
        if (p == TargetPlatform.windows || p == TargetPlatform.linux) continue;
        final options = deviceDatabaseOptionsFor(p);
        expect(options.databaseDirectory, isNull, reason: '$p');
        expect(options.shareAcrossIsolates, isTrue, reason: '$p');
      }
    });
  });

  // Both openings live in this one isolate in the first test; in the app they
  // do not.
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('device_db');
  });
  tearDown(() => dir.delete(recursive: true));

  test(
    'two openings share one connection: a write shows in the other',
    () async {
      final options = optionsFor(dir.path);
      final ui = openDeviceDatabase(native: options);
      final worker = openDeviceDatabase(native: options);
      addTearDown(() async {
        await ui.close();
        await worker.close();
      });

      final seen = <PlaybackSettings>[];
      final sub = DriftPlaybackSettingsRepository(ui).watch().listen(seen.add);
      addTearDown(sub.cancel);
      await until(() => seen.isNotEmpty);
      expect(seen.last.notifyNewEpisodes, isFalse);

      await DriftPlaybackSettingsRepository(worker).setNotifyNewEpisodes(true);
      await until(() => seen.last.notifyNewEpisodes);
      expect(seen.last.notifyNewEpisodes, isTrue);
    },
  );

  test('a separate isolate opens an existing database file', () async {
    final ui = openDeviceDatabase(native: optionsFor(dir.path));
    addTearDown(ui.close);
    await DriftPlaybackSettingsRepository(ui).setNotifyNewEpisodes(true);

    expect(await notifyFlagInOtherIsolate(dir.path), isTrue);
  });
}
