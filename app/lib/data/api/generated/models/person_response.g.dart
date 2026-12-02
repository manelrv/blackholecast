// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'person_response.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

PersonResponse _$PersonResponseFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const ['podcasts', 'episodes'],
    disallowNullValues: const ['podcasts', 'episodes'],
  );
  return PersonResponse(
    podcasts: (json['podcasts'] as List<dynamic>)
        .map((e) => PersonPodcast.fromJson(e as Map<String, dynamic>))
        .toList(),
    episodes: (json['episodes'] as List<dynamic>)
        .map((e) => PersonEpisode.fromJson(e as Map<String, dynamic>))
        .toList(),
    additionalProperties:
        PersonResponse._extras(json, 'additionalProperties') == null
        ? const {}
        : PersonResponse._readExtras(
            PersonResponse._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$PersonResponseToJson(PersonResponse instance) =>
    <String, dynamic>{
      'podcasts': instance.podcasts.map((e) => e.toJson()).toList(),
      'episodes': instance.episodes.map((e) => e.toJson()).toList(),
    };
