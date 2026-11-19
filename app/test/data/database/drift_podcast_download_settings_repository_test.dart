import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/drift_podcast_download_settings_repository.dart';
import 'package:blackholecast/domain/podcast_download_settings.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final feed = Uri.parse('https://A.example.com:443/feed');
  const key = 'https://a.example.com/feed';
  final other = Uri.parse('https://b.example.com/feed');

  late AppDatabase db;
  late DriftPodcastDownloadSettingsRepository repository;
  var now = DateTime.utc(2026, 5, 1, 10);

  Future<PodcastDownloadSettingsRow?> stored([String k = key]) => (db.select(
    db.podcastDownloadSettings,
  )..where((s) => s.feedUrl.equals(k))).getSingleOrNull();

  setUp(() {
    now = DateTime.utc(2026, 5, 1, 10);
    db = AppDatabase(NativeDatabase.memory());
    repository = DriftPodcastDownloadSettingsRepository(db, clock: () => now);
  });
  tearDown(() => db.close());

  test('the options are 1, 2, 3, 5 and 10 and the default is 3', () {
    expect(keepLimitOptions, [1, 2, 3, 5, 10]);
    expect(defaultKeepLimit, 3);
    expect(
      const PodcastDownloadSettings(),
      const PodcastDownloadSettings(autoDownload: false, keepLimit: 3),
    );
  });

  test(
    'a podcast with nothing stored is off with keep 3, writing nothing',
    () async {
      expect(
        await repository.watch(feed).first,
        const PodcastDownloadSettings(),
      );
      expect(await db.select(db.podcastDownloadSettings).get(), isEmpty);
    },
  );

  test('turning auto-download on stores it and the cursor at now', () async {
    await repository.setAutoDownload(feed, true);
    final row = (await stored())!;
    expect(row.autoDownload, isTrue);
    expect(row.keepLimit, 3);
    expect(row.enabledAt, now);
    expect(row.generation, 1);
    expect(
      await repository.watch(feed).first,
      const PodcastDownloadSettings(autoDownload: true),
    );
  });

  test('turning it on twice changes nothing (no new generation, same '
      'enabled_at)', () async {
    await repository.setAutoDownload(feed, true);
    now = now.add(const Duration(days: 2));
    await repository.setAutoDownload(feed, true);
    final row = (await stored())!;
    expect(row.enabledAt, DateTime.utc(2026, 5, 1, 10));
    expect(row.generation, 1);
    await repository.setAutoDownload(other, false);
    expect(await stored(other.toString()), isNull, reason: 'off stays unset');
  });

  test('enable, disable, enable: each switch is a new generation and the '
      'second enable restarts from now', () async {
    await repository.setAutoDownload(feed, true);
    expect((await stored())!.generation, 1);
    now = now.add(const Duration(days: 1));
    await repository.setAutoDownload(feed, false);
    final off = (await stored())!;
    expect(off.generation, 2);
    expect(off.autoDownload, isFalse);
    expect(off.enabledAt, DateTime.utc(2026, 5, 1, 10), reason: 'kept');
    now = now.add(const Duration(days: 1));
    await repository.setAutoDownload(feed, true);
    final on = (await stored())!;
    expect(on.generation, 3);
    expect(on.enabledAt, now);
  });

  test('turning it off keeps the keep limit; turning it on again resets the '
      'cursor to now (nothing retroactive)', () async {
    await repository.setAutoDownload(feed, true);
    await repository.setKeepLimit(feed, 5);
    now = now.add(const Duration(days: 3));
    await repository.setAutoDownload(feed, false);
    expect((await stored())!.autoDownload, isFalse);
    expect((await stored())!.keepLimit, 5);
    now = now.add(const Duration(days: 3));
    await repository.setAutoDownload(feed, true);
    final row = (await stored())!;
    expect(row.keepLimit, 5);
    expect(row.enabledAt, now);
  });

  test('every keep limit option persists; others are rejected and change '
      'nothing', () async {
    for (final limit in keepLimitOptions) {
      await repository.setKeepLimit(feed, limit);
      expect((await repository.watch(feed).first).keepLimit, limit);
    }
    await repository.setKeepLimit(feed, 5);
    for (final bad in [0, 4, 11, -1]) {
      await expectLater(
        repository.setKeepLimit(feed, bad),
        throwsArgumentError,
      );
    }
    expect((await stored())!.keepLimit, 5);
  });

  test('setting the keep limit alone leaves auto-download off', () async {
    await repository.setKeepLimit(feed, 10);
    final row = (await stored())!;
    expect(row.autoDownload, isFalse);
    expect(row.enabledAt, isNull);
    expect(row.generation, 0);
  });

  test(
    'podcasts are independent and keyed by the normalized feed URL',
    () async {
      await repository.setAutoDownload(feed, true);
      expect(
        await repository.watch(other).first,
        const PodcastDownloadSettings(),
      );
      expect(await db.select(db.podcastDownloadSettings).get(), hasLength(1));
    },
  );

  test('watch emits again after each change', () async {
    final seen = <PodcastDownloadSettings>[];
    final sub = repository.watch(feed).listen(seen.add);
    await pumpEventQueue();
    await repository.setAutoDownload(feed, true);
    await pumpEventQueue();
    await repository.setKeepLimit(feed, 2);
    await pumpEventQueue();
    await sub.cancel();
    expect(seen, [
      const PodcastDownloadSettings(),
      const PodcastDownloadSettings(autoDownload: true),
      const PodcastDownloadSettings(autoDownload: true, keepLimit: 2),
    ]);
  });

  test('the row is not tied to the podcast row, so it survives an '
      'unsubscribe', () async {
    await repository.setAutoDownload(feed, true);
    expect(await db.select(db.podcasts).get(), isEmpty);
    expect((await stored())!.autoDownload, isTrue);
  });
}
