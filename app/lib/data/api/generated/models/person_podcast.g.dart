// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'person_podcast.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

PersonPodcast _$PersonPodcastFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const ['feedId', 'title', 'feedUrl', 'imageUrl', 'language'],
    disallowNullValues: const ['feedId', 'title'],
  );
  return PersonPodcast(
    feedId: PersonPodcast._read_feedId(json['feedId']),
    title: json['title'] as String,
    feedUrl: json['feedUrl'] as String?,
    imageUrl: json['imageUrl'] as String?,
    language: json['language'] as String?,
    additionalProperties:
        PersonPodcast._extras(json, 'additionalProperties') == null
        ? const {}
        : PersonPodcast._readExtras(
            PersonPodcast._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$PersonPodcastToJson(PersonPodcast instance) =>
    <String, dynamic>{
      'feedId': ?PersonPodcast._write_feedId(instance.feedId),
      'title': instance.title,
      'feedUrl': instance.feedUrl,
      'imageUrl': instance.imageUrl,
      'language': instance.language,
    };
