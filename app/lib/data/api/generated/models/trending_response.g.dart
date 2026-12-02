// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'trending_response.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

TrendingResponse _$TrendingResponseFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const ['podcasts'],
    disallowNullValues: const ['podcasts'],
  );
  return TrendingResponse(
    podcasts: (json['podcasts'] as List<dynamic>)
        .map((e) => DiscoverPodcast.fromJson(e as Map<String, dynamic>))
        .toList(),
    additionalProperties:
        TrendingResponse._extras(json, 'additionalProperties') == null
        ? const {}
        : TrendingResponse._readExtras(
            TrendingResponse._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$TrendingResponseToJson(TrendingResponse instance) =>
    <String, dynamic>{
      'podcasts': instance.podcasts.map((e) => e.toJson()).toList(),
    };
