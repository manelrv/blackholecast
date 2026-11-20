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
    expect(response.changes.queue!.items, isEmpty);
    expect(response.changes.settings.map((s) => s.value), ['episode', true]);
    expect(response.changes.settings.map((s) => s.key), [
      'headset_buttons',
      'autoplay_queue',
    ]);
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
        },
      });
      expect(response.changes.queue, isNull);
      expect(response.changes.settings, isEmpty);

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
