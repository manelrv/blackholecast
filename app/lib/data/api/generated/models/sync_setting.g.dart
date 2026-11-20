// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_setting.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncSetting _$SyncSettingFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const ['key', 'value', 'updated_at', 'device_id'],
    disallowNullValues: const ['key', 'updated_at', 'device_id'],
  );
  return SyncSetting(
    key: json['key'] as String,
    value: json['value'],
    updatedAt: SyncSetting._read_updatedAt(json['updated_at']),
    deviceId: json['device_id'] as String,
    additionalProperties:
        SyncSetting._extras(json, 'additionalProperties') == null
        ? const {}
        : SyncSetting._readExtras(
            SyncSetting._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$SyncSettingToJson(SyncSetting instance) =>
    <String, dynamic>{
      'key': instance.key,
      'value': instance.value,
      'updated_at': ?SyncSetting._write_updatedAt(instance.updatedAt),
      'device_id': instance.deviceId,
    };
