// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'podcast_search_result.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

PodcastSearchResult _$PodcastSearchResultFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const [
      'feedUrl',
      'title',
      'author',
      'imageUrl',
      'description',
      'episodeCount',
      'language',
    ],
    disallowNullValues: const ['feedUrl', 'title'],
  );
  return PodcastSearchResult(
    feedUrl: json['feedUrl'] as String,
    title: json['title'] as String,
    author: json['author'] as String?,
    imageUrl: json['imageUrl'] as String?,
    description: json['description'] as String?,
    episodeCount: PodcastSearchResult._read_episodeCount(json['episodeCount']),
    language: json['language'] as String?,
    additionalProperties:
        PodcastSearchResult._extras(json, 'additionalProperties') == null
        ? const {}
        : PodcastSearchResult._readExtras(
            PodcastSearchResult._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$PodcastSearchResultToJson(
  PodcastSearchResult instance,
) => <String, dynamic>{
  'feedUrl': instance.feedUrl,
  'title': instance.title,
  'author': instance.author,
  'imageUrl': instance.imageUrl,
  'description': instance.description,
  'episodeCount': PodcastSearchResult._write_episodeCount(
    instance.episodeCount,
  ),
  'language': instance.language,
};
