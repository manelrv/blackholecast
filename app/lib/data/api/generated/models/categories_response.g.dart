// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'categories_response.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

CategoriesResponse _$CategoriesResponseFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const ['categories'],
    disallowNullValues: const ['categories'],
  );
  return CategoriesResponse(
    categories: (json['categories'] as List<dynamic>)
        .map((e) => DiscoverCategory.fromJson(e as Map<String, dynamic>))
        .toList(),
    additionalProperties:
        CategoriesResponse._extras(json, 'additionalProperties') == null
        ? const {}
        : CategoriesResponse._readExtras(
            CategoriesResponse._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$CategoriesResponseToJson(CategoriesResponse instance) =>
    <String, dynamic>{
      'categories': instance.categories.map((e) => e.toJson()).toList(),
    };
