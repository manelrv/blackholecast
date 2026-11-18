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
}
