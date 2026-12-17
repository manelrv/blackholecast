// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'radio_station.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

RadioStation _$RadioStationFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const [
      'id',
      'name',
      'streamUrl',
      'homepage',
      'favicon',
      'countryCode',
      'languages',
      'tags',
      'codec',
      'bitrate',
      'hls',
      'curated',
    ],
    disallowNullValues: const [
      'id',
      'name',
      'streamUrl',
      'languages',
      'tags',
      'hls',
      'curated',
    ],
  );
  return RadioStation(
    id: json['id'] as String,
    name: json['name'] as String,
    streamUrl: json['streamUrl'] as String,
    homepage: json['homepage'] as String?,
    favicon: json['favicon'] as String?,
    countryCode: json['countryCode'] as String?,
    languages: (json['languages'] as List<dynamic>)
        .map((e) => e as String)
        .toList(),
    tags: (json['tags'] as List<dynamic>).map((e) => e as String).toList(),
    codec: json['codec'] as String?,
    bitrate: RadioStation._read_bitrate(json['bitrate']),
    hls: json['hls'] as bool,
    curated: json['curated'] as bool,
    additionalProperties:
        RadioStation._extras(json, 'additionalProperties') == null
        ? const {}
        : RadioStation._readExtras(
            RadioStation._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$RadioStationToJson(RadioStation instance) =>
    <String, dynamic>{
      'id': instance.id,
      'name': instance.name,
      'streamUrl': instance.streamUrl,
      'homepage': instance.homepage,
      'favicon': instance.favicon,
      'countryCode': instance.countryCode,
      'languages': instance.languages,
      'tags': instance.tags,
      'codec': instance.codec,
      'bitrate': RadioStation._write_bitrate(instance.bitrate),
      'hls': instance.hls,
      'curated': instance.curated,
    };
