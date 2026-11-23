// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_history.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncHistory _$SyncHistoryFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const [
      'feed_url',
      'guid',
      'listened_at',
      'episode_title',
      'podcast_title',
      'image_url',
      'enclosure_url',
      'duration_ms',
      'removed',
      'updated_at',
      'device_id',
    ],
    disallowNullValues: const [
      'feed_url',
      'guid',
      'listened_at',
      'episode_title',
      'podcast_title',
      'image_url',
      'enclosure_url',
      'duration_ms',
      'removed',
      'updated_at',
      'device_id',
    ],
  );
  return SyncHistory(
    feedUrl: json['feed_url'] as String,
    guid: json['guid'] as String,
    listenedAt: SyncHistory._read_listenedAt(json['listened_at']),
    episodeTitle: json['episode_title'] as String,
    podcastTitle: json['podcast_title'] as String,
    imageUrl: json['image_url'] as String,
    enclosureUrl: json['enclosure_url'] as String,
    durationMs: SyncHistory._read_durationMs(json['duration_ms']),
    publishedAt: SyncHistory._read_publishedAt(json['published_at']),
    removed: json['removed'] as bool,
    updatedAt: SyncHistory._read_updatedAt(json['updated_at']),
    deviceId: json['device_id'] as String,
    additionalProperties:
        SyncHistory._extras(json, 'additionalProperties') == null
        ? const {}
        : SyncHistory._readExtras(
            SyncHistory._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$SyncHistoryToJson(SyncHistory instance) =>
    <String, dynamic>{
      'feed_url': instance.feedUrl,
      'guid': instance.guid,
      'listened_at': ?SyncHistory._write_listenedAt(instance.listenedAt),
      'episode_title': instance.episodeTitle,
      'podcast_title': instance.podcastTitle,
      'image_url': instance.imageUrl,
      'enclosure_url': instance.enclosureUrl,
      'duration_ms': ?SyncHistory._write_durationMs(instance.durationMs),
      'published_at': ?SyncHistory._write_publishedAt(instance.publishedAt),
      'removed': instance.removed,
      'updated_at': ?SyncHistory._write_updatedAt(instance.updatedAt),
      'device_id': instance.deviceId,
    };
