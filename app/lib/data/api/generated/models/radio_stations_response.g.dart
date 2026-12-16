// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'radio_stations_response.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

RadioStationsResponse _$RadioStationsResponseFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    requiredKeys: const ['stations'],
    disallowNullValues: const ['stations'],
  );
  return RadioStationsResponse(
    stations: (json['stations'] as List<dynamic>)
        .map((e) => RadioStation.fromJson(e as Map<String, dynamic>))
        .toList(),
    additionalProperties:
        RadioStationsResponse._extras(json, 'additionalProperties') == null
        ? const {}
        : RadioStationsResponse._readExtras(
            RadioStationsResponse._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$RadioStationsResponseToJson(
  RadioStationsResponse instance,
) => <String, dynamic>{
  'stations': instance.stations.map((e) => e.toJson()).toList(),
};
