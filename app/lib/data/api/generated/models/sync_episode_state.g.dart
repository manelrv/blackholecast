// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_episode_state.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncEpisodeState _$SyncEpisodeStateFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const [
      'feed_url',
      'guid',
      'position_ms',
      'played',
      'updated_at',
      'device_id',
    ],
    disallowNullValues: const [
      'feed_url',
      'guid',
      'position_ms',
      'played',
      'archived',
      'updated_at',
      'device_id',
    ],
  );
  return SyncEpisodeState(
    feedUrl: json['feed_url'] as String,
    guid: json['guid'] as String,
    positionMs: SyncEpisodeState._read_positionMs(json['position_ms']),
    played: json['played'] as bool,
    playedAt: SyncEpisodeState._read_playedAt(json['played_at']),
    archived: SyncEpisodeState._presentValue(json, 'archived') == null
        ? false
        : SyncEpisodeState._read_archived(
            SyncEpisodeState._presentValue(json, 'archived') as Object,
          ),
    updatedAt: SyncEpisodeState._read_updatedAt(json['updated_at']),
    deviceId: json['device_id'] as String,
    additionalProperties:
        SyncEpisodeState._extras(json, 'additionalProperties') == null
        ? const {}
        : SyncEpisodeState._readExtras(
            SyncEpisodeState._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$SyncEpisodeStateToJson(SyncEpisodeState instance) =>
    <String, dynamic>{
      'feed_url': instance.feedUrl,
      'guid': instance.guid,
      'position_ms': ?SyncEpisodeState._write_positionMs(instance.positionMs),
      'played': instance.played,
      'played_at': ?SyncEpisodeState._write_playedAt(instance.playedAt),
      'archived': ?SyncEpisodeState._write_archived(instance.archived),
      'updated_at': ?SyncEpisodeState._write_updatedAt(instance.updatedAt),
      'device_id': instance.deviceId,
    };
