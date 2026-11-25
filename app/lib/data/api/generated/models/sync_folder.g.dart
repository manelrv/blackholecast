// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_folder.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncFolder _$SyncFolderFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const [
      'id',
      'name',
      'colour',
      'icon',
      'position',
      'removed',
      'updated_at',
      'device_id',
    ],
    disallowNullValues: const [
      'id',
      'name',
      'colour',
      'icon',
      'position',
      'removed',
      'updated_at',
      'device_id',
    ],
  );
  return SyncFolder(
    id: json['id'] as String,
    name: json['name'] as String,
    colour: SyncFolder._read_colour(json['colour']),
    icon: SyncFolder._read_icon(json['icon']),
    position: SyncFolder._read_position(json['position']),
    removed: json['removed'] as bool,
    updatedAt: SyncFolder._read_updatedAt(json['updated_at']),
    deviceId: json['device_id'] as String,
    additionalProperties:
        SyncFolder._extras(json, 'additionalProperties') == null
        ? const {}
        : SyncFolder._readExtras(
            SyncFolder._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$SyncFolderToJson(SyncFolder instance) =>
    <String, dynamic>{
      'id': instance.id,
      'name': instance.name,
      'colour': ?SyncFolder._write_colour(instance.colour),
      'icon': ?SyncFolder._write_icon(instance.icon),
      'position': ?SyncFolder._write_position(instance.position),
      'removed': instance.removed,
      'updated_at': ?SyncFolder._write_updatedAt(instance.updatedAt),
      'device_id': instance.deviceId,
    };
