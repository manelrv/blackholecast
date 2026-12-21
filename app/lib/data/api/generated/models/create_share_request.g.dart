// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'create_share_request.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

CreateShareRequest _$CreateShareRequestFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    allowedKeys: const [
      'kind',
      'feedUrl',
      'episodeGuid',
      'podcastGuid',
      'stationId',
      'title',
      'podcastTitle',
      'imageUrl',
      'description',
      'durationSeconds',
    ],
    requiredKeys: const ['kind', 'title'],
    disallowNullValues: const ['kind', 'title'],
  );
  return CreateShareRequest(
    kind: CreateShareRequest._read_kind(json['kind']),
    feedUrl: json['feedUrl'] as String?,
    episodeGuid: json['episodeGuid'] as String?,
    podcastGuid: json['podcastGuid'] as String?,
    stationId: json['stationId'] as String?,
    title: json['title'] as String,
    podcastTitle: json['podcastTitle'] as String?,
    imageUrl: json['imageUrl'] as String?,
    description: json['description'] as String?,
    durationSeconds: CreateShareRequest._read_durationSeconds(
      json['durationSeconds'],
    ),
  );
}

Map<String, dynamic> _$CreateShareRequestToJson(CreateShareRequest instance) =>
    <String, dynamic>{
      'kind': ?CreateShareRequest._write_kind(instance.kind),
      'feedUrl': ?instance.feedUrl,
      'episodeGuid': ?instance.episodeGuid,
      'podcastGuid': ?instance.podcastGuid,
      'stationId': ?instance.stationId,
      'title': instance.title,
      'podcastTitle': ?instance.podcastTitle,
      'imageUrl': ?instance.imageUrl,
      'description': ?instance.description,
      'durationSeconds': ?CreateShareRequest._write_durationSeconds(
        instance.durationSeconds,
      ),
    };
