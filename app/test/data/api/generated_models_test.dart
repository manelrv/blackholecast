import 'dart:convert';
import 'dart:io';

import 'package:blackholecast/data/api/generated/api.dart';
import 'package:flutter_test/flutter_test.dart';

// The fixtures mirror the examples in server/api/openapi.yaml and the Go
// handler output, so a contract change that breaks the generated models fails
// here.
Map<String, Object?> fixture(String name) =>
    jsonDecode(File('test/fixtures/api/$name').readAsStringSync())
        as Map<String, Object?>;

void main() {
  test('decodes a search response with full and null optional fields', () {
    final response = SearchResponse.fromJson(fixture('search_response.json'));

    expect(response.results, hasLength(2));
    final full = response.results[0];
    expect(full.feedUrl, 'https://feeds.example.com/batman-university');
    expect(full.title, 'Batman University');
    expect(full.author, 'Tony Sindelar');
    expect(full.imageUrl, 'https://www.example.com/logo.jpg');
    expect(full.description, 'A seasonal podcast about you know who.');
    expect(full.episodeCount, 19);
    expect(full.language, 'en-us');

    final bare = response.results[1];
    expect(bare.feedUrl, 'http://feeds.example.com/bare');
    expect(bare.author, isNull);
    expect(bare.imageUrl, isNull);
    expect(bare.description, isNull);
    expect(bare.episodeCount, isNull);
    expect(bare.language, isNull);
  });

  test('round-trips the search fixture', () {
    final json = fixture('search_response.json');
    expect(SearchResponse.fromJson(json).toJson(), json);
  });

  test('decodes an empty result list', () {
    expect(SearchResponse.fromJson({'results': <Object?>[]}).results, isEmpty);
  });

  test('ignores fields added by a newer server', () {
    final json = fixture('search_response.json');
    (json['results']! as List).cast<Map<String, Object?>>()[0]['newField'] = 1;
    json['page'] = 2;

    expect(
      SearchResponse.fromJson(json).results.first.title,
      'Batman University',
    );
  });

  test('rejects a result missing a required field', () {
    final json = fixture('search_response.json');
    (json['results']! as List).cast<Map<String, Object?>>()[0].remove(
      'feedUrl',
    );

    expect(() => SearchResponse.fromJson(json), throwsA(anything));
  });

  test('decodes the error envelope', () {
    final error = ErrorResponse.fromJson(fixture('error_response.json'));

    expect(error.error.code, 'invalid_request');
    expect(error.error.message, 'q must be between 1 and 200 characters');
  });

  test('the generated Health model still decodes /health', () {
    expect(Health.fromJson({'status': 'ok'}).status, HealthStatus.ok);
  });

  test('decodes the token response and the account', () {
    final tokens = TokenResponse.fromJson({
      'access_token': 'a',
      'access_expires_at': '2026-11-20T11:00:00Z',
      'refresh_token': 'r',
      'user': {
        'id': 'u1',
        'email': 'ana@example.com',
        'created_at': '2026-11-20T10:00:00Z',
      },
      'future_field': 1,
    });

    expect(tokens.accessToken, 'a');
    expect(tokens.refreshToken, 'r');
    expect(tokens.accessExpiresAt, DateTime.utc(2026, 11, 20, 11));
    expect(tokens.user.email, 'ana@example.com');
    expect(tokens.user.createdAt, DateTime.utc(2026, 11, 20, 10));
  });

  test('encodes the auth requests with the contract field names', () {
    expect(
      const CodeRequest(email: 'ana@example.com', locale: 'ca').toJson(),
      containsPair('locale', 'ca'),
    );
    expect(
      const TokenRequest(
        email: 'ana@example.com',
        code: '123456',
        deviceName: 'Phone',
      ).toJson(),
      containsPair('device_name', 'Phone'),
    );
    expect(
      const RefreshRequest(refreshToken: 'r').toJson(),
      containsPair('refresh_token', 'r'),
    );
  });
  test('decodes a sync response with every kind of item', () {
    final response = SyncResponse.fromJson(fixture('sync_response.json'));

    expect(response.cursor, '44');
    expect(response.serverTime, 1763640101234);
    expect(response.more, isTrue);
    final sub = response.changes.subscriptions.single;
    expect(sub.feedUrl, 'https://feeds.example.com/batman-university');
    expect(sub.removed, isTrue);
    expect(sub.addedAt, 1763640000000);
    expect(sub.deviceId, '0a1b2c3d');
    final episode = response.changes.episodeStates.single;
    expect(episode.guid, 'ep-19');
    expect(episode.positionMs, 61000);
    expect(episode.played, isTrue);
    expect(episode.playedAt, 1763640050000);
    expect(episode.toJson().containsKey('archived'), isFalse);
    expect(response.changes.queue!.items, isEmpty);
    expect(response.changes.settings.map((s) => s.value), ['episode', true]);
    expect(response.changes.settings.map((s) => s.key), [
      'headset_buttons',
      'autoplay_queue',
    ]);
    final podcasts = response.changes.podcastSettings!;
    expect(podcasts, hasLength(2));
    expect(podcasts[0].feedUrl, 'https://feeds.example.com/batman-university');
    expect(podcasts[0].speed, 1.2);
    expect(podcasts[0].skipIntroSeconds, 30);
    expect(podcasts[0].skipOutroSeconds, 15);
    expect(podcasts[0].updatedAt, 1763640100000);
    expect(podcasts[0].deviceId, '0a1b2c3d');
    expect(podcasts[1].speed, isNull);
    expect(podcasts[1].skipIntroSeconds, 0);
    expect(podcasts[1].skipOutroSeconds, 180);
  });

  test(
    'decodes history entries with a snapshot, a null date and a tombstone',
    () {
      final history = SyncResponse.fromJson(fixture('sync_response.json'))
          .changes
          .history!;
      expect(history, hasLength(2));
      expect(history[0].feedUrl, 'https://feeds.example.com/batman-university');
      expect(history[0].guid, 'ep-19');
      expect(history[0].listenedAt, 1763640090000);
      expect(history[0].episodeTitle, 'Episode 19: The Cave');
      expect(history[0].podcastTitle, 'Batman University');
      expect(
        history[0].imageUrl,
        'https://feeds.example.com/batman-university.jpg',
      );
      expect(
        history[0].enclosureUrl,
        'https://cdn.example.com/batman-university/ep-19.mp3',
      );
      expect(history[0].durationMs, 3600000);
      expect(history[0].publishedAt, 1763000000000);
      expect(history[0].removed, isFalse);
      expect(history[1].publishedAt, isNull);
      expect(history[1].removed, isTrue);
      expect(history[1].imageUrl, isEmpty);
      final json = history[0].toJson();
      expect(json['listened_at'], 1763640090000);
      expect(json['duration_ms'], 3600000);
      expect(json['enclosure_url'], history[0].enclosureUrl);
      expect(SyncHistory.fromJson(json).toJson(), json);
      expect(
        SyncChanges.fromJson(
          (fixture('sync_request.json')['changes']! as Map)
              .cast<String, Object?>(),
        ).history,
        hasLength(1),
      );
      for (final key in ['feed_url', 'guid', 'listened_at', 'enclosure_url']) {
        expect(
          () => SyncHistory.fromJson({...json}..remove(key)),
          throwsA(anything),
          reason: key,
        );
      }
    },
  );

  test('decodes listening stats keyed by day, feed and device', () {
    final stats = SyncResponse.fromJson(fixture('sync_response.json'))
        .changes
        .listeningStats!;
    expect(stats, hasLength(2));
    expect(stats[0].day, '2025-11-20');
    expect(stats[0].feedUrl, 'https://feeds.example.com/batman-university');
    expect(stats[0].deviceId, '0a1b2c3d');
    expect(stats[0].listenedMs, 1800000);
    expect(stats[0].speedSavedMs, 240000);
    expect(stats[0].skipSavedMs, 45000);
    expect(stats[0].updatedAt, 1763640100000);
    expect(stats[1].day, '9999-12-31');
    expect(stats[1].listenedMs, 9007199254740991);
    expect(stats[1].speedSavedMs, 0);
    final json = stats[0].toJson();
    expect(json['listened_ms'], 1800000);
    expect(json['speed_saved_ms'], 240000);
    expect(json['skip_saved_ms'], 45000);
    expect(SyncListeningStat.fromJson(json).toJson(), json);
    expect(
      SyncChanges.fromJson(
        (fixture('sync_request.json')['changes']! as Map)
            .cast<String, Object?>(),
      ).listeningStats,
      hasLength(1),
    );
    for (final key in [
      'day',
      'feed_url',
      'device_id',
      'listened_ms',
      'speed_saved_ms',
      'skip_saved_ms',
      'updated_at',
    ]) {
      expect(
        () => SyncListeningStat.fromJson({...json}..remove(key)),
        throwsA(anything),
        reason: key,
      );
    }
    expect(
      SyncChangesResult.fromJson({
        'subscriptions': <Object?>[],
        'episode_states': <Object?>[],
        'queue': null,
        'settings': <Object?>[],
      }).listeningStats,
      isNull,
      reason: 'a missing listening_stats key means none',
    );
  });

  test('podcast settings keep an explicit null speed and an integer speed', () {
    final item = SyncPodcastSettings.fromJson({
      'feed_url': 'https://f.example/rss',
      'speed': null,
      'skip_intro_seconds': 5,
      'skip_outro_seconds': 0,
      'updated_at': 1,
      'device_id': 'd',
    });
    expect(item.speed, isNull);
    expect(item.toJson(), containsPair('speed', null));
    expect(item.toJson(), containsPair('skip_intro_seconds', 5));
    expect(
      SyncPodcastSettings.fromJson({...item.toJson(), 'speed': 3}).speed,
      3,
    );
  });

  test('rejects podcast settings without a speed key or a skip', () {
    final json = <String, Object?>{
      'feed_url': 'https://f.example/rss',
      'speed': 1.5,
      'skip_intro_seconds': 5,
      'skip_outro_seconds': 5,
      'updated_at': 1,
      'device_id': 'd',
    };
    for (final key in ['speed', 'skip_intro_seconds', 'skip_outro_seconds']) {
      expect(
        () => SyncPodcastSettings.fromJson({...json}..remove(key)),
        throwsA(anything),
        reason: key,
      );
    }
  });

  test(
    'decodes an empty sync response with a null queue and null played_at',
    () {
      final response = SyncResponse.fromJson({
        'cursor': '0',
        'server_time': 1,
        'more': false,
        'changes': {
          'subscriptions': <Object?>[],
          'episode_states': <Object?>[],
          'queue': null,
          'settings': <Object?>[],
          'podcast_settings': <Object?>[],
        },
      });
      expect(response.changes.queue, isNull);
      expect(response.changes.settings, isEmpty);
      expect(response.changes.podcastSettings, isEmpty);
      expect(
        SyncChangesResult.fromJson({
          'subscriptions': <Object?>[],
          'episode_states': <Object?>[],
          'queue': null,
          'settings': <Object?>[],
        }).podcastSettings,
        isNull,
        reason: 'a missing podcast_settings key means none',
      );
      expect(
        SyncChangesResult.fromJson({
          'subscriptions': <Object?>[],
          'episode_states': <Object?>[],
          'queue': null,
          'settings': <Object?>[],
        }).history,
        isNull,
        reason: 'a missing history key means none',
      );

      final unplayed = SyncEpisodeState.fromJson({
        'feed_url': 'https://f.example/rss',
        'guid': 'g',
        'position_ms': 0,
        'played': false,
        'played_at': null,
        'updated_at': 1,
        'device_id': 'd',
      });
      expect(unplayed.playedAt, isNull);
    },
  );

  test('decodes the episode archive keyed by feed and guid', () {
    final items = SyncResponse.fromJson(fixture('sync_response.json'))
        .changes
        .episodeArchive!;
    expect(items, hasLength(2));
    expect(items[0].feedUrl, 'https://feeds.example.com/batman-university');
    expect(items[0].guid, 'ep-19');
    expect(items[0].archived, isTrue);
    expect(items[0].updatedAt, 1763640100000);
    expect(items[0].deviceId, '0a1b2c3d');
    expect(items[1].archived, isFalse);
    final json = items[0].toJson();
    expect(json['archived'], true);
    expect(SyncEpisodeArchive.fromJson(json).toJson(), json);
    expect(
      SyncChanges.fromJson(
        (fixture('sync_request.json')['changes']! as Map)
            .cast<String, Object?>(),
      ).episodeArchive,
      hasLength(1),
    );
    for (final key in [
      'feed_url',
      'guid',
      'archived',
      'updated_at',
      'device_id',
    ]) {
      expect(
        () => SyncEpisodeArchive.fromJson({...json}..remove(key)),
        throwsA(anything),
        reason: key,
      );
    }
    expect(
      () => SyncEpisodeArchive.fromJson({...json, 'archived': null}),
      throwsA(anything),
      reason: 'archived is not nullable',
    );
    expect(
      SyncChangesResult.fromJson({
        'subscriptions': <Object?>[],
        'episode_states': <Object?>[],
        'queue': null,
        'settings': <Object?>[],
      }).episodeArchive,
      isNull,
      reason: 'a missing episode_archive key means none',
    );
  });

  test('decodes smart lists with their strict definition', () {
    final items = SyncResponse.fromJson(fixture('sync_response.json'))
        .changes
        .smartList!;
    expect(items, hasLength(2));
    final a = items[0];
    expect(a.id, '0b9d6f1e-4c2a-4f6e-9a57-3d1c8e2b7a10');
    expect(a.name, 'Commute');
    expect(a.colour, SyncSmartListColour.sky);
    expect(a.removed, isFalse);
    expect(a.updatedAt, 1763640100000);
    expect(a.deviceId, '0a1b2c3d');
    final d = a.definition;
    expect(d.podcasts, isNull);
    expect(d.states, [
      SyncSmartListDefinitionStatesItem.unplayed,
      SyncSmartListDefinitionStatesItem.inProgress,
    ]);
    expect(d.downloadedOnly, isFalse);
    expect(d.includeArchived, isFalse);
    expect(d.minMinutes, 5);
    expect(d.maxMinutes, 40);
    expect(d.publishedWithinDays, 30);
    expect(d.includeWords, ['news']);
    expect(d.excludeWords, isEmpty);
    expect(d.sort, SyncSmartListDefinitionSort.newest);
    expect(d.limit, 25);
    expect(d.autoDownload, isTrue);
    expect(d.keep, 3);
    expect(d.notifyNew, isFalse);

    final b = items[1];
    expect(b.removed, isTrue);
    expect(b.colour, SyncSmartListColour.violet);
    expect(b.definition.podcasts, [
      'https://feeds.example.com/batman-university',
    ]);
    expect(b.definition.sort, SyncSmartListDefinitionSort.longest);
    expect(b.definition.keep, isNull);

    final json = a.toJson();
    expect(json['colour'], 'sky');
    final def = json['definition']! as Map<String, Object?>;
    expect(def['podcasts'], isNull);
    expect(def.containsKey('podcasts'), isTrue, reason: 'explicit null');
    expect(def['keep'], 3);
    expect(SyncSmartList.fromJson(json).toJson(), json);
    expect(
      SyncChanges.fromJson(
        (fixture('sync_request.json')['changes']! as Map)
            .cast<String, Object?>(),
      ).smartList,
      hasLength(1),
    );
    for (final key in [
      'id',
      'name',
      'colour',
      'definition',
      'removed',
      'updated_at',
      'device_id',
    ]) {
      expect(
        () => SyncSmartList.fromJson({...json}..remove(key)),
        throwsA(anything),
        reason: key,
      );
    }
    for (final key in def.keys.where((k) => k != 'folders')) {
      expect(
        () => SyncSmartList.fromJson({
          ...json,
          'definition': {...def}..remove(key),
        }),
        throwsA(anything),
        reason: 'definition.$key is required',
      );
    }
    expect(
      SyncSmartList.fromJson({
        ...json,
        'definition': {...def}..remove('folders'),
      }).definition.folders,
      isNull,
      reason: 'folders is optional',
    );
    expect(
      () => SyncSmartList.fromJson({...json, 'colour': 'amber'}),
      throwsA(anything),
      reason: 'a colour outside the palette',
    );
    expect(
      SyncChangesResult.fromJson({
        'subscriptions': <Object?>[],
        'episode_states': <Object?>[],
        'queue': null,
        'settings': <Object?>[],
      }).smartList,
      isNull,
      reason: 'a missing smart_list key means none',
    );
  });

  test('decodes folders and podcast folders, a null folder id included', () {
    final changes = SyncResponse.fromJson(fixture('sync_response.json'))
        .changes;
    final folders = changes.folder!;
    expect(folders, hasLength(2));
    expect(folders[0].id, '8e4f2a10-6b7c-4d93-a1e5-0c9b3d7f2a64');
    expect(folders[0].name, 'News');
    expect(folders[0].colour, SyncFolderColour.sky);
    expect(folders[0].icon, SyncFolderIcon.news);
    expect(folders[0].position, 0);
    expect(folders[0].removed, isFalse);
    expect(folders[0].updatedAt, 1763640100000);
    expect(folders[0].deviceId, '0a1b2c3d');
    expect(folders[1].name, 'Café 🎧');
    expect(folders[1].icon, SyncFolderIcon.comedy);
    expect(folders[1].position, 9007199254740991);
    expect(folders[1].removed, isTrue);

    final members = changes.podcastFolder!;
    expect(members, hasLength(2));
    expect(members[0].feedUrl, 'https://feeds.example.com/batman-university');
    expect(members[0].folderId, '8e4f2a10-6b7c-4d93-a1e5-0c9b3d7f2a64');
    expect(members[1].folderId, isNull);
    expect(members[1].toJson(), containsPair('folder_id', null));

    final sorts = changes.episodeSort!;
    expect(sorts, hasLength(2));
    expect(sorts[0].sort, SyncEpisodeSortSort.longest);
    expect(sorts[1].sort, isNull);
    expect(sorts[1].toJson(), containsPair('sort', null));
  });

  test('the episode sort item needs its sort key, an unknown name is '
      'rejected, and a response may carry the capability list', () {
    final json = <String, Object?>{
      'feed_url': 'https://f.example/rss',
      'sort': null,
      'updated_at': 1,
      'device_id': 'd',
    };
    expect(SyncEpisodeSort.fromJson(json).sort, isNull);
    expect(
      () => SyncEpisodeSort.fromJson({...json}..remove('sort')),
      throwsA(anything),
    );
    expect(
      () => SyncEpisodeSort.fromJson({...json, 'sort': 'random'}),
      throwsA(anything),
    );
    final response = SyncResponse.fromJson({
      ...fixture('sync_response.json'),
      'capabilities': ['episode_sort'],
    });
    expect(response.capabilities, ['episode_sort']);
    expect(
      SyncResponse.fromJson(fixture('sync_response.json')).capabilities,
      isNull,
    );
  });

  test('a response from a server without the folder kinds has no keys', () {
    final changes = SyncChangesResult.fromJson({
      'subscriptions': <Object?>[],
      'episode_states': <Object?>[],
      'queue': null,
      'settings': <Object?>[],
    });
    expect(changes.folder, isNull);
    expect(changes.podcastFolder, isNull);
  });

  test('a smart list definition has an optional folders filter', () {
    final items = SyncResponse.fromJson(fixture('sync_response.json'))
        .changes
        .smartList!;
    expect(items[0].definition.folders, [
      '8e4f2a10-6b7c-4d93-a1e5-0c9b3d7f2a64',
      'c1a2b3d4-0000-4000-8000-000000000002',
    ]);
    expect(items[1].definition.folders, isNull);
    expect(items[1].definition.toJson(), isNot(contains('folders')));
  });

  test('episode state has no archived field', () {
    final json = <String, Object?>{
      'feed_url': 'https://f.example/rss',
      'guid': 'g',
      'position_ms': 0,
      'played': false,
      'played_at': 5,
      'updated_at': 1,
      'device_id': 'd',
    };
    expect(
      SyncEpisodeState.fromJson(json).toJson().keys.toSet(),
      json.keys.toSet(),
    );
  });

  test('round-trips the sync request fixture', () {
    final json = fixture('sync_request.json');
    expect(SyncRequest.fromJson(json).toJson(), json);
  });

  test('a sync request without a cursor omits it', () {
    expect(const SyncRequest().toJson(), isNot(contains('cursor')));
  });

  test('sync responses ignore unknown fields and unknown setting keys', () {
    final json = fixture('sync_response.json');
    json['next_hint'] = 1;
    final settings = ((json['changes']! as Map)['settings']! as List)
        .cast<Map<String, Object?>>();
    settings[0]['key'] = 'a_key_from_a_newer_server';

    final response = SyncResponse.fromJson(json);

    expect(response.changes.settings[0].key, 'a_key_from_a_newer_server');
  });
}
