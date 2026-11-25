// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_podcast_folder.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncPodcastFolder _$SyncPodcastFolderFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const ['feed_url', 'folder_id', 'updated_at', 'device_id'],
    disallowNullValues: const ['feed_url', 'updated_at', 'device_id'],
  );
  return SyncPodcastFolder(
    feedUrl: json['feed_url'] as String,
    folderId: json['folder_id'] as String?,
    updatedAt: SyncPodcastFolder._read_updatedAt(json['updated_at']),
    deviceId: json['device_id'] as String,
    additionalProperties:
        SyncPodcastFolder._extras(json, 'additionalProperties') == null
        ? const {}
        : SyncPodcastFolder._readExtras(
            SyncPodcastFolder._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$SyncPodcastFolderToJson(SyncPodcastFolder instance) =>
    <String, dynamic>{
      'feed_url': instance.feedUrl,
      'folder_id': instance.folderId,
      'updated_at': ?SyncPodcastFolder._write_updatedAt(instance.updatedAt),
      'device_id': instance.deviceId,
    };
