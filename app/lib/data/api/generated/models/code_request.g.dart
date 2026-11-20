// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'code_request.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

CodeRequest _$CodeRequestFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const ['email'],
    disallowNullValues: const ['email', 'locale'],
  );
  return CodeRequest(
    email: json['email'] as String,
    locale: json['locale'] as String?,
    additionalProperties:
        CodeRequest._extras(json, 'additionalProperties') == null
        ? const {}
        : CodeRequest._readExtras(
            CodeRequest._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$CodeRequestToJson(CodeRequest instance) =>
    <String, dynamic>{'email': instance.email, 'locale': ?instance.locale};
