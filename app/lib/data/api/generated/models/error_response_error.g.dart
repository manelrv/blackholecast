// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'error_response_error.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

ErrorResponseError _$ErrorResponseErrorFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const ['code', 'message'],
    disallowNullValues: const ['code', 'message'],
  );
  return ErrorResponseError(
    code: json['code'] as String,
    message: json['message'] as String,
    additionalProperties:
        ErrorResponseError._extras(json, 'additionalProperties') == null
        ? const {}
        : ErrorResponseError._readExtras(
            ErrorResponseError._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$ErrorResponseErrorToJson(ErrorResponseError instance) =>
    <String, dynamic>{'code': instance.code, 'message': instance.message};
