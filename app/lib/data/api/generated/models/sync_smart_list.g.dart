// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_smart_list.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncSmartList _$SyncSmartListFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const [
      'id',
      'name',
      'colour',
      'definition',
      'removed',
      'updated_at',
      'device_id',
    ],
    disallowNullValues: const [
      'id',
      'name',
      'colour',
      'definition',
      'removed',
      'updated_at',
      'device_id',
    ],
  );
  return SyncSmartList(
    id: json['id'] as String,
    name: json['name'] as String,
    colour: SyncSmartList._read_colour(json['colour']),
    definition: SyncSmartListDefinition.fromJson(
      json['definition'] as Map<String, dynamic>,
    ),
    removed: json['removed'] as bool,
    updatedAt: SyncSmartList._read_updatedAt(json['updated_at']),
    deviceId: json['device_id'] as String,
    additionalProperties:
        SyncSmartList._extras(json, 'additionalProperties') == null
        ? const {}
        : SyncSmartList._readExtras(
            SyncSmartList._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$SyncSmartListToJson(SyncSmartList instance) =>
    <String, dynamic>{
      'id': instance.id,
      'name': instance.name,
      'colour': ?SyncSmartList._write_colour(instance.colour),
      'definition': instance.definition.toJson(),
      'removed': instance.removed,
      'updated_at': ?SyncSmartList._write_updatedAt(instance.updatedAt),
      'device_id': instance.deviceId,
    };
