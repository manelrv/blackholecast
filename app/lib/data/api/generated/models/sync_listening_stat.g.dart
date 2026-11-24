// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_listening_stat.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncListeningStat _$SyncListeningStatFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const [
      'day',
      'feed_url',
      'device_id',
      'listened_ms',
      'speed_saved_ms',
      'skip_saved_ms',
      'updated_at',
    ],
    disallowNullValues: const [
      'day',
      'feed_url',
      'device_id',
      'listened_ms',
      'speed_saved_ms',
      'skip_saved_ms',
      'updated_at',
    ],
  );
  return SyncListeningStat(
    day: json['day'] as String,
    feedUrl: json['feed_url'] as String,
    deviceId: json['device_id'] as String,
    listenedMs: SyncListeningStat._read_listenedMs(json['listened_ms']),
    speedSavedMs: SyncListeningStat._read_speedSavedMs(json['speed_saved_ms']),
    skipSavedMs: SyncListeningStat._read_skipSavedMs(json['skip_saved_ms']),
    updatedAt: SyncListeningStat._read_updatedAt(json['updated_at']),
    additionalProperties:
        SyncListeningStat._extras(json, 'additionalProperties') == null
        ? const {}
        : SyncListeningStat._readExtras(
            SyncListeningStat._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$SyncListeningStatToJson(
  SyncListeningStat instance,
) => <String, dynamic>{
  'day': instance.day,
  'feed_url': instance.feedUrl,
  'device_id': instance.deviceId,
  'listened_ms': ?SyncListeningStat._write_listenedMs(instance.listenedMs),
  'speed_saved_ms': ?SyncListeningStat._write_speedSavedMs(
    instance.speedSavedMs,
  ),
  'skip_saved_ms': ?SyncListeningStat._write_skipSavedMs(instance.skipSavedMs),
  'updated_at': ?SyncListeningStat._write_updatedAt(instance.updatedAt),
};
