// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_queue_entry.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncQueueEntry _$SyncQueueEntryFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const ['feed_url', 'guid'],
    disallowNullValues: const ['feed_url', 'guid'],
  );
  return SyncQueueEntry(
    feedUrl: json['feed_url'] as String,
    guid: json['guid'] as String,
    additionalProperties:
        SyncQueueEntry._extras(json, 'additionalProperties') == null
        ? const {}
        : SyncQueueEntry._readExtras(
            SyncQueueEntry._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$SyncQueueEntryToJson(SyncQueueEntry instance) =>
    <String, dynamic>{'feed_url': instance.feedUrl, 'guid': instance.guid};
