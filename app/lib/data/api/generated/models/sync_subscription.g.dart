// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_subscription.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncSubscription _$SyncSubscriptionFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const [
      'feed_url',
      'title',
      'added_at',
      'removed',
      'updated_at',
      'device_id',
    ],
    disallowNullValues: const [
      'feed_url',
      'title',
      'added_at',
      'removed',
      'updated_at',
      'device_id',
    ],
  );
  return SyncSubscription(
    feedUrl: json['feed_url'] as String,
    title: json['title'] as String,
    addedAt: SyncSubscription._read_addedAt(json['added_at']),
    removed: json['removed'] as bool,
    updatedAt: SyncSubscription._read_updatedAt(json['updated_at']),
    deviceId: json['device_id'] as String,
    additionalProperties:
        SyncSubscription._extras(json, 'additionalProperties') == null
        ? const {}
        : SyncSubscription._readExtras(
            SyncSubscription._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$SyncSubscriptionToJson(SyncSubscription instance) =>
    <String, dynamic>{
      'feed_url': instance.feedUrl,
      'title': instance.title,
      'added_at': ?SyncSubscription._write_addedAt(instance.addedAt),
      'removed': instance.removed,
      'updated_at': ?SyncSubscription._write_updatedAt(instance.updatedAt),
      'device_id': instance.deviceId,
    };
