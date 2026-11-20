// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'account.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

Account _$AccountFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const ['id', 'email', 'created_at'],
    disallowNullValues: const ['id', 'email', 'created_at'],
  );
  return Account(
    id: json['id'] as String,
    email: json['email'] as String,
    createdAt: Account._read_createdAt(json['created_at']),
    additionalProperties: Account._extras(json, 'additionalProperties') == null
        ? const {}
        : Account._readExtras(Account._extras(json, 'additionalProperties')),
  );
}

Map<String, dynamic> _$AccountToJson(Account instance) => <String, dynamic>{
  'id': instance.id,
  'email': instance.email,
  'created_at': ?Account._write_createdAt(instance.createdAt),
};
