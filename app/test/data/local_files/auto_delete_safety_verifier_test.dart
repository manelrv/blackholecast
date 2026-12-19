import 'dart:async';
import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_episode_state_repository.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/data/local_files/auto_delete_store.dart';
import 'package:blackholecast/data/local_files/drift_local_file_library.dart';
import 'package:blackholecast/domain/local_files.dart';
import 'package:blackholecast/domain/my_files_auto_delete.dart';
import 'package:blackholecast/domain/my_files_auto_delete_service.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_episode_player.dart';
import '../../support/select_gate.dart';
import '../../support/local_file_rows.dart';

void main() {
  const id = 'victim';
  const day = Duration(days: 1);
  const bytes = [11, 22, 33];
  const finish = AutoDeleteSettings(played: PlayedFilesRule.whenFinished);
  const age = AutoDeleteSettings(unplayed: UnplayedFilesRule.afterThirtyDays);

  late DateTime now;
  late AppDatabase db;
  late SelectGate sqlGate;
  // Adapted from the verifier's probe: the library's final check and delete are
  // one transaction now, so there is no gap inside it to hold. The gate holds
  // the pass at the last moment before that step starts (the folder lookup of
  // `deleteIf`, the second one of a pass: `watchAll` makes the first).
  var armed = false;
  var folderLookups = 0;
  late Completer<void> reached;
  late Completer<void> release;
  late DriftLocalFileLibrary library;
  late DriftEpisodeStateRepository states;
  late SettingsAutoDeleteStore store;
  late FakeEpisodePlayer player;
  late File copy;

  Future<void> put(String key, String value) => db
      .into(db.settings)
      .insertOnConflictUpdate(SettingsCompanion.insert(key: key, value: value));

  setUp(() async {
    now = DateTime.utc(2026, 12, 19, 12);
    final dir = Directory.systemTemp.createTempSync('s9_verifier_');
    addTearDown(() => dir.deleteSync(recursive: true));
    armed = false;
    folderLookups = 0;
    reached = Completer<void>();
    release = Completer<void>();
    sqlGate = SelectGate();
    db = AppDatabase(NativeDatabase.memory().interceptWith(sqlGate));
    addTearDown(db.close);
    library = DriftLocalFileLibrary(
      db,
      directory: () async {
        if (armed && ++folderLookups == 2 && !reached.isCompleted) {
          reached.complete();
          await release.future;
        }
        return dir;
      },
    );
    states = DriftEpisodeStateRepository(db, clock: () => now);
    store = SettingsAutoDeleteStore(db);
    player = FakeEpisodePlayer();
    await insertLocalFile(db, id, addedAt: now.subtract(day * 40));
    copy = File('${dir.path}/$id.mp3')..writeAsBytesSync(bytes);
  });

  MyFilesAutoDelete start() {
    final service = MyFilesAutoDelete(
      library: library,
      states: states,
      store: store,
      player: player,
      clock: () => now,
    );
    addTearDown(service.dispose);
    return service;
  }

  Future<void> intact([List<int> expected = bytes]) async {
    expect(await library.get(id), isNotNull);
    expect(copy.existsSync(), isTrue);
    expect(copy.readAsBytesSync(), expected);
  }

  for (final broken in [
    '{broken',
    '{"warned":{},"kept":true}',
    '{"warned":{},"kept":null}',
    '{"warned":{}}',
  ]) {
    test('a corrupt Keep row fails closed: $broken', () async {
      await store.writeSettings(finish);
      await states.markPlayed(localFilesFeedUrl, id);
      final service = start();
      await service.keep(id);
      await put(LocalSettings.myFilesAutoDeleteMarks, broken);
      await service.run();
      await intact();
    });
  }

  test(
    'a warning timestamp from before import cannot authorize deletion',
    () async {
      await store.writeSettings(age);
      await put(
        LocalSettings.myFilesAutoDeleteMarks,
        '{"warned":{"$id":0},"kept":[]}',
      );
      await start().run();
      await intact();
    },
  );

  test('persisted warning does not round its protection window down', () async {
    await store.writeSettings(age);
    now = now.add(const Duration(microseconds: 750));
    final service = start();
    await service.updateWarnings();
    now = now.add(day * 7).subtract(const Duration(microseconds: 1));
    await service.run();
    await intact();
    now = now.add(const Duration(microseconds: 1));
    await service.run();
    expect(await library.get(id), isNull);
    expect(copy.existsSync(), isFalse);
  });

  test(
    'saved partial replay protects an already-finished local file',
    () async {
      await states.markPlayed(localFilesFeedUrl, id);
      now = now.add(day * 8);
      await states.savePosition(
        localFilesFeedUrl,
        id,
        const Duration(minutes: 2),
      );
      await store.writeSettings(
        const AutoDeleteSettings(played: PlayedFilesRule.afterSevenDays),
      );
      await start().run();
      await intact();
    },
  );

  test(
    'a negative sync offset does not shorten the local 24-hour delay',
    () async {
      await put(SyncKeys.clockOffsetMs, '-3600000');
      await states.markPlayed(localFilesFeedUrl, id);
      await store.writeSettings(
        const AutoDeleteSettings(played: PlayedFilesRule.afterOneDay),
      );
      final service = start();
      now = now.add(const Duration(hours: 23, minutes: 30));
      await service.run();
      await intact();
      now = now.add(const Duration(minutes: 30));
      await service.run();
      expect(await library.get(id), isNull);
      expect(copy.existsSync(), isFalse);
    },
  );

  for (final action in ['start playback', 'Keep', 'Never', 'replace ID']) {
    test(
      '$action wins after eligibility but before the delete lookup',
      () async {
        final file = (await library.get(id))!;
        await states.markPlayed(localFilesFeedUrl, id);
        await store.writeSettings(finish);
        final service = start();
        armed = true;
        final pass = service.run();
        final held = await Future.any<bool>([
          reached.future.then((_) => true),
          pass.then((_) => false),
        ]);
        if (!held) {
          fail('The delete step was not reached; retarget the gate.');
        }
        const replacement = [44, 55, 66];
        try {
          switch (action) {
            case 'start playback':
              await player.play(file.podcast, file.episode);
            case 'Keep':
              await service.keep(id);
            case 'Never':
              await store.writeSettings(const AutoDeleteSettings());
            case 'replace ID':
              await library.delete(id);
              await insertLocalFile(db, id, addedAt: now);
              copy.writeAsBytesSync(replacement);
          }
        } finally {
          release.complete();
          await pass;
        }
        await intact(action == 'replace ID' ? replacement : bytes);
        expect(player.unloadCalls, 0);
        if (action == 'Keep') {
          expect((await store.readMarks()).kept, contains(id));
        }
      },
    );
  }

  test(
    'playback published during the delete transaction keeps the copy',
    () async {
      final file = (await library.get(id))!;
      await states.markPlayed(localFilesFeedUrl, id);
      await store.writeSettings(finish);
      final service = start();

      sqlGate.beforeDelete = true;
      final pass = service.run();
      final reached = await Future.any<bool>([
        sqlGate.entered.future.then((_) => true),
        pass.then((_) => false),
      ]);
      expect(reached, isTrue, reason: 'reach the first DELETE after approval');
      try {
        await player.play(file.podcast, file.episode);
        expect(player.state.episode?.guid, id);
      } finally {
        sqlGate.release.complete();
        await pass;
      }
      await intact();
      expect(player.unloadCalls, 0);
    },
  );

  test('a failed SQL commit leaves the eligible copy playable', () async {
    await db.customStatement('PRAGMA foreign_keys = ON');
    await db.customStatement(
      'CREATE TABLE deletion_guard (file_id TEXT REFERENCES local_files(id) '
      'DEFERRABLE INITIALLY DEFERRED)',
    );
    await db.customStatement(
      'INSERT INTO deletion_guard (file_id) VALUES (?)',
      [id],
    );
    await expectLater(library.deleteIf(id, (_) async => true), throwsException);
    await intact();
  });

  test(
    'changing a rule cannot rearm deletion after the Keep row is lost',
    () async {
      await states.markPlayed(localFilesFeedUrl, id);
      await store.writeSettings(finish);
      final service = start();
      await service.keep(id);
      await db.customStatement('DELETE FROM settings WHERE key = ?', [
        LocalSettings.myFilesAutoDeleteMarks,
      ]);
      expect((await store.readMarks()).corrupt, isTrue);

      await store.writeSettings(
        const AutoDeleteSettings(played: PlayedFilesRule.afterOneDay),
      );
      now = now.add(day * 2);
      await service.run();
      await intact();
      expect((await store.readMarks()).corrupt, isTrue);
    },
  );

  test('an observed exit fences an already-running deletion pass', () async {
    await store.writeSettings(age);
    await store.updateMarks(
      (_) => AutoDeleteMarks(warned: {id: now.subtract(day * 8)}),
    );
    final service = start();
    armed = true;
    final pass = service.run();
    final held = await Future.any<bool>([
      reached.future.then((_) => true),
      pass.then((_) => false),
    ]);
    expect(held, isTrue, reason: 'reach the pre-transaction folder lookup');
    late Future<void> warning;
    try {
      await states.savePosition(
        localFilesFeedUrl,
        id,
        const Duration(minutes: 2),
      );
      warning = service.updateWarnings(left: {id});
      await states.markUnplayed(localFilesFeedUrl, id);
    } finally {
      release.complete();
      await pass;
    }
    await warning;
    await intact();
    expect((await store.readMarks()).warned[id], now);
  });
}
