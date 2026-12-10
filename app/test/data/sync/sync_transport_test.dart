import 'package:blackholecast/data/sync/sync_transport.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the app reads of the episode order on the wire (D45): the server's
/// capability list, the new kind, and a podcast settings item that is exactly
/// what it was before the order existed.
void main() {
  Map<String, Object?> response({
    List<Object?> sorts = const [],
    Object? capabilities,
    Map<String, Object?> extra = const {},
  }) => {
    'cursor': '1',
    'server_time': 1,
    'more': false,
    'changes': {
      'subscriptions': <Object?>[],
      'episode_states': <Object?>[],
      'queue': null,
      'settings': <Object?>[],
      'episode_sort': sorts,
      ...extra,
    },
    'capabilities': ?capabilities,
  };

  Map<String, Object?> sort(
    Object? value, [
    String feed = 'https://a.example',
  ]) => {'feed_url': feed, 'sort': value, 'updated_at': 1, 'device_id': 'd'};

  test('capabilities are read; a server without the list has none', () {
    expect(
      decodeSyncResponse(
        response(capabilities: [episodeSortCapability, 'future']),
      ).capabilities,
      contains(episodeSortCapability),
    );
    expect(decodeSyncResponse(response()).capabilities, isNull);
  });

  test('episode sorts are read, null included', () {
    final r = decodeSyncResponse(
      response(sorts: [sort('oldest'), sort(null, 'https://b.example')]),
    );
    expect(r.changes.episodeSort!.map((e) => e.sort?.value), ['oldest', null]);
  });

  test('a response from a server without the kind has none', () {
    final json = response();
    (json['changes']! as Map).remove('episode_sort');
    expect(decodeSyncResponse(json).changes.episodeSort, isNull);
  });

  test('an episode sort this build cannot read is dropped alone: the page and '
      'its siblings are applied', () {
    final r = decodeSyncResponse(
      response(
        sorts: [
          sort('random'),
          sort(3),
          'nope',
          sort('newest', 'https://c.example'),
        ],
        extra: {
          'podcast_settings': [
            {
              'feed_url': 'https://a.example',
              'speed': null,
              'skip_intro_seconds': 5,
              'skip_outro_seconds': 0,
              'updated_at': 1,
              'device_id': 'd',
            },
          ],
        },
      ),
    );
    expect(r.changes.episodeSort!.map((e) => e.feedUrl), ['https://c.example']);
    expect(r.changes.podcastSettings, hasLength(1));
  });
}
