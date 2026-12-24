import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_playback_settings_repository.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/domain/episode_list.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late DriftPlaybackSettingsRepository repository;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repository = DriftPlaybackSettingsRepository(db);
  });
  tearDown(() => db.close());

  Future<void> seed(String key, String value) => db
      .into(db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion(key: Value(key), value: Value(value)),
      );

  test('nothing stored gives the defaults and writes nothing', () async {
    expect(await repository.watch().first, const PlaybackSettings());
    expect(await db.select(db.settings).get(), isEmpty);
  });

  test(
    'values persist and survive a new repository on the same database',
    () async {
      await repository.setSpeed(1.5);
      await repository.setSkipBack(10);
      await repository.setSkipForward(60);

      const expected = PlaybackSettings(
        speed: 1.5,
        skipBack: 10,
        skipForward: 60,
      );
      expect(await repository.watch().first, expected);
      expect(await DriftPlaybackSettingsRepository(db).watch().first, expected);
    },
  );

  test('watch emits every change', () async {
    final seen = <PlaybackSettings>[];
    final sub = repository.watch().listen(seen.add);
    addTearDown(sub.cancel);
    await pumpEventQueue();
    await repository.setSpeed(2.0);
    await pumpEventQueue();
    await repository.setSkipBack(5);
    await pumpEventQueue();

    expect(seen, [
      const PlaybackSettings(),
      const PlaybackSettings(speed: 2.0),
      const PlaybackSettings(speed: 2.0, skipBack: 5),
    ]);
  });

  test('setSpeed clamps and rounds', () async {
    await repository.setSpeed(9);
    expect((await repository.watch().first).speed, 3.0);
    await repository.setSpeed(1.26);
    expect((await repository.watch().first).speed, 1.3);
  });

  test('a skip value outside the options is rejected and not stored', () async {
    await expectLater(repository.setSkipBack(7), throwsArgumentError);
    await expectLater(repository.setSkipForward(15 * 7), throwsArgumentError);
    expect(await repository.watch().first, const PlaybackSettings());
    expect(await db.select(db.settings).get(), isEmpty);
  });

  test('invalid stored values fall back to the defaults', () async {
    await seed('playback_speed', 'fast');
    await seed('skip_back_seconds', '7');
    await seed('skip_forward_seconds', '');
    expect(await repository.watch().first, const PlaybackSettings());

    await seed('playback_speed', '9.0');
    await seed('skip_back_seconds', 'x');
    await seed('skip_forward_seconds', '1000');
    expect(await repository.watch().first, const PlaybackSettings());

    await seed('playback_speed', '1.27');
    expect((await repository.watch().first).speed, 1.0);
  });

  test('one invalid value does not discard the valid ones', () async {
    await seed('playback_speed', '1.5');
    await seed('skip_back_seconds', '99');
    await seed('skip_forward_seconds', '90');
    expect(
      await repository.watch().first,
      const PlaybackSettings(speed: 1.5, skipForward: 90),
    );
  });

  test(
    'the device id row is untouched and does not leak into settings',
    () async {
      final id = await db.deviceId();
      await repository.setSpeed(1.2);
      expect(await db.deviceId(), id);
      expect(
        await repository.watch().first,
        const PlaybackSettings(speed: 1.2),
      );
    },
  );

  group('queue settings', () {
    test(
      'default to autoplay on and skipping seconds, writing nothing',
      () async {
        final s = await repository.watch().first;
        expect(s.autoplayQueue, isTrue);
        expect(s.headsetButtons, HeadsetButtonsMode.skip);
        expect(await db.select(db.settings).get(), isEmpty);
      },
    );

    test('persist and survive a new repository', () async {
      await repository.setAutoplayQueue(false);
      await repository.setHeadsetButtons(HeadsetButtonsMode.episode);
      const expected = PlaybackSettings(
        autoplayQueue: false,
        headsetButtons: HeadsetButtonsMode.episode,
      );
      expect(await repository.watch().first, expected);
      expect(await DriftPlaybackSettingsRepository(db).watch().first, expected);
      await repository.setAutoplayQueue(true);
      await repository.setHeadsetButtons(HeadsetButtonsMode.skip);
      expect(await repository.watch().first, const PlaybackSettings());
    });

    test('are stored under their own keys', () async {
      await repository.setAutoplayQueue(false);
      await repository.setHeadsetButtons(HeadsetButtonsMode.episode);
      // A synced setting also needs this installation's id and the sync
      // counters for its stamp.
      final stored = {
        for (final r in await db.select(db.settings).get())
          if (r.key != AppDatabase.deviceIdKey && !r.key.startsWith('sync_'))
            r.key: r.value,
      };
      expect(stored, {'autoplay_queue': 'false', 'headset_buttons': 'episode'});
    });

    test('continue with the podcast: default on, persists, own key', () async {
      expect((await repository.watch().first).continueWithPodcast, isTrue);
      expect(await db.select(db.settings).get(), isEmpty);
      await repository.setContinueWithPodcast(false);
      expect(
        await repository.watch().first,
        const PlaybackSettings(continueWithPodcast: false),
      );
      expect(
        (await DriftPlaybackSettingsRepository(
          db,
        ).watch().first).continueWithPodcast,
        isFalse,
      );
      final stored = {
        for (final r in await db.select(db.settings).get())
          if (r.key != AppDatabase.deviceIdKey && !r.key.startsWith('sync_'))
            r.key: r.value,
      };
      expect(stored, {'continue_with_podcast': 'false'});
      await repository.setContinueWithPodcast(true);
      expect(await repository.watch().first, const PlaybackSettings());
    });

    test('an invalid stored continue with the podcast reads as on', () async {
      await seed('continue_with_podcast', 'maybe');
      expect((await repository.watch().first).continueWithPodcast, isTrue);
      await seed('continue_with_podcast', 'false');
      expect((await repository.watch().first).continueWithPodcast, isFalse);
    });

    test('invalid stored values read as the defaults', () async {
      await seed('autoplay_queue', 'maybe');
      await seed('headset_buttons', 'both');
      expect(await repository.watch().first, const PlaybackSettings());
      await seed('autoplay_queue', '');
      await seed('headset_buttons', '');
      expect(await repository.watch().first, const PlaybackSettings());
    });

    test('changing one does not touch the others', () async {
      await repository.setSpeed(1.5);
      await repository.setSkipBack(10);
      await repository.setAutoplayQueue(false);
      expect(
        await repository.watch().first,
        const PlaybackSettings(speed: 1.5, skipBack: 10, autoplayQueue: false),
      );
    });

    test('watch emits queue setting changes', () async {
      final seen = <PlaybackSettings>[];
      final sub = repository.watch().listen(seen.add);
      addTearDown(sub.cancel);
      await pumpEventQueue();
      await repository.setHeadsetButtons(HeadsetButtonsMode.episode);
      await pumpEventQueue();
      expect(seen, [
        const PlaybackSettings(),
        const PlaybackSettings(headsetButtons: HeadsetButtonsMode.episode),
      ]);
    });
  });

  group('download settings', () {
    test('default to no mobile data, writing nothing', () async {
      final s = await repository.watch().first;
      expect(s.allowMobileData, isFalse);
      expect(await db.select(db.settings).get(), isEmpty);
    });

    test('persist under their own key and keep the other settings', () async {
      await repository.setSpeed(1.5);
      await repository.setAllowMobileData(true);
      // A synced setting also needs this installation's id and the sync
      // counters for its stamp.
      final stored = {
        for (final r in await db.select(db.settings).get())
          if (r.key != AppDatabase.deviceIdKey && !r.key.startsWith('sync_'))
            r.key: r.value,
      };
      expect(stored, {'playback_speed': '1.5', 'allow_mobile_data': 'true'});
      expect(
        await DriftPlaybackSettingsRepository(db).watch().first,
        const PlaybackSettings(speed: 1.5, allowMobileData: true),
      );
    });

    test('an unparsable stored value reads as its default', () async {
      await seed('allow_mobile_data', 'yes');
      expect((await repository.watch().first).allowMobileData, isFalse);
    });

    test(
      'a stale delete_after_played value from an earlier build is ignored',
      () async {
        await seed('delete_after_played', 'false');
        expect(await repository.watch().first, const PlaybackSettings());
      },
    );
  });

  group('notification settings', () {
    test('default to off, writing nothing', () async {
      expect((await repository.watch().first).notifyNewEpisodes, isFalse);
      expect(await db.select(db.settings).get(), isEmpty);
    });

    test('persist under their own key and keep the other settings', () async {
      await repository.setAllowMobileData(true);
      await repository.setNotifyNewEpisodes(true);
      // A synced setting also needs this installation's id and the sync
      // counters for its stamp.
      final stored = {
        for (final r in await db.select(db.settings).get())
          if (r.key != AppDatabase.deviceIdKey && !r.key.startsWith('sync_'))
            r.key: r.value,
      };
      expect(stored, {
        'allow_mobile_data': 'true',
        'notify_new_episodes': 'true',
      });
      expect(
        await DriftPlaybackSettingsRepository(db).watch().first,
        const PlaybackSettings(allowMobileData: true, notifyNewEpisodes: true),
      );
      await repository.setNotifyNewEpisodes(false);
      expect((await repository.watch().first).notifyNewEpisodes, isFalse);
    });

    test('an unparsable stored value reads as off', () async {
      await seed('notify_new_episodes', 'yes');
      expect((await repository.watch().first).notifyNewEpisodes, isFalse);
    });
  });

  group('delete after listening', () {
    test('defaults to on, writing nothing', () async {
      expect((await repository.watch().first).deleteAfterListening, isTrue);
      expect(await db.select(db.settings).get(), isEmpty);
    });

    test('persists under its own key and keeps the other settings', () async {
      await repository.setAllowMobileData(true);
      await repository.setDeleteAfterListening(false);
      // A synced setting also needs this installation's id and the sync
      // counters for its stamp.
      final stored = {
        for (final r in await db.select(db.settings).get())
          if (r.key != AppDatabase.deviceIdKey && !r.key.startsWith('sync_'))
            r.key: r.value,
      };
      expect(stored, {
        'allow_mobile_data': 'true',
        'delete_after_listening': 'false',
      });
      expect(
        await DriftPlaybackSettingsRepository(db).watch().first,
        const PlaybackSettings(
          allowMobileData: true,
          deleteAfterListening: false,
        ),
      );
      await repository.setDeleteAfterListening(true);
      expect((await repository.watch().first).deleteAfterListening, isTrue);
    });

    test('an unparsable stored value reads as the default (on)', () async {
      await seed('delete_after_listening', 'maybe');
      expect((await repository.watch().first).deleteAfterListening, isTrue);
    });
  });

  group('sleep timer fade', () {
    test('30 s until changed; stored under its own device-local key, '
        'not synced', () async {
      expect((await repository.watch().first).sleepFadeSeconds, 30);
      for (final seconds in sleepFadeOptions) {
        await repository.setSleepFadeSeconds(seconds);
        expect((await repository.watch().first).sleepFadeSeconds, seconds);
        expect(
          (await DriftPlaybackSettingsRepository(
            db,
          ).watch().first).sleepFadeSeconds,
          seconds,
        );
      }
      final stored = {
        for (final r in await db.select(db.settings).get()) r.key: r.value,
      };
      expect(stored, {'sleep_fade_seconds': '60'});
      expect(SyncedSettings.syncedKeys, isNot(contains('sleep_fade_seconds')));
      expect(await db.select(db.syncOutbox).get(), isEmpty);
    });

    test(
      'a value outside the options is rejected and nothing is written',
      () async {
        await repository.setSleepFadeSeconds(10);
        for (final bad in [-1, 5, 15, 45, 90]) {
          await expectLater(
            repository.setSleepFadeSeconds(bad),
            throwsArgumentError,
          );
        }
        expect((await repository.watch().first).sleepFadeSeconds, 10);
      },
    );

    test('an unparsable or unoffered stored value reads as 30 s', () async {
      for (final raw in ['maybe', '45', '-1', '']) {
        await seed('sleep_fade_seconds', raw);
        expect((await repository.watch().first).sleepFadeSeconds, 30);
      }
      await seed('sleep_fade_seconds', '0');
      expect((await repository.watch().first).sleepFadeSeconds, 0);
    });
  });

  group('default episode order (D45)', () {
    test('newest until changed; stored under its own synced key, stamped and '
        'queued', () async {
      expect(
        (await repository.watch().first).defaultEpisodeSort,
        EpisodeSort.newest,
      );
      expect(await db.select(db.settings).get(), isEmpty);
      await repository.setDefaultEpisodeSort(EpisodeSort.shortest);
      expect(
        (await repository.watch().first).defaultEpisodeSort,
        EpisodeSort.shortest,
      );
      final stored = {
        for (final r in await db.select(db.settings).get())
          if (r.key != AppDatabase.deviceIdKey && !r.key.startsWith('sync_'))
            r.key: r.value,
      };
      expect(stored, {'default_episode_sort': 'shortest'});
      expect(SyncedSettings.keys, contains('default_episode_sort'));
      expect(
        {
          for (final r in await db.select(db.syncOutbox).get())
            (r.kind, r.itemKey),
        },
        {(SyncKind.setting, 'default_episode_sort')},
      );
      expect(
        (await DriftPlaybackSettingsRepository(
          db,
        ).watch().first).defaultEpisodeSort,
        EpisodeSort.shortest,
      );
    });

    test('an upgrade keeps the order the listener had chosen (the old '
        'device-only podcast_sort) as the default, and nothing is '
        'rewritten', () async {
      await seed('podcast_sort', 'oldest');
      expect(
        (await repository.watch().first).defaultEpisodeSort,
        EpisodeSort.oldest,
      );
      expect(
        {for (final r in await db.select(db.settings).get()) r.key: r.value},
        {'podcast_sort': 'oldest'},
      );
      // A choice made after the upgrade wins over the old value.
      await repository.setDefaultEpisodeSort(EpisodeSort.longest);
      expect(
        (await repository.watch().first).defaultEpisodeSort,
        EpisodeSort.longest,
      );
    });

    test('invalid stored values read as newest', () async {
      await seed('default_episode_sort', 'random');
      expect(
        (await repository.watch().first).defaultEpisodeSort,
        EpisodeSort.newest,
      );
      await seed('podcast_sort', 'bogus');
      expect(
        (await repository.watch().first).defaultEpisodeSort,
        EpisodeSort.newest,
      );
    });
  });
}
