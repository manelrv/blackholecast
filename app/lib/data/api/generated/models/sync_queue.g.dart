// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_queue.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncQueue _$SyncQueueFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const ['items', 'updated_at', 'device_id'],
    disallowNullValues: const ['items', 'updated_at', 'device_id'],
  );
  return SyncQueue(
    items: (json['items'] as List<dynamic>)
        .map((e) => SyncQueueEntry.fromJson(e as Map<String, dynamic>))
        .toList(),
    updatedAt: SyncQueue._read_updatedAt(json['updated_at']),
    deviceId: json['device_id'] as String,
    additionalProperties:
        SyncQueue._extras(json, 'additionalProperties') == null
        ? const {}
        : SyncQueue._readExtras(
            SyncQueue._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$SyncQueueToJson(SyncQueue instance) => <String, dynamic>{
  'items': instance.items.map((e) => e.toJson()).toList(),
  'updated_at': ?SyncQueue._write_updatedAt(instance.updatedAt),
  'device_id': instance.deviceId,
};
