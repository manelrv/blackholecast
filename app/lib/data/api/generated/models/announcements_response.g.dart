// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'announcements_response.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

AnnouncementsResponse _$AnnouncementsResponseFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    requiredKeys: const ['announcements'],
    disallowNullValues: const ['announcements'],
  );
  return AnnouncementsResponse(
    announcements: (json['announcements'] as List<dynamic>)
        .map((e) => Announcement.fromJson(e as Map<String, dynamic>))
        .toList(),
    additionalProperties:
        AnnouncementsResponse._extras(json, 'additionalProperties') == null
        ? const {}
        : AnnouncementsResponse._readExtras(
            AnnouncementsResponse._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$AnnouncementsResponseToJson(
  AnnouncementsResponse instance,
) => <String, dynamic>{
  'announcements': instance.announcements.map((e) => e.toJson()).toList(),
};
