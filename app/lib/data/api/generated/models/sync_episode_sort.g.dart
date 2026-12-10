// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_episode_sort.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncEpisodeSort _$SyncEpisodeSortFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const ['feed_url', 'sort', 'updated_at', 'device_id'],
    disallowNullValues: const ['feed_url', 'updated_at', 'device_id'],
  );
  return SyncEpisodeSort(
    feedUrl: json['feed_url'] as String,
    sort: SyncEpisodeSort._read_sort(json['sort']),
    updatedAt: SyncEpisodeSort._read_updatedAt(json['updated_at']),
    deviceId: json['device_id'] as String,
    additionalProperties:
        SyncEpisodeSort._extras(json, 'additionalProperties') == null
        ? const {}
        : SyncEpisodeSort._readExtras(
            SyncEpisodeSort._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$SyncEpisodeSortToJson(SyncEpisodeSort instance) =>
    <String, dynamic>{
      'feed_url': instance.feedUrl,
      'sort': SyncEpisodeSort._write_sort(instance.sort),
      'updated_at': ?SyncEpisodeSort._write_updatedAt(instance.updatedAt),
      'device_id': instance.deviceId,
    };
