// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'token_request.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

TokenRequest _$TokenRequestFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const ['email', 'code'],
    disallowNullValues: const ['email', 'code', 'device_name'],
  );
  return TokenRequest(
    email: json['email'] as String,
    code: json['code'] as String,
    deviceName: json['device_name'] as String?,
    additionalProperties:
        TokenRequest._extras(json, 'additionalProperties') == null
        ? const {}
        : TokenRequest._readExtras(
            TokenRequest._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$TokenRequestToJson(TokenRequest instance) =>
    <String, dynamic>{
      'email': instance.email,
      'code': instance.code,
      'device_name': ?instance.deviceName,
    };
