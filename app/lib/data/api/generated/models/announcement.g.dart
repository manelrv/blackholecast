// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'announcement.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

Announcement _$AnnouncementFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const [
      'id',
      'kind',
      'critical',
      'title',
      'body',
      'link',
      'startsAt',
      'endsAt',
    ],
    disallowNullValues: const [
      'id',
      'kind',
      'critical',
      'title',
      'body',
      'startsAt',
      'endsAt',
    ],
  );
  return Announcement(
    id: json['id'] as String,
    kind: Announcement._read_kind(json['kind']),
    critical: json['critical'] as bool,
    title: json['title'] as String,
    body: json['body'] as String,
    link: json['link'] as String?,
    startsAt: Announcement._read_startsAt(json['startsAt']),
    endsAt: Announcement._read_endsAt(json['endsAt']),
    additionalProperties:
        Announcement._extras(json, 'additionalProperties') == null
        ? const {}
        : Announcement._readExtras(
            Announcement._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$AnnouncementToJson(Announcement instance) =>
    <String, dynamic>{
      'id': instance.id,
      'kind': ?Announcement._write_kind(instance.kind),
      'critical': instance.critical,
      'title': instance.title,
      'body': instance.body,
      'link': instance.link,
      'startsAt': ?Announcement._write_startsAt(instance.startsAt),
      'endsAt': ?Announcement._write_endsAt(instance.endsAt),
    };
