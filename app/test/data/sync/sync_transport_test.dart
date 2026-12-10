import 'package:blackholecast/data/api/generated/exports.dart';
import 'package:blackholecast/data/sync/sync_transport.dart';
import 'package:flutter_test/flutter_test.dart';

/// What goes on the wire for the episode order (D45, S8(b)): the app writes
/// the key every time (an explicit null is how it clears), and an item read
/// without it, or with a value this build does not know, is kept and marked
/// "no order in this item" instead of being dropped.
void main() {
  Map<String, Object?> item([Map<String, Object?> extra = const {}]) => {
    'feed_url': 'https://a.example.com/feed',
    'speed': null,
    'skip_intro_seconds': 5,
    'skip_outro_seconds': 0,
    'updated_at': 1,
    'device_id': 'd',
    ...extra,
  };

  Map<String, Object?> response(List<Object?> items, {Object? capabilities}) =>
      {
        'cursor': '1',
        'server_time': 1,
        'more': false,
        'changes': {
          'subscriptions': <Object?>[],
          'episode_states': <Object?>[],
          'queue': null,
          'settings': <Object?>[],
          'podcast_settings': items,
        },
        'capabilities': ?capabilities,
      };

  test('a request writes episode_sort for every podcast settings item, null '
      'included', () {
    final json = encodeSyncRequest(
      const SyncRequest(
        changes: SyncChanges(
          podcastSettings: [
            SyncPodcastSettings(
              feedUrl: 'https://a.example.com/feed',
              speed: null,
              skipIntroSeconds: 5,
              skipOutroSeconds: 0,
              updatedAt: 1,
              deviceId: 'd',
            ),
            SyncPodcastSettings(
              feedUrl: 'https://b.example.com/feed',
              speed: null,
              skipIntroSeconds: 5,
              skipOutroSeconds: 0,
              episodeSort: SyncPodcastSettingsEpisodeSort.longest,
              updatedAt: 1,
              deviceId: 'd',
            ),
          ],
        ),
      ),
    );
    final items = ((json['changes']! as Map)['podcast_settings']! as List)
        .cast<Map>();
    expect(items[0].containsKey('episode_sort'), isTrue);
    expect(items[0]['episode_sort'], isNull);
    expect(items[1]['episode_sort'], 'longest');
  });

  test('an item with the key is read as it is', () {
    final r = decodeSyncResponse(
      response([
        item({'episode_sort': 'oldest'}),
        item({'episode_sort': null}),
      ]),
    );
    final items = r.changes.podcastSettings!;
    expect(items.map((i) => i.episodeSort), [
      SyncPodcastSettingsEpisodeSort.oldest,
      null,
    ]);
    expect(items.map((i) => i.additionalProperties[episodeSortAbsentKey]), [
      null,
      null,
    ]);
  });

  test('an item without the key, or with a value this build does not know, is '
      'kept and marked as carrying no order', () {
    final r = decodeSyncResponse(
      response([
        item(),
        item({'episode_sort': 'random'}),
        item({'episode_sort': 3}),
      ]),
    );
    final items = r.changes.podcastSettings!;
    expect(items, hasLength(3));
    for (final i in items) {
      expect(i.episodeSort, isNull);
      expect(i.additionalProperties[episodeSortAbsentKey], isTrue);
      expect(i.skipIntroSeconds, 5);
    }
  });

  test('capabilities are read; a server without the list has none', () {
    expect(
      decodeSyncResponse(
        response(const [], capabilities: ['episode_sort', 'future']),
      ).capabilities,
      ['episode_sort', 'future'],
    );
    expect(decodeSyncResponse(response(const [])).capabilities, isNull);
  });
}
