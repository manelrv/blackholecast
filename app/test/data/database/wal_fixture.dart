import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_playback_settings_repository.dart';
import 'package:drift/native.dart';

const filename = 'blackholecast.sqlite';
File dbFile(Directory dir, [String suffix = '']) =>
    File('${dir.path}/$filename$suffix');

/// Leaves in [dir] a database with a committed transaction that is only in
/// its `-wal` (never checkpointed), as a process that did not close it
/// cleanly leaves it: the committed flag is `notifyNewEpisodes == true`.
Future<void> seedUncheckpointedCommit(Directory dir) async {
  final live = await Directory('${dir.path}/live').create();
  final db = AppDatabase(NativeDatabase(dbFile(live)));
  try {
    final settings = DriftPlaybackSettingsRepository(db);
    await settings.setNotifyNewEpisodes(false);
    await db.customStatement('PRAGMA journal_mode=WAL');
    await db.customStatement('PRAGMA wal_autocheckpoint=0');
    await db.customStatement('PRAGMA wal_checkpoint(TRUNCATE)');
    await settings.setNotifyNewEpisodes(true);
    for (final suffix in ['', '-wal', '-shm']) {
      await dbFile(live, suffix).copy(dbFile(dir, suffix).path);
    }
  } finally {
    await db.close();
  }
}

/// Reads the committed flag of the database in [from] through a copy of its
/// files in [snapshot], so reading never changes [from].
Future<bool> readCommittedFlag(Directory from, Directory snapshot) async {
  await snapshot.create();
  for (final suffix in ['', '-wal', '-shm']) {
    final file = dbFile(from, suffix);
    if (await file.exists()) await file.copy(dbFile(snapshot, suffix).path);
  }
  final db = AppDatabase(NativeDatabase(dbFile(snapshot)));
  try {
    return (await DriftPlaybackSettingsRepository(
      db,
    ).watch().first).notifyNewEpisodes;
  } finally {
    await db.close();
  }
}
