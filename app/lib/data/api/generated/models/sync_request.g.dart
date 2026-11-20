// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_request.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncRequest _$SyncRequestFromJson(Map<String, dynamic> json) {
  $checkKeys(json, disallowNullValues: const ['changes']);
  return SyncRequest(
    cursor: json['cursor'] as String?,
    changes: json['changes'] == null
        ? null
        : SyncChanges.fromJson(json['changes'] as Map<String, dynamic>),
    additionalProperties:
        SyncRequest._extras(json, 'additionalProperties') == null
        ? const {}
        : SyncRequest._readExtras(
            SyncRequest._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$SyncRequestToJson(SyncRequest instance) =>
    <String, dynamic>{
      'cursor': ?instance.cursor,
      'changes': ?instance.changes?.toJson(),
    };
