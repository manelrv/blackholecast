import 'package:blackholecast/data/database/app_database.dart';
import 'package:blackholecast/data/database/sync_keys.dart';
import 'package:blackholecast/domain/episode_list.dart';
import 'package:blackholecast/domain/screen_preferences.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });
  tearDown(() => db.close());

  test('the keys are local only', () {
    for (final key in [
      LocalSettings.podcastFilter,
      LocalSettings.podcastSort,
      LocalSettings.podcastShowArchived,
      LocalSettings.historyFeed,
      LocalSettings.sidebarCollapsed,
    ]) {
      expect(SyncedSettings.keys, isNot(contains(key)));
    }
  });

  test('nothing stored: the defaults, nothing written', () async {
    final repo = await SettingsScreenPreferences.load(db);
    expect(await repo.watch().first, const ScreenPreferences());
    expect(repo.current.podcastFilter, EpisodeFilter.unplayed);
    expect(await db.select(db.settings).get(), isEmpty);
  });

  test('choices round trip across loads, no outbox entry', () async {
    final repo = await SettingsScreenPreferences.load(db);
    await repo.setPodcastFilter(EpisodeFilter.downloaded);
    await repo.setPodcastShowArchived(true);
    await repo.setHistoryFeed('https://a.example.com/feed');
    const expected = ScreenPreferences(
      podcastFilter: EpisodeFilter.downloaded,
      podcastShowArchived: true,
      historyFeed: 'https://a.example.com/feed',
    );
    expect(await repo.watch().first, expected);
    expect(
      await (await SettingsScreenPreferences.load(db)).watch().first,
      expected,
    );
    expect(await db.select(db.syncOutbox).get(), isEmpty);

    await repo.setHistoryFeed(null);
    await repo.setPodcastShowArchived(false);
    final reloaded = await SettingsScreenPreferences.load(db);
    expect(reloaded.current.historyFeed, isNull);
    expect(reloaded.current.podcastShowArchived, isFalse);
  });

  test(
    'the episode order is no longer a screen preference (D45): the old '
    'podcast_sort value is left alone and read as the default order',
    () async {
      await db
          .into(db.settings)
          .insertOnConflictUpdate(
            SettingsCompanion.insert(
              key: LocalSettings.podcastSort,
              value: 'longest',
            ),
          );
      final repo = await SettingsScreenPreferences.load(db);
      expect(repo.current, const ScreenPreferences());
      await repo.setPodcastFilter(EpisodeFilter.all);
      final stored = {
        for (final r in await db.select(db.settings).get()) r.key: r.value,
      };
      expect(stored[LocalSettings.podcastSort], 'longest');
    },
  );

  test('the sidebar choice round trips across loads, local only', () async {
    final repo = await SettingsScreenPreferences.load(db);
    expect(repo.current.sidebarCollapsed, isFalse);
    await repo.setSidebarCollapsed(true);
    expect(
      (await SettingsScreenPreferences.load(db)).current.sidebarCollapsed,
      isTrue,
    );
    await repo.setSidebarCollapsed(false);
    expect(
      (await SettingsScreenPreferences.load(db)).current.sidebarCollapsed,
      isFalse,
    );
    expect(await db.select(db.syncOutbox).get(), isEmpty);
  });

  test('unknown stored values read as the defaults', () async {
    for (final (key, value) in [
      (LocalSettings.podcastFilter, 'bogus'),
      (LocalSettings.podcastShowArchived, 'maybe'),
      (LocalSettings.sidebarCollapsed, 'maybe'),
    ]) {
      await db
          .into(db.settings)
          .insertOnConflictUpdate(
            SettingsCompanion.insert(key: key, value: value),
          );
    }
    expect(
      await (await SettingsScreenPreferences.load(db)).watch().first,
      const ScreenPreferences(),
    );
  });
}
