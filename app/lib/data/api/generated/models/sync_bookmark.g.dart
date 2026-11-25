// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_bookmark.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncBookmark _$SyncBookmarkFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const [
      'id',
      'feed_url',
      'guid',
      'position_ms',
      'note',
      'created_at',
      'removed',
      'updated_at',
      'device_id',
    ],
    disallowNullValues: const [
      'id',
      'feed_url',
      'guid',
      'position_ms',
      'note',
      'created_at',
      'removed',
      'updated_at',
      'device_id',
    ],
  );
  return SyncBookmark(
    id: json['id'] as String,
    feedUrl: json['feed_url'] as String,
    guid: json['guid'] as String,
    positionMs: SyncBookmark._read_positionMs(json['position_ms']),
    note: json['note'] as String,
    createdAt: SyncBookmark._read_createdAt(json['created_at']),
    removed: json['removed'] as bool,
    updatedAt: SyncBookmark._read_updatedAt(json['updated_at']),
    deviceId: json['device_id'] as String,
    additionalProperties:
        SyncBookmark._extras(json, 'additionalProperties') == null
        ? const {}
        : SyncBookmark._readExtras(
            SyncBookmark._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$SyncBookmarkToJson(SyncBookmark instance) =>
    <String, dynamic>{
      'id': instance.id,
      'feed_url': instance.feedUrl,
      'guid': instance.guid,
      'position_ms': ?SyncBookmark._write_positionMs(instance.positionMs),
      'note': instance.note,
      'created_at': ?SyncBookmark._write_createdAt(instance.createdAt),
      'removed': instance.removed,
      'updated_at': ?SyncBookmark._write_updatedAt(instance.updatedAt),
      'device_id': instance.deviceId,
    };
