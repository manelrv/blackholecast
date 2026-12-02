// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'person_episode.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

PersonEpisode _$PersonEpisodeFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const [
      'guid',
      'title',
      'enclosureUrl',
      'datePublished',
      'durationSeconds',
      'image',
      'feedId',
      'feedTitle',
      'feedUrl',
      'feedImage',
      'feedLanguage',
    ],
    disallowNullValues: const ['guid', 'title', 'feedId'],
  );
  return PersonEpisode(
    guid: json['guid'] as String,
    title: json['title'] as String,
    enclosureUrl: json['enclosureUrl'] as String?,
    datePublished: PersonEpisode._read_datePublished(json['datePublished']),
    durationSeconds: PersonEpisode._read_durationSeconds(
      json['durationSeconds'],
    ),
    image: json['image'] as String?,
    feedId: PersonEpisode._read_feedId(json['feedId']),
    feedTitle: json['feedTitle'] as String?,
    feedUrl: json['feedUrl'] as String?,
    feedImage: json['feedImage'] as String?,
    feedLanguage: json['feedLanguage'] as String?,
    additionalProperties:
        PersonEpisode._extras(json, 'additionalProperties') == null
        ? const {}
        : PersonEpisode._readExtras(
            PersonEpisode._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$PersonEpisodeToJson(
  PersonEpisode instance,
) => <String, dynamic>{
  'guid': instance.guid,
  'title': instance.title,
  'enclosureUrl': instance.enclosureUrl,
  'datePublished': PersonEpisode._write_datePublished(instance.datePublished),
  'durationSeconds': PersonEpisode._write_durationSeconds(
    instance.durationSeconds,
  ),
  'image': instance.image,
  'feedId': ?PersonEpisode._write_feedId(instance.feedId),
  'feedTitle': instance.feedTitle,
  'feedUrl': instance.feedUrl,
  'feedImage': instance.feedImage,
  'feedLanguage': instance.feedLanguage,
};
