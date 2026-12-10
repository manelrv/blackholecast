import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_playback_settings_repository.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/domain/episode_list.dart';
import 'package:blackholecast/domain/playback_effects.dart';
import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late DriftPodcastPlaybackSettingsRepository repository;
  late DateTime now;

  final feed = Uri.parse('https://a.example.com/feed');
  final feedKey = feed.toString();

  setUp(() {
    now = DateTime.utc(2026, 5, 1, 8);
    db = AppDatabase(NativeDatabase.memory());
    repository = DriftPodcastPlaybackSettingsRepository(db, clock: () => now);
  });
  tearDown(() => db.close());

  Future<Set<(String, String)>> outbox() async => {
    for (final r in await db.select(db.syncOutbox).get()) (r.kind, r.itemKey),
  };

  test('nothing stored gives the defaults and writes nothing', () async {
    expect(await repository.watch(feed).first, const PodcastPlaybackSettings());
    expect(await db.select(db.podcastPlaybackSettings).get(), isEmpty);
    expect(await outbox(), isEmpty);
  });

  test('the speed is stored per podcast and read back', () async {
    await repository.setSpeed(feed, 1.5);
    expect(
      await repository.watch(feed).first,
      const PodcastPlaybackSettings(speed: 1.5),
    );
    final other = Uri.parse('https://b.example.com/feed');
    expect(
      await repository.watch(other).first,
      const PodcastPlaybackSettings(),
    );
  });

  test('the speed is clamped and rounded to 0.1 steps', () async {
    await repository.setSpeed(feed, 9);
    expect((await repository.watch(feed).first).speed, 3.0);
    await repository.setSpeed(feed, 0.1);
    expect((await repository.watch(feed).first).speed, 0.5);
    await repository.setSpeed(feed, 1.24);
    expect((await repository.watch(feed).first).speed, 1.2);
  });

  test(
    'a null speed goes back to the global one and keeps the skips',
    () async {
      await repository.setSkipIntro(feed, 30);
      await repository.setSkipOutro(feed, 45);
      await repository.setSpeed(feed, 2.0);
      await repository.setSpeed(feed, null);
      expect(
        await repository.watch(feed).first,
        const PodcastPlaybackSettings(
          skipIntroSeconds: 30,
          skipOutroSeconds: 45,
        ),
      );
    },
  );

  test('every field is kept when another is set', () async {
    await repository.setSpeed(feed, 1.3);
    await repository.setSkipIntro(feed, 15);
    await repository.setSkipOutro(feed, 180);
    expect(
      await repository.watch(feed).first,
      const PodcastPlaybackSettings(
        speed: 1.3,
        skipIntroSeconds: 15,
        skipOutroSeconds: 180,
      ),
    );
  });

  group('effects (S2, S3)', () {
    test('nothing stored follows the global effects', () async {
      final settings = await repository.watch(feed).first;
      expect(settings.trimLevel, isNull);
      expect(settings.voiceBoost, isNull);
    });

    test('trim level and boost are stored, stamped and queued', () async {
      await repository.setTrimLevel(feed, TrimLevel.medium);
      await repository.setVoiceBoost(feed, true);
      final settings = await repository.watch(feed).first;
      expect(settings.trimLevel, TrimLevel.medium);
      expect(settings.voiceBoost, isTrue);
      final row = await db.select(db.podcastPlaybackSettings).getSingle();
      expect(row.trimLevel, 'medium');
      expect(row.voiceBoost, isTrue);
      expect(row.updatedAt.isAfter(now), isTrue, reason: 'stamped again');
      expect(row.deviceId, await db.deviceId());
      expect(await outbox(), {(SyncKind.podcastSettings, feedKey)});
    });

    test('off and false are overrides, null goes back to global', () async {
      await repository.setTrimLevel(feed, TrimLevel.off);
      await repository.setVoiceBoost(feed, false);
      var settings = await repository.watch(feed).first;
      expect(settings.trimLevel, TrimLevel.off);
      expect(settings.voiceBoost, isFalse);
      await repository.setTrimLevel(feed, null);
      await repository.setVoiceBoost(feed, null);
      settings = await repository.watch(feed).first;
      expect(settings.trimLevel, isNull);
      expect(settings.voiceBoost, isNull);
    });

    test('setting them keeps the speed and the skips', () async {
      await repository.setSpeed(feed, 1.3);
      await repository.setSkipIntro(feed, 15);
      await repository.setTrimLevel(feed, TrimLevel.light);
      expect(
        await repository.watch(feed).first,
        const PodcastPlaybackSettings(
          speed: 1.3,
          skipIntroSeconds: 15,
          trimLevel: TrimLevel.light,
        ),
      );
      await repository.setSpeed(feed, null);
      expect((await repository.watch(feed).first).trimLevel, TrimLevel.light);
    });

    test('a stored level that is not known reads as global', () async {
      await repository.setSpeed(feed, 1.3);
      await (db.update(db.podcastPlaybackSettings)).write(
        const PodcastPlaybackSettingsCompanion(trimLevel: Value('extreme')),
      );
      expect((await repository.watch(feed).first).trimLevel, isNull);
    });

    test('effective effects are the override, else the global', () {
      const global = PlaybackEffects(trim: TrimLevel.strong, boost: true);
      expect(const PodcastPlaybackSettings().effectiveEffects(global), global);
      expect(
        const PodcastPlaybackSettings(trimLevel: TrimLevel.off)
            .effectiveEffects(global),
        const PlaybackEffects(boost: true),
      );
      expect(
        const PodcastPlaybackSettings(
          trimLevel: TrimLevel.light,
          voiceBoost: false,
        ).effectiveEffects(global),
        const PlaybackEffects(trim: TrimLevel.light),
      );
    });
  });

  test('skip sponsor chapters is stored, stamped, queued; null is off and '
      'the other fields stay', () async {
    expect((await repository.watch(feed).first).skipSponsorChapters, isNull);
    await repository.setSpeed(feed, 1.3);
    await repository.setSkipSponsorChapters(feed, true);
    var settings = await repository.watch(feed).first;
    expect(settings.skipSponsorChapters, isTrue);
    expect(settings.speed, 1.3);
    final row = await db.select(db.podcastPlaybackSettings).getSingle();
    expect(row.skipSponsorChapters, isTrue);
    expect(row.updatedAt.isAfter(now), isTrue, reason: 'stamped again');
    expect(row.deviceId, await db.deviceId());
    expect(await outbox(), {(SyncKind.podcastSettings, feedKey)});
    await repository.setSkipSponsorChapters(feed, null);
    settings = await repository.watch(feed).first;
    expect(settings.skipSponsorChapters, isNull);
    expect(settings.speed, 1.3);
  });

  test('auto transcribe is stored, stamped, queued; null follows the general '
      'setting and the other fields stay', () async {
    expect((await repository.watch(feed).first).autoTranscribe, isNull);
    await repository.setSpeed(feed, 1.3);
    await repository.setAutoTranscribe(feed, AutoTranscribe.always);
    var settings = await repository.watch(feed).first;
    expect(settings.autoTranscribe, AutoTranscribe.always);
    expect(settings.speed, 1.3);
    var row = await db.select(db.podcastPlaybackSettings).getSingle();
    expect(row.autoTranscribe, 'always');
    expect(row.updatedAt.isAfter(now), isTrue, reason: 'stamped again');
    expect(row.deviceId, await db.deviceId());
    expect(await outbox(), {(SyncKind.podcastSettings, feedKey)});
    await repository.setAutoTranscribe(feed, AutoTranscribe.never);
    expect(
      (await repository.watch(feed).first).autoTranscribe,
      AutoTranscribe.never,
    );
    await repository.setAutoTranscribe(feed, null);
    settings = await repository.watch(feed).first;
    expect(settings.autoTranscribe, isNull);
    expect(settings.speed, 1.3);
    row = await db.select(db.podcastPlaybackSettings).getSingle();
    expect(row.autoTranscribe, isNull);
  });

  test('an unknown stored auto transcribe name reads as the general '
      'setting', () async {
    await repository.setSpeed(feed, 1.3);
    await (db.update(db.podcastPlaybackSettings)).write(
      const PodcastPlaybackSettingsCompanion(autoTranscribe: Value('maybe')),
    );
    expect((await repository.watch(feed).first).autoTranscribe, isNull);
  });

  test('skips outside 0..180 or not a multiple of 5 are rejected', () async {
    await repository.setSkipIntro(feed, 10);
    final before = await outbox();
    final rows = await db.select(db.podcastPlaybackSettings).get();
    for (final bad in [-5, 1, 7, 185, 181, 200]) {
      await expectLater(
        repository.setSkipIntro(feed, bad),
        throwsArgumentError,
        reason: '$bad',
      );
      await expectLater(
        repository.setSkipOutro(feed, bad),
        throwsArgumentError,
        reason: '$bad',
      );
    }
    expect(await db.select(db.podcastPlaybackSettings).get(), rows);
    expect(await outbox(), before);
    expect((await repository.watch(feed).first).skipIntroSeconds, 10);
  });

  test('every valid skip is accepted', () async {
    for (final s in skipSecondsOptions) {
      await repository.setSkipIntro(feed, s);
      await repository.setSkipOutro(feed, s);
    }
    expect(skipSecondsOptions.first, 0);
    expect(skipSecondsOptions.last, 180);
    expect(skipSecondsOptions, hasLength(37));
  });

  test('watch emits every change, and only changes', () async {
    final seen = <PodcastPlaybackSettings>[];
    final sub = repository.watch(feed).listen(seen.add);
    addTearDown(sub.cancel);
    await pumpEventQueue();
    await repository.setSpeed(feed, 2.0);
    await pumpEventQueue();
    await repository.setSkipOutro(feed, 5);
    await pumpEventQueue();
    expect(seen, [
      const PodcastPlaybackSettings(),
      const PodcastPlaybackSettings(speed: 2.0),
      const PodcastPlaybackSettings(speed: 2.0, skipOutroSeconds: 5),
    ]);
  });

  test('the feed URL is normalized, so one podcast has one row', () async {
    await repository.setSpeed(Uri.parse('HTTPS://A.example.com/feed'), 1.4);
    await repository.setSkipIntro(Uri.parse('https://a.example.com/feed'), 5);
    final rows = await db.select(db.podcastPlaybackSettings).get();
    expect(rows, hasLength(1));
    expect(rows.single.feedUrl, feedKey);
  });

  group('sync (S18)', () {
    test('a change is stamped and queued in the same transaction', () async {
      await repository.setSpeed(feed, 1.5);
      final row = await db.select(db.podcastPlaybackSettings).getSingle();
      expect(row.updatedAt, now);
      expect(row.deviceId, await db.deviceId());
      expect(await outbox(), {(SyncKind.podcastSettings, feedKey)});
    });

    test('the stamp uses the corrected clock', () async {
      await db
          .into(db.settings)
          .insertOnConflictUpdate(
            SettingsCompanion.insert(
              key: SyncKeys.clockOffsetMs,
              value: '5000',
            ),
          );
      await repository.setSkipIntro(feed, 20);
      final row = await db.select(db.podcastPlaybackSettings).getSingle();
      expect(row.updatedAt, now.add(const Duration(seconds: 5)));
    });

    test('two writes in one millisecond get increasing stamps and a '
        'newer generation', () async {
      await repository.setSpeed(feed, 1.5);
      final first = await db.select(db.podcastPlaybackSettings).getSingle();
      final generation =
          (await db.select(db.syncOutbox).getSingle()).enqueuedAt;
      await repository.setSkipOutro(feed, 10);
      final second = await db.select(db.podcastPlaybackSettings).getSingle();
      expect(second.updatedAt.isAfter(first.updatedAt), isTrue);
      final rows = await db.select(db.syncOutbox).get();
      expect(rows, hasLength(1), reason: 'one row per item');
      expect(rows.single.enqueuedAt, greaterThan(generation));
    });

    test('setting the same value again is a change: new stamp, queued '
        'again', () async {
      await repository.setSpeed(feed, 1.5);
      final first = await db.select(db.podcastPlaybackSettings).getSingle();
      await db.delete(db.syncOutbox).go();
      await repository.setSpeed(feed, 1.5);
      final second = await db.select(db.podcastPlaybackSettings).getSingle();
      expect(second.updatedAt.isAfter(first.updatedAt), isTrue);
      expect(await outbox(), {(SyncKind.podcastSettings, feedKey)});
    });

    test('each podcast is its own outbox item', () async {
      final other = Uri.parse('https://b.example.com/feed');
      await repository.setSpeed(feed, 1.5);
      await repository.setSpeed(other, 1.5);
      expect(await outbox(), {
        (SyncKind.podcastSettings, feedKey),
        (SyncKind.podcastSettings, other.toString()),
      });
    });

    test(
      'a failed write leaves the row, the stamp and the outbox alone',
      () async {
        await repository.setSpeed(feed, 1.5);
        final stamp = await db.lastStamp();
        final rows = await db.select(db.podcastPlaybackSettings).get();
        final queued = await db.select(db.syncOutbox).get();
        await expectLater(
          repository.setSkipIntro(feed, 7),
          throwsArgumentError,
        );
        expect(await db.lastStamp(), stamp);
        expect(await db.select(db.podcastPlaybackSettings).get(), rows);
        expect(await db.select(db.syncOutbox).get(), queued);
      },
    );
  });

  test('device-local download settings stay in their own table', () async {
    await repository.setSpeed(feed, 1.5);
    expect(await db.select(db.podcastDownloadSettings).get(), isEmpty);
  });

  test('the episode order has its own table, stamp and sync kind: the podcast '
      'settings row and its stamp are not touched', () async {
    expect((await repository.watch(feed).first).episodeSort, isNull);
    await repository.setSpeed(feed, 1.3);
    final before = await db.select(db.podcastPlaybackSettings).getSingle();
    await db.delete(db.syncOutbox).go();
    now = now.add(const Duration(minutes: 1));
    await repository.setEpisodeSort(feed, EpisodeSort.longest);
    var settings = await repository.watch(feed).first;
    expect(settings.episodeSort, EpisodeSort.longest);
    expect(settings.speed, 1.3);
    expect(await db.select(db.podcastPlaybackSettings).getSingle(), before);
    final row = await db.select(db.podcastEpisodeSorts).getSingle();
    expect([row.feedUrl, row.sort], [feedKey, 'longest']);
    expect(row.updatedAt.isAfter(before.updatedAt), isTrue);
    expect(row.deviceId, await db.deviceId());
    expect(await outbox(), {(SyncKind.episodeSort, feedKey)});
    await repository.setEpisodeSort(feed, EpisodeSort.oldest);
    expect(
      (await repository.watch(feed).first).episodeSort,
      EpisodeSort.oldest,
    );
    // Back to the default is a stamped null, not a deleted row.
    await repository.setEpisodeSort(feed, null);
    settings = await repository.watch(feed).first;
    expect(settings.episodeSort, isNull);
    expect(settings.speed, 1.3);
    expect((await db.select(db.podcastEpisodeSorts).getSingle()).sort, isNull);
    expect(await db.select(db.podcastPlaybackSettings).getSingle(), before);
  });

  test('an order alone leaves no podcast settings row', () async {
    await repository.setEpisodeSort(feed, EpisodeSort.newest);
    expect(await db.select(db.podcastPlaybackSettings).get(), isEmpty);
    expect(
      await repository.watch(feed).first,
      const PodcastPlaybackSettings(episodeSort: EpisodeSort.newest),
    );
  });

  test('watch emits when the order changes', () async {
    final seen = <EpisodeSort?>[];
    final sub = repository.watch(feed).listen((s) => seen.add(s.episodeSort));
    addTearDown(sub.cancel);
    await pumpEventQueue();
    await repository.setEpisodeSort(feed, EpisodeSort.oldest);
    await pumpEventQueue();
    expect(seen, [null, EpisodeSort.oldest]);
  });

  test('the order of one podcast does not touch another (S2, S5)', () async {
    final other = Uri.parse('https://b.example.com/feed');
    await repository.setEpisodeSort(feed, EpisodeSort.oldest);
    expect((await repository.watch(other).first).episodeSort, isNull);
  });

  test('an unknown stored episode order reads as the default', () async {
    await db
        .into(db.podcastEpisodeSorts)
        .insert(
          PodcastEpisodeSortsCompanion.insert(
            feedUrl: feedKey,
            sort: const Value('random'),
            updatedAt: now,
            deviceId: 'd',
          ),
        );
    expect((await repository.watch(feed).first).episodeSort, isNull);
  });
}
