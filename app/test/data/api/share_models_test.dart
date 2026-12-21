import 'dart:convert';

import 'package:blackholecast/data/api/generated/api.dart';
import 'package:flutter_test/flutter_test.dart';

// Same bodies as the Go handler test (TestShareJSONShape) and the examples in
// server/api/openapi.yaml, so a contract change that breaks the generated
// models fails here.
const _episode =
    '{"code":"k7m2q9xwd","url":"https://share.blackholecast.com/k7m2q9xwd",'
    '"kind":"episode","feedUrl":"https://feeds.example.com/show.xml",'
    '"episodeGuid":"ep-42","podcastGuid":null,"stationId":null,'
    '"title":"The one about black holes","podcastTitle":"Space Talk",'
    '"imageUrl":"https://cdn.example.com/cover.jpg","description":null,'
    '"durationSeconds":null}';

const _radio =
    '{"code":"r8d4h6vnc","url":"https://share.blackholecast.com/r8d4h6vnc",'
    '"kind":"radio","feedUrl":null,"episodeGuid":null,"podcastGuid":null,'
    '"stationId":"curated:rne","title":"RNE","podcastTitle":null,'
    '"imageUrl":null,"description":null,"durationSeconds":null}';

void main() {
  test('decodes an episode share with null optional fields', () {
    final s = Share.fromJson(jsonDecode(_episode) as Map<String, Object?>);

    expect(s.code, 'k7m2q9xwd');
    expect(s.url, 'https://share.blackholecast.com/k7m2q9xwd');
    expect(s.kind, 'episode');
    expect(s.feedUrl, 'https://feeds.example.com/show.xml');
    expect(s.episodeGuid, 'ep-42');
    expect(s.podcastGuid, isNull);
    expect(s.title, 'The one about black holes');
    expect(s.podcastTitle, 'Space Talk');
    expect(s.description, isNull);
    expect(s.durationSeconds, isNull);
  });

  test('decodes the episode length', () {
    final s = Share.fromJson(
      jsonDecode(
        _episode.replaceFirst(
          '"durationSeconds":null',
          '"durationSeconds":3504',
        ),
      ) as Map<String, Object?>,
    );
    expect(s.durationSeconds, 3504);
  });

  test('decodes a radio share and keeps an unknown kind readable', () {
    final s = Share.fromJson(jsonDecode(_radio) as Map<String, Object?>);
    expect(s.stationId, 'curated:rne');
    expect(s.feedUrl, isNull);

    final future = jsonDecode(
      _radio.replaceFirst('"radio"', '"playlist"'),
    ) as Map<String, Object?>;
    expect(Share.fromJson(future).kind, 'playlist');
  });

  test('encodes a create request with the kind as its wire value', () {
    final json = const CreateShareRequest(
      kind: CreateShareRequestKind.episode,
      title: 'T',
      feedUrl: 'https://feeds.example.com/show.xml',
      episodeGuid: 'ep-42',
      durationSeconds: 3504,
    ).toJson();

    expect(json['kind'], 'episode');
    expect(json['title'], 'T');
    expect(json['feedUrl'], 'https://feeds.example.com/show.xml');
    expect(json['episodeGuid'], 'ep-42');
    expect(json['durationSeconds'], 3504);
  });
}
