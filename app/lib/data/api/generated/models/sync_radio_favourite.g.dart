// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_radio_favourite.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncRadioFavourite _$SyncRadioFavouriteFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const [
      'station_id',
      'name',
      'stream_url',
      'languages',
      'hls',
      'position',
      'removed',
      'updated_at',
      'device_id',
    ],
    disallowNullValues: const [
      'station_id',
      'name',
      'stream_url',
      'languages',
      'hls',
      'position',
      'removed',
      'updated_at',
      'device_id',
    ],
  );
  return SyncRadioFavourite(
    stationId: json['station_id'] as String,
    name: json['name'] as String,
    streamUrl: json['stream_url'] as String,
    favicon: json['favicon'] as String?,
    countryCode: json['country_code'] as String?,
    languages: (json['languages'] as List<dynamic>)
        .map((e) => e as String)
        .toList(),
    hls: json['hls'] as bool,
    position: SyncRadioFavourite._read_position(json['position']),
    removed: json['removed'] as bool,
    updatedAt: SyncRadioFavourite._read_updatedAt(json['updated_at']),
    deviceId: json['device_id'] as String,
    additionalProperties:
        SyncRadioFavourite._extras(json, 'additionalProperties') == null
        ? const {}
        : SyncRadioFavourite._readExtras(
            SyncRadioFavourite._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$SyncRadioFavouriteToJson(SyncRadioFavourite instance) =>
    <String, dynamic>{
      'station_id': instance.stationId,
      'name': instance.name,
      'stream_url': instance.streamUrl,
      'favicon': ?instance.favicon,
      'country_code': ?instance.countryCode,
      'languages': instance.languages,
      'hls': instance.hls,
      'position': ?SyncRadioFavourite._write_position(instance.position),
      'removed': instance.removed,
      'updated_at': ?SyncRadioFavourite._write_updatedAt(instance.updatedAt),
      'device_id': instance.deviceId,
    };
