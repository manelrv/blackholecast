// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'discover_podcast.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

DiscoverPodcast _$DiscoverPodcastFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const [
      'feedUrl',
      'title',
      'author',
      'artwork',
      'language',
      'categories',
      'podcastGuid',
      'trendScore',
    ],
    disallowNullValues: const ['feedUrl', 'title', 'categories'],
  );
  return DiscoverPodcast(
    feedUrl: json['feedUrl'] as String,
    title: json['title'] as String,
    author: json['author'] as String?,
    artwork: json['artwork'] as String?,
    language: json['language'] as String?,
    categories: (json['categories'] as List<dynamic>)
        .map((e) => DiscoverCategory.fromJson(e as Map<String, dynamic>))
        .toList(),
    podcastGuid: json['podcastGuid'] as String?,
    trendScore: json['trendScore'] as num?,
    additionalProperties:
        DiscoverPodcast._extras(json, 'additionalProperties') == null
        ? const {}
        : DiscoverPodcast._readExtras(
            DiscoverPodcast._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$DiscoverPodcastToJson(DiscoverPodcast instance) =>
    <String, dynamic>{
      'feedUrl': instance.feedUrl,
      'title': instance.title,
      'author': instance.author,
      'artwork': instance.artwork,
      'language': instance.language,
      'categories': instance.categories.map((e) => e.toJson()).toList(),
      'podcastGuid': instance.podcastGuid,
      'trendScore': instance.trendScore,
    };
