// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'share.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

Share _$ShareFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const [
      'code',
      'url',
      'kind',
      'feedUrl',
      'episodeGuid',
      'podcastGuid',
      'stationId',
      'title',
      'podcastTitle',
      'imageUrl',
      'description',
    ],
    disallowNullValues: const ['code', 'url', 'kind', 'title'],
  );
  return Share(
    code: json['code'] as String,
    url: json['url'] as String,
    kind: json['kind'] as String,
    feedUrl: json['feedUrl'] as String?,
    episodeGuid: json['episodeGuid'] as String?,
    podcastGuid: json['podcastGuid'] as String?,
    stationId: json['stationId'] as String?,
    title: json['title'] as String,
    podcastTitle: json['podcastTitle'] as String?,
    imageUrl: json['imageUrl'] as String?,
    description: json['description'] as String?,
    durationSeconds: Share._read_durationSeconds(json['durationSeconds']),
    additionalProperties: Share._extras(json, 'additionalProperties') == null
        ? const {}
        : Share._readExtras(Share._extras(json, 'additionalProperties')),
  );
}

Map<String, dynamic> _$ShareToJson(Share instance) => <String, dynamic>{
  'code': instance.code,
  'url': instance.url,
  'kind': instance.kind,
  'feedUrl': instance.feedUrl,
  'episodeGuid': instance.episodeGuid,
  'podcastGuid': instance.podcastGuid,
  'stationId': instance.stationId,
  'title': instance.title,
  'podcastTitle': instance.podcastTitle,
  'imageUrl': instance.imageUrl,
  'description': instance.description,
  'durationSeconds': ?Share._write_durationSeconds(instance.durationSeconds),
};
