// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'error_response.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

ErrorResponse _$ErrorResponseFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const ['error'],
    disallowNullValues: const ['error'],
  );
  return ErrorResponse(
    error: ErrorResponseError.fromJson(json['error'] as Map<String, dynamic>),
    additionalProperties:
        ErrorResponse._extras(json, 'additionalProperties') == null
        ? const {}
        : ErrorResponse._readExtras(
            ErrorResponse._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$ErrorResponseToJson(ErrorResponse instance) =>
    <String, dynamic>{'error': instance.error.toJson()};
