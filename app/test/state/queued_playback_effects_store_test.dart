import 'dart:io';

import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/settings_playback_effects.dart';
import 'package:blackholecast/domain/playback_effects.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'queued production writes and a rejected choice preserve other fields',
    () async {
      final dir = await Directory.systemTemp.createTemp('bhc_effects_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/settings.sqlite');
      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      final store = await SettingsPlaybackEffects.load(db);
      final events = <PlaybackEffects>[];
      final sub = store.changes.listen(events.add);
      addTearDown(sub.cancel);
      await db.customStatement('''
      CREATE TRIGGER reject_medium BEFORE INSERT ON settings
      WHEN NEW.key = 'trim_level' AND NEW.value = 'medium'
      BEGIN SELECT RAISE(ABORT, 'reject medium'); END
    ''');
      final first = store.setTrim(TrimLevel.light);
      final rejected = expectLater(
        store.setTrim(TrimLevel.medium),
        throwsA(anything),
      );
      final last = store.setTrim(TrimLevel.strong);
      await Future.wait([first, rejected, last, store.setBoost(true)]);
      const saved = PlaybackEffects(trim: TrimLevel.strong, boost: true);
      expect(store.current, saved);
      expect((await SettingsPlaybackEffects.load(db)).current, saved);
      await pumpEventQueue();
      final before = await file.readAsBytes();
      await expectLater(store.setTrim(TrimLevel.medium), throwsA(anything));
      await pumpEventQueue();
      expect(await file.readAsBytes(), orderedEquals(before));
      expect(events, [
        const PlaybackEffects(trim: TrimLevel.light),
        const PlaybackEffects(trim: TrimLevel.medium),
        const PlaybackEffects(trim: TrimLevel.strong),
        saved,
        const PlaybackEffects(trim: TrimLevel.medium, boost: true),
        saved,
      ]);
    },
  );
}
