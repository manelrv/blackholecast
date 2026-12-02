// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'discover_category.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

DiscoverCategory _$DiscoverCategoryFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const ['id', 'name'],
    disallowNullValues: const ['id', 'name'],
  );
  return DiscoverCategory(
    id: DiscoverCategory._read_id(json['id']),
    name: json['name'] as String,
    additionalProperties:
        DiscoverCategory._extras(json, 'additionalProperties') == null
        ? const {}
        : DiscoverCategory._readExtras(
            DiscoverCategory._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$DiscoverCategoryToJson(DiscoverCategory instance) =>
    <String, dynamic>{
      'id': ?DiscoverCategory._write_id(instance.id),
      'name': instance.name,
    };
