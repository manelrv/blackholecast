// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'health.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

Health _$HealthFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    allowedKeys: const ['status'],
    requiredKeys: const ['status'],
    disallowNullValues: const ['status'],
  );
  return Health(status: Health._read_status(json['status']));
}

Map<String, dynamic> _$HealthToJson(Health instance) => <String, dynamic>{
  'status': ?Health._write_status(instance.status),
};
