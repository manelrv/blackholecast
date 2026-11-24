// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_episode_archive.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncEpisodeArchive _$SyncEpisodeArchiveFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const [
      'feed_url',
      'guid',
      'archived',
      'updated_at',
      'device_id',
    ],
    disallowNullValues: const [
      'feed_url',
      'guid',
      'archived',
      'updated_at',
      'device_id',
    ],
  );
  return SyncEpisodeArchive(
    feedUrl: json['feed_url'] as String,
    guid: json['guid'] as String,
    archived: json['archived'] as bool,
    updatedAt: SyncEpisodeArchive._read_updatedAt(json['updated_at']),
    deviceId: json['device_id'] as String,
    additionalProperties:
        SyncEpisodeArchive._extras(json, 'additionalProperties') == null
        ? const {}
        : SyncEpisodeArchive._readExtras(
            SyncEpisodeArchive._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$SyncEpisodeArchiveToJson(SyncEpisodeArchive instance) =>
    <String, dynamic>{
      'feed_url': instance.feedUrl,
      'guid': instance.guid,
      'archived': instance.archived,
      'updated_at': ?SyncEpisodeArchive._write_updatedAt(instance.updatedAt),
      'device_id': instance.deviceId,
    };
