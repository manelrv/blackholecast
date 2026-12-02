// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_generated_transcript.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncGeneratedTranscript _$SyncGeneratedTranscriptFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    requiredKeys: const [
      'id',
      'feed_url',
      'guid',
      'language',
      'model',
      'size',
      'sha256',
      'created_at',
      'removed',
      'updated_at',
      'device_id',
    ],
    disallowNullValues: const [
      'id',
      'feed_url',
      'guid',
      'language',
      'model',
      'size',
      'sha256',
      'created_at',
      'removed',
      'updated_at',
      'device_id',
    ],
  );
  return SyncGeneratedTranscript(
    id: json['id'] as String,
    feedUrl: json['feed_url'] as String,
    guid: json['guid'] as String,
    language: json['language'] as String,
    model: json['model'] as String,
    size: SyncGeneratedTranscript._read_size(json['size']),
    sha256: json['sha256'] as String,
    createdAt: SyncGeneratedTranscript._read_createdAt(json['created_at']),
    removed: json['removed'] as bool,
    updatedAt: SyncGeneratedTranscript._read_updatedAt(json['updated_at']),
    deviceId: json['device_id'] as String,
    platform: SyncGeneratedTranscript._read_platform(json['platform']),
    additionalProperties:
        SyncGeneratedTranscript._extras(json, 'additionalProperties') == null
        ? const {}
        : SyncGeneratedTranscript._readExtras(
            SyncGeneratedTranscript._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$SyncGeneratedTranscriptToJson(
  SyncGeneratedTranscript instance,
) => <String, dynamic>{
  'id': instance.id,
  'feed_url': instance.feedUrl,
  'guid': instance.guid,
  'language': instance.language,
  'model': instance.model,
  'size': ?SyncGeneratedTranscript._write_size(instance.size),
  'sha256': instance.sha256,
  'created_at': ?SyncGeneratedTranscript._write_createdAt(instance.createdAt),
  'removed': instance.removed,
  'updated_at': ?SyncGeneratedTranscript._write_updatedAt(instance.updatedAt),
  'device_id': instance.deviceId,
  'platform': ?SyncGeneratedTranscript._write_platform(instance.platform),
};
