// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_response.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncResponse _$SyncResponseFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const ['cursor', 'server_time', 'more', 'changes'],
    disallowNullValues: const [
      'cursor',
      'server_time',
      'more',
      'changes',
      'capabilities',
    ],
  );
  return SyncResponse(
    cursor: json['cursor'] as String,
    serverTime: SyncResponse._read_serverTime(json['server_time']),
    more: json['more'] as bool,
    changes: SyncChangesResult.fromJson(
      json['changes'] as Map<String, dynamic>,
    ),
    capabilities: (json['capabilities'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    additionalProperties:
        SyncResponse._extras(json, 'additionalProperties') == null
        ? const {}
        : SyncResponse._readExtras(
            SyncResponse._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$SyncResponseToJson(SyncResponse instance) =>
    <String, dynamic>{
      'cursor': instance.cursor,
      'server_time': ?SyncResponse._write_serverTime(instance.serverTime),
      'more': instance.more,
      'changes': instance.changes.toJson(),
      'capabilities': ?instance.capabilities,
    };
