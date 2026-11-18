// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'search_response.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SearchResponse _$SearchResponseFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const ['results'],
    disallowNullValues: const ['results'],
  );
  return SearchResponse(
    results: (json['results'] as List<dynamic>)
        .map((e) => PodcastSearchResult.fromJson(e as Map<String, dynamic>))
        .toList(),
    additionalProperties:
        SearchResponse._extras(json, 'additionalProperties') == null
        ? const {}
        : SearchResponse._readExtras(
            SearchResponse._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$SearchResponseToJson(SearchResponse instance) =>
    <String, dynamic>{
      'results': instance.results.map((e) => e.toJson()).toList(),
    };
